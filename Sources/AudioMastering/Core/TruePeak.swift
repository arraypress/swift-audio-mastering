//
//  TruePeak.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  True peak per ITU-R BS.1770-4 Annex 2: the signal upsampled 4× by a
//  polyphase FIR and the largest magnitude taken, in dBTP. Between two
//  samples a waveform can rise above both — a sine at a quarter of the
//  sample rate whose samples sit at ±0.707 peaks at 1.0, 3 dB over the
//  sample peak — and a DAC or a lossy encoder reconstructs that peak.
//
//  THE INTERPOLATOR IS ODD-LENGTH ON PURPOSE. swift-video-forge's meter (the
//  source of this file's shape) uses 48 taps, as Annex 2's example does; an
//  even length puts the four interpolated points a FULL 1/8 sample off the
//  sample grid, so none of them is the sample itself. Measured on the Tech
//  3341-style cases: an fs/4 sine at 45° read 0.17 dB low, fs/6 at 60° 0.07
//  dB low. Here the kernel is 129 taps (4 × 32 + 1, Kaiser β 10), centred on
//  a tap: phase 0 is the samples themselves and phases 1–3 land exactly on
//  the quarter points, and those cases read exact to ±0.002 dB.
//
//  Why 32 taps a phase, not Annex 2's 12: content near Nyquist. Full-band
//  white noise has no single true peak — the reading climbs with the
//  interpolator's length (measured on 3 s of it: 12 taps/phase −1.81 dBTP,
//  16 −1.43, 32 −1.10, 256 −0.53) — and a limiter should err high. Past 32
//  the gain is small and the cost is not.
//
//  What no 4× meter avoids: a sine near the top of the band can peak between
//  the quarter points. Measured over 1–20 kHz at every phase, the worst
//  under-read is 0.29 dB (at 48 kHz), the worst over-read +0.002 dB.
//  Annex 2 accepts this; the limiter here measures with the same meter, so
//  what it promises and what `check` reports agree.
//

import Accelerate
import Foundation

/// True-peak measurement.
public enum TruePeak {

    /// Interpolation factor.
    public static let oversampling = 4
    /// Taps per phase.
    static let tapsPerPhase = 32
    /// Whole kernel length: 4 × 32 + 1, centred on a tap.
    static let kernelLength = oversampling * tapsPerPhase + 1
    /// Group delay of the interpolator, in input samples.
    static let delay = (kernelLength - 1) / 2 / oversampling

    /// Phases 1…3 of the Kaiser-windowed sinc, each normalised to unity at DC
    /// and stored reversed, so `vDSP_conv` (a correlation) applies it as a
    /// convolution. Phase 0 is the identity and is never computed.
    static let phases: [[Float]] = {
        let centre = Double(kernelLength - 1) / 2
        let beta = 10.0
        func bessel(_ x: Double) -> Double {
            var (sum, term) = (1.0, 1.0)
            for k in 1..<40 { term *= (x / 2) / Double(k); sum += term * term }
            return sum
        }
        let h = (0..<kernelLength).map { n -> Double in
            let t = (Double(n) - centre) / Double(oversampling)
            let sinc = t == 0 ? 1 : sin(Double.pi * t) / (Double.pi * t)
            let r = (Double(n) - centre) / (centre + 1)
            return sinc * bessel(beta * max(0, 1 - r * r).squareRoot()) / bessel(beta)
        }
        return (1..<oversampling).map { phase in
            let taps = (0..<tapsPerPhase).map { h[phase + oversampling * $0] }
            let sum = taps.reduce(0, +)
            return taps.reversed().map { Float($0 / sum) }
        }
    }()

    /// The true peak of every channel together, linear (1.0 = 0 dBTP).
    public static func peak(of channels: [[Float]]) -> Float {
        var loudest: Float = 0
        for channel in channels {
            scan(channel) { block in loudest = max(loudest, vDSP.maximumMagnitude(block)) }
        }
        return loudest
    }

    /// The true peak in dBTP, floored at −200 for silence.
    public static func dBTP(of channels: [[Float]]) -> Double {
        Statistics.decibels(Double(peak(of: channels)))
    }

    /// For each sample n, the largest magnitude of any channel at n, n+¼,
    /// n+½ and n+¾: what a gain applied at n must keep under the ceiling.
    /// Channels are linked, so a limiter driven by it never shifts the image.
    public static func envelope(of channels: [[Float]]) -> [Float] {
        guard let frames = channels.first?.count else { return [] }
        var envelope = [Float](repeating: 0, count: frames)
        for channel in channels {
            var offset = 0
            scan(channel) { block in
                let range = offset..<(offset + block.count)
                envelope.withUnsafeMutableBufferPointer { out in
                    let slice = UnsafeMutableBufferPointer(rebasing: out[range])
                    vDSP_vmaxmg(slice.baseAddress!, 1, block.baseAddress!, 1, slice.baseAddress!, 1, vDSP_Length(block.count))
                }
                offset += block.count
            }
        }
        return envelope
    }

    /// Walks a channel in blocks, handing over for each block the per-sample
    /// magnitude envelope (sample, and the three quarter points after it).
    private static func scan(_ x: [Float], _ body: (UnsafeBufferPointer<Float>) -> Void) {
        let frames = x.count
        guard frames > 0 else { return }
        // History of zeros before, room for the look-ahead after: phase p's
        // output for the point n + p/4 needs x[n − 15 … n + 16].
        let lead = tapsPerPhase - 1
        var padded = [Float](repeating: 0, count: lead + frames + tapsPerPhase + delay + 1)
        padded.replaceSubrange(lead..<(lead + frames), with: x)

        let block = 1 << 15
        var magnitude = [Float](repeating: 0, count: block)
        var interpolated = [Float](repeating: 0, count: block)
        padded.withUnsafeBufferPointer { signal in
            var start = 0
            while start < frames {
                let count = min(block, frames - start)
                // Phase 0: the samples themselves.
                x.withUnsafeBufferPointer { samples in
                    vDSP_vabs(samples.baseAddress! + start, 1, &magnitude, 1, vDSP_Length(count))
                }
                for kernel in phases {
                    // res[k] = Σᵢ padded[start + delay + k + i] · kernel[i]
                    vDSP_conv(signal.baseAddress! + start + delay, 1, kernel, 1,
                              &interpolated, 1, vDSP_Length(count), vDSP_Length(tapsPerPhase))
                    vDSP_vmaxmg(magnitude, 1, interpolated, 1, &magnitude, 1, vDSP_Length(count))
                }
                magnitude.withUnsafeBufferPointer { body(UnsafeBufferPointer(rebasing: $0[0..<count])) }
                start += count
            }
        }
    }
}
