//
//  TruePeakLimiter.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  A look-ahead brickwall limiter on the TRUE peak, linked across channels.
//
//  Why not Apple's: AUPeakLimiter (what paul-stretch's effects wrap) and
//  AUDynamicsProcessor (what audio clean uses) watch sample values and
//  promise no ceiling — neither knows about the peak between two samples,
//  which is the one a −1 dBTP delivery spec is about.
//
//  THE GUARANTEE IS ARITHMETIC, NOT TUNING. Per sample, the gain that would
//  put that sample and the three quarter points after it exactly on the
//  ceiling (`r`). Then:
//    1. a minimum over the next L+1 samples (L = look-ahead) — the hold;
//    2. a release: the gain may climb back toward 1 no faster than an
//       exponential with the release time constant, but never above (1);
//    3. two box filters whose combined span is L+1 — an S-shaped attack.
//  Every value the boxes average is ≤ r at the sample being limited, so
//  their weighted mean is too: the attack is smooth and still never lets a
//  peak through. A steady tone gets a steady gain (no ripple, so no
//  distortion), and the gain is exactly 1 wherever nothing is near the
//  ceiling.
//
//  What arithmetic cannot cover: the interpolated peak of a signal whose
//  gain changes inside the interpolator's 4 ms span is not quite the gain
//  times the interpolated peak. So the result is measured with the same
//  true-peak meter, and the ceiling tightened by any overshoot and the pass
//  repeated (measured: one pass suffices on every test signal here).
//

import Accelerate
import Foundation

/// How the limiter moves.
public struct LimiterSettings: Codable, Sendable, Equatable {

    /// How far ahead the gain starts to fall, ms. Also the attack.
    public var lookaheadMs: Double

    /// The release time constant, ms.
    public var releaseMs: Double

    public init(lookaheadMs: Double = 3, releaseMs: Double = 100) {
        self.lookaheadMs = lookaheadMs
        self.releaseMs = releaseMs
    }
}

/// What the limiter did.
public struct LimiterReport: Codable, Sendable, Equatable {

    /// The deepest gain reduction, dB (positive).
    public let maxReductionDB: Double

    /// The share of the file held more than 0.1 dB under unity, 0…1.
    public let limitedFraction: Double

    /// Passes needed to land under the ceiling.
    public let passes: Int
}

/// The true-peak limiter.
public enum TruePeakLimiter {

    /// The margin the first pass aims under the ceiling, dB: room for the
    /// interpolated peak to move a little as the gain moves.
    static let firstMarginDB = 0.02

    /// Limits `audio` so its true peak sits at or under `ceilingDBTP`.
    ///
    /// - Returns: the limited audio, and a report; nil report when nothing
    ///   was over the ceiling and the audio is returned untouched.
    public static func limit(_ audio: PCMAudio, ceilingDBTP: Double,
                             settings: LimiterSettings = LimiterSettings()) -> (audio: PCMAudio, report: LimiterReport?) {
        let ceiling = Statistics.linear(ceilingDBTP)
        let envelope = TruePeak.envelope(of: audio.channels)
        guard let loudest = envelope.max(), Double(loudest) > ceiling else { return (audio, nil) }

        var margin = firstMarginDB
        var passes = 0
        var result = audio
        var gain: [Float] = []
        while passes < 4 {
            passes += 1
            gain = gainCurve(envelope: envelope, ceiling: ceiling * Statistics.linear(-margin),
                             sampleRate: audio.sampleRate, settings: settings)
            result = applying(gain, to: audio)
            let peak = Double(TruePeak.peak(of: result.channels))
            if peak <= ceiling { break }
            margin += 20 * log10(peak / ceiling) + 0.01
        }
        // Last resort, never reached on the test signals: a fixed trim
        // that lands the measured peak on the ceiling.
        let peak = Double(TruePeak.peak(of: result.channels))
        if peak > ceiling {
            let trim = Float(ceiling / peak)
            result.channels = result.channels.map { vDSP.multiply(trim, $0) }
            gain = vDSP.multiply(trim, gain)
        }
        let deepest = Double(gain.min() ?? 1)
        let held = gain.reduce(0) { $0 + ($1 < 0.98855 ? 1 : 0) }  // 0.98855 = −0.1 dB
        return (result, LimiterReport(maxReductionDB: -Statistics.decibels(deepest),
                                      limitedFraction: Double(held) / Double(max(1, gain.count)),
                                      passes: passes))
    }

    /// The gain per sample that keeps `envelope × gain` under `ceiling`.
    static func gainCurve(envelope: [Float], ceiling: Double, sampleRate: Double, settings: LimiterSettings) -> [Float] {
        let frames = envelope.count
        // Even, so the two boxes split it evenly.
        let lookahead = max(2, Int((settings.lookaheadMs / 1000 * sampleRate).rounded()) / 2 * 2)
        let total = frames + lookahead

        // r: the gain each sample needs, 1 past the end.
        var needed = [Double](repeating: 1, count: total)
        for index in 0..<frames where Double(envelope[index]) > ceiling {
            needed[index] = ceiling / Double(envelope[index])
        }

        // 1. hold: the minimum of needed[j − L … j].
        let held = slidingMinimum(needed, window: lookahead + 1)

        // 2. release: climb back no faster than exp(−t/τ).
        let alpha = exp(-1 / (max(settings.releaseMs, 1) / 1000 * sampleRate))
        var released = [Double](repeating: 1, count: total)
        var previous = 1.0
        for index in 0..<total {
            previous = min(held[index], 1 - (1 - previous) * alpha)
            released[index] = previous
        }

        // 3. two boxes spanning L + 1 samples in all.
        let box = lookahead / 2 + 1
        let smoothed = movingAverage(movingAverage(released, length: box), length: box)

        // The curve at j answers for sample j − L.
        return (0..<frames).map { Float(smoothed[$0 + lookahead]) }
    }

    /// `min(x[j − w + 1 … j])` for every j, indices before 0 reading as 1
    /// (the gain is free before the signal starts). O(n), by a monotonic queue.
    static func slidingMinimum(_ x: [Double], window: Int) -> [Double] {
        var out = [Double](repeating: 1, count: x.count)
        var queue = [Int](repeating: 0, count: x.count)
        var head = 0, tail = 0
        for j in 0..<x.count {
            while tail > head, x[queue[tail - 1]] >= x[j] { tail -= 1 }
            queue[tail] = j
            tail += 1
            if queue[head] <= j - window { head += 1 }
            // Before a full window has passed, the missing samples are 1.
            out[j] = min(x[queue[head]], 1)
        }
        return out
    }

    /// The mean of `x[j − length + 1 … j]`, indices before 0 reading as 1.
    static func movingAverage(_ x: [Double], length: Int) -> [Double] {
        var out = [Double](repeating: 1, count: x.count)
        var sum = Double(length)  // `length` ones before the start
        for j in 0..<x.count {
            sum += x[j] - (j >= length ? x[j - length] : 1)
            out[j] = sum / Double(length)
        }
        return out
    }

    static func applying(_ gain: [Float], to audio: PCMAudio) -> PCMAudio {
        PCMAudio(channels: audio.channels.map { vDSP.multiply($0, gain) }, sampleRate: audio.sampleRate)
    }
}
