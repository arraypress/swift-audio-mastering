//
//  RealFFT.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  vDSP's packed real FFT, with its scaling written down once.
//
//  The sibling FFTs (paul-stretch's PSFFT, AudioTimbre's Spectrum,
//  vocal-isolation's DFTSetup) are internal to their libraries and each a
//  thin vDSP wrapper; this is the same thin wrapper, not a dependency.
//
//  vDSP_fft_zrip conventions: the forward transform returns 2 × the DFT in
//  packed form — realp[0] holds bin 0, imagp[0] holds bin N/2 — and the
//  inverse of a forward transform returns 2N × the input. Tests pin both
//  (a flat filter is the identity; Parseval holds).
//

import Accelerate
import Foundation

/// A real FFT of one power-of-two size. Not `Sendable`: it owns its setup.
final class RealFFT {
    let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup

    init(size: Int) {
        precondition(size > 1 && size & (size - 1) == 0, "an FFT size is a power of two")
        self.size = size
        log2n = vDSP_Length(size.trailingZeroBitCount)
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// The packed forward transform (2 × DFT) of `x`, zero-padded to `size`.
    func forward(_ x: [Float], into real: inout [Float], _ imag: inout [Float]) {
        var input = x
        if input.count < size { input += [Float](repeating: 0, count: size - input.count) }
        real = [Float](repeating: 0, count: size / 2)
        imag = [Float](repeating: 0, count: size / 2)
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                input.withUnsafeBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(size / 2))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
            }
        }
    }

    /// The inverse of a packed spectrum, as vDSP scales it (2N × for a forward transform's output).
    func inverse(_ real: [Float], _ imag: [Float]) -> [Float] {
        var r = real, i = imag
        var output = [Float](repeating: 0, count: size)
        r.withUnsafeMutableBufferPointer { rp in
            i.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                output.withUnsafeMutableBytes { raw in
                    vDSP_ztoc(&split, 1, raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(size / 2))
                }
            }
        }
        return output
    }

    /// |DFT|² for bins 0…N/2 of `x`.
    func power(_ x: [Float]) -> [Float] {
        var real: [Float] = [], imag: [Float] = []
        forward(x, into: &real, &imag)
        let half = size / 2
        var power = [Float](repeating: 0, count: half + 1)
        // Halved: the forward transform is 2 × the DFT.
        power[0] = (real[0] / 2) * (real[0] / 2)
        power[half] = (imag[0] / 2) * (imag[0] / 2)
        for k in 1..<half {
            let re = real[k] / 2, im = imag[k] / 2
            power[k] = re * re + im * im
        }
        return power
    }

    /// The real sequence whose DFT is the real, even spectrum `magnitudes`
    /// (bins 0…N/2): a zero-phase impulse response.
    func inverseOfRealSpectrum(_ magnitudes: [Float]) -> [Float] {
        let half = size / 2
        // Packed as a forward transform would leave it: 2 × the DFT.
        var real = [Float](repeating: 0, count: half), imag = [Float](repeating: 0, count: half)
        real[0] = 2 * magnitudes[0]
        imag[0] = 2 * magnitudes[half]
        for k in 1..<half { real[k] = 2 * magnitudes[k] }
        return vDSP.multiply(1 / Float(2 * size), inverse(real, imag))
    }
}

/// FFT overlap-add convolution with one fixed filter.
final class Convolver {
    private let fft: RealFFT
    private let taps: Int
    private let block: Int
    private var filterReal: [Float] = []
    private var filterImag: [Float] = []

    init(taps: [Float]) {
        var size = 2
        while size < 2 * taps.count { size *= 2 }
        fft = RealFFT(size: size)
        self.taps = taps.count
        block = size - taps.count + 1
        fft.forward(taps, into: &filterReal, &filterImag)
    }

    /// The full linear convolution: `x.count + taps − 1` samples.
    func convolve(_ x: [Float]) -> [Float] {
        var output = [Float](repeating: 0, count: x.count + taps - 1)
        let scale = 1 / Float(4 * fft.size)
        var real: [Float] = [], imag: [Float] = []
        var start = 0
        while start < x.count {
            let end = min(start + block, x.count)
            fft.forward(Array(x[start..<end]), into: &real, &imag)
            // bins 0 and N/2 are real and packed together; the rest multiply as complex.
            let dc = real[0] * filterReal[0], nyquist = imag[0] * filterImag[0]
            real.withUnsafeMutableBufferPointer { r in
                imag.withUnsafeMutableBufferPointer { i in
                    filterReal.withUnsafeMutableBufferPointer { fr in
                        filterImag.withUnsafeMutableBufferPointer { fi in
                            var a = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                            var b = DSPSplitComplex(realp: fr.baseAddress!, imagp: fi.baseAddress!)
                            vDSP_zvmul(&a, 1, &b, 1, &a, 1, vDSP_Length(r.count), 1)
                        }
                    }
                }
            }
            real[0] = dc
            imag[0] = nyquist
            // (2·DFT x)(2·DFT h) = 2·DFT(2·(x∗h)); the inverse adds 2N: 4N in all.
            let piece = fft.inverse(real, imag)
            let count = min(piece.count, output.count - start)
            output.withUnsafeMutableBufferPointer { out in
                let slice = UnsafeMutableBufferPointer(rebasing: out[start..<(start + count)])
                piece.withUnsafeBufferPointer { p in
                    vDSP_vsma(p.baseAddress!, 1, [scale], slice.baseAddress!, 1, slice.baseAddress!, 1, vDSP_Length(count))
                }
            }
            start = end
        }
        return output
    }
}
