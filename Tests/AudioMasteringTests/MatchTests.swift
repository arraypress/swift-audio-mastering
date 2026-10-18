//
//  MatchTests.swift
//  AudioMasteringTests
//
//  Created by David Sherlock on 2026.
//
//  Reference matching, and the FFT plumbing under it. The reference is EQ'd
//  by an independent filter — RBJ-cookbook biquads run on vDSP, not this
//  library's FIR — so the match is graded against something it did not make.
//

@testable import AudioMastering
import Accelerate
import Foundation
import Testing

/// RBJ Audio EQ Cookbook biquads, as vDSP coefficient lists.
enum Cookbook {
    static func peaking(_ f0: Double, gainDB: Double, q: Double, rate: Double) -> [Double] {
        let a = pow(10, gainDB / 40), w = 2 * Double.pi * f0 / rate, alpha = sin(w) / (2 * q)
        let a0 = 1 + alpha / a
        return [(1 + alpha * a) / a0, -2 * cos(w) / a0, (1 - alpha * a) / a0, -2 * cos(w) / a0, (1 - alpha / a) / a0]
    }

    static func highShelf(_ f0: Double, gainDB: Double, rate: Double) -> [Double] {
        let a = pow(10, gainDB / 40), w = 2 * Double.pi * f0 / rate
        let alpha = sin(w) / 2 * 2.0.squareRoot()  // shelf slope S = 1
        let c = cos(w), root = 2 * a.squareRoot() * alpha
        let a0 = (a + 1) - (a - 1) * c + root
        return [a * ((a + 1) + (a - 1) * c + root) / a0, -2 * a * ((a - 1) + (a + 1) * c) / a0,
                a * ((a + 1) + (a - 1) * c - root) / a0, 2 * ((a - 1) - (a + 1) * c) / a0,
                ((a + 1) - (a - 1) * c - root) / a0]
    }

    static func lowPass(_ f0: Double, rate: Double) -> [Double] {
        let w = 2 * Double.pi * f0 / rate, alpha = sin(w) / (2 * 0.7071), c = cos(w)
        let a0 = 1 + alpha
        return [(1 - c) / 2 / a0, (1 - c) / a0, (1 - c) / 2 / a0, -2 * c / a0, (1 - alpha) / a0]
    }

    static func apply(_ sections: [[Double]], to x: [Float]) -> [Float] {
        var filter = vDSP.Biquad(coefficients: sections.flatMap { $0 }, channelCount: 1, sectionCount: vDSP_Length(sections.count), ofType: Double.self)!
        return vDSP.doubleToFloat(filter.apply(input: vDSP.floatToDouble(x)))
    }
}

struct MatchTests {

    // MARK: Plumbing

    @Test func powerSpectrumObeysParseval() {
        let x = Signals.white(seconds: 0.1, amplitude: 0.5)
        let frame = Array(x.prefix(4096))
        let power = RealFFT(size: 4096).power(frame).map(Double.init)
        let energy = frame.map { Double($0) * Double($0) }.reduce(0, +)
        let spectral = (power[0] + power[2048] + 2 * power[1..<2048].reduce(0, +)) / 4096
        #expect(abs(spectral / energy - 1) < 1e-4)
    }

    @Test func theConvolverIsLinearConvolution() {
        let x = Signals.white(seconds: 0.05, amplitude: 0.5, seed: 9)
        let h = Signals.white(seconds: 0.002, amplitude: 0.5, seed: 10)
        let fast = Convolver(taps: h).convolve(x)
        #expect(fast.count == x.count + h.count - 1)
        var worst: Float = 0
        for n in stride(from: 0, to: fast.count, by: 37) {
            var direct: Float = 0
            for k in 0..<h.count where n - k >= 0 && n - k < x.count { direct += h[k] * x[n - k] }
            worst = max(worst, abs(direct - fast[n]))
        }
        #expect(worst < 1e-4)
    }

    @Test func aFlatCurveIsTheIdentity() {
        let audio = Signals.stereo(Signals.pink(seconds: 3))
        let spectrum = SpectrumMatch.spectrum(of: audio)
        let flat = EQCurve(frequencies: spectrum.frequencies, gains: spectrum.frequencies.map { _ in 0 })
        let out = SpectrumMatch.apply(flat, to: audio)
        let worst = zip(out.channels[0], audio.channels[0]).map { abs($0 - $1) }.max()!
        #expect(out.frameCount == audio.frameCount)
        #expect(worst < 1e-5, "a flat EQ moves nothing, in level or in time")
    }

    @Test func aCurveDoesWhatItSays() {
        // +6 dB everywhere: a 1 kHz tone comes out 6 dB up, in place.
        let tone = Signals.faded(Signals.sine(1000, dBFS: -20, seconds: 2))
        let spectrum = SpectrumMatch.spectrum(of: Signals.mono(tone))
        let up = EQCurve(frequencies: spectrum.frequencies, gains: spectrum.frequencies.map { _ in 6 })
        let out = SpectrumMatch.apply(up, to: Signals.mono(tone)).channels[0]
        func rms(_ x: ArraySlice<Float>) -> Double { (x.map { Double($0) * Double($0) }.reduce(0, +) / Double(x.count)).squareRoot() }
        let ratio = 20 * log10(rms(out[24_000..<72_000]) / rms(tone[24_000..<72_000]))
        #expect(abs(ratio - 6) < 0.05)
    }

    // MARK: The match

    /// Pink noise through a 250 Hz dip and an 8 kHz shelf, by the cookbook.
    static func equalisedReference(seconds: Double = 20, rate: Double = 48_000) -> PCMAudio {
        let eq = [Cookbook.peaking(250, gainDB: -4, q: 0.9, rate: rate), Cookbook.highShelf(6000, gainDB: 4, rate: rate)]
        return PCMAudio(channels: [Signals.pink(seconds: seconds, rate: rate, seed: 21), Signals.pink(seconds: seconds, rate: rate, seed: 22)]
            .map { Cookbook.apply(eq, to: $0) }, sampleRate: rate)
    }

    static func pinkInput(seconds: Double = 20, rate: Double = 48_000) -> PCMAudio {
        PCMAudio(channels: [Signals.pink(seconds: seconds, rate: rate, seed: 31), Signals.pink(seconds: seconds, rate: rate, seed: 32)], sampleRate: rate)
    }

    @Test func pinkNoiseMatchesAnEqualisedReference() throws {
        let (output, report) = try SpectrumMatch.match(Self.pinkInput(), to: Self.equalisedReference())
        print(String(format: "match: pink → EQ'd pink, distance %.2f → %.2f dB", report.distanceBefore, report.distanceAfter))
        // Measured when written: 1.96 → 0.06 dB.
        #expect(report.distanceBefore > 1.5, "the reference is audibly different to start with")
        #expect(report.distanceAfter < 0.2)
        #expect(report.distanceBefore - report.distanceAfter > 1.7)
        // The curve found is the EQ applied: −4 dB at 250 Hz, +4 dB well above 6 kHz.
        func gain(at frequency: Double) -> Double {
            let index = report.curve.frequencies.indices.min { abs(report.curve.frequencies[$0] - frequency) < abs(report.curve.frequencies[$1] - frequency) }!
            return report.curve.gains[index]
        }
        let offset = gain(at: 1000)  // the level difference is removed, so read relative to 1 kHz
        #expect(abs(gain(at: 250) - offset - (-4)) < 0.75)
        #expect(abs(gain(at: 12_000) - offset - 4) < 0.75)
        // The input's loudness is kept, under the ceiling.
        let before = try #require(LoudnessMeter.integrated(Self.pinkInput()))
        #expect(abs(report.inputLoudness - before) < 1e-9, "the input's own loudness, not the equalised signal's")
        #expect(abs(report.referenceLoudness - (LoudnessMeter.integrated(Self.equalisedReference()) ?? 0)) < 1e-9)
        #expect(abs((report.loudness.after.integrated ?? 0) - before) < 0.05)
        #expect(TruePeak.dBTP(of: output.channels) <= -1)
    }

    @Test func amountScalesTheCurve() throws {
        let full = try SpectrumMatch.match(Self.pinkInput(seconds: 8), to: Self.equalisedReference(seconds: 8)).report
        let half = try SpectrumMatch.match(Self.pinkInput(seconds: 8), to: Self.equalisedReference(seconds: 8),
                                           settings: MatchSettings(amount: 0.5)).report
        let none = try SpectrumMatch.match(Self.pinkInput(seconds: 8), to: Self.equalisedReference(seconds: 8),
                                           settings: MatchSettings(amount: 0)).report
        for index in full.curve.gains.indices {
            #expect(abs(half.curve.gains[index] - full.curve.gains[index] / 2) < 1e-9)
        }
        #expect(none.curve.gains.allSatisfy { $0 == 0 })
        #expect(abs(none.distanceAfter - none.distanceBefore) < 0.05, "no EQ, no change")
        #expect(half.distanceAfter > full.distanceAfter && half.distanceAfter < half.distanceBefore)
    }

    @Test func boostsAndCutsStayInsideTheLimits() throws {
        let rate = 48_000.0
        let steep = PCMAudio(channels: [Cookbook.apply([Cookbook.highShelf(3000, gainDB: 15, rate: rate)], to: Signals.pink(seconds: 8, seed: 41))], sampleRate: rate)
        let input = PCMAudio(channels: [Signals.pink(seconds: 8, seed: 42)], sampleRate: rate)
        let report = try SpectrumMatch.match(input, to: steep, settings: MatchSettings(maxBoostDB: 4, maxCutDB: 3)).report
        #expect(report.curve.maxBoost <= 4 && report.curve.maxCut <= 3)
        #expect(report.curve.maxBoost > 3.9 && report.curve.maxCut > 2.9, "and the limits are reached")
    }

    @Test func nothingIsBoostedWhereTheInputIsEmpty() throws {
        // Input low-passed hard at 4 kHz (a band-limited source); reference
        // full-band. The empty top may not be boosted, nor anything under 30 Hz.
        let rate = 48_000.0
        let lowPassed = Cookbook.apply(Array(repeating: Cookbook.lowPass(4000, rate: rate), count: 8), to: Signals.pink(seconds: 8, seed: 51))
        let report = try SpectrumMatch.match(PCMAudio(channels: [lowPassed], sampleRate: rate),
                                             to: PCMAudio(channels: [Signals.pink(seconds: 8, seed: 52)], sampleRate: rate)).report
        for (frequency, gain) in zip(report.curve.frequencies, report.curve.gains) where frequency > 14_000 || frequency < 30 {
            #expect(gain <= 0, "\(frequency) Hz boosted \(gain) dB")
        }
    }

    @Test func differentSampleRatesCompareWithoutResampling() throws {
        let (_, report) = try SpectrumMatch.match(Self.pinkInput(seconds: 10, rate: 44_100), to: Self.equalisedReference(seconds: 10, rate: 48_000))
        print(String(format: "match 44.1 → 48 kHz reference: distance %.2f → %.2f dB", report.distanceBefore, report.distanceAfter))
        #expect(report.distanceAfter < 0.2 && report.distanceBefore > 1.5)
    }

    @Test func loudnessCanFollowTheReference() throws {
        let reference = LoudnessNormalizer.scaledAudio(Self.equalisedReference(seconds: 8), gainDB: 6)
        let report = try SpectrumMatch.match(Self.pinkInput(seconds: 8), to: reference, settings: MatchSettings(matchLoudness: true)).report
        let target = try #require(LoudnessMeter.integrated(reference))
        #expect(abs((report.loudness.after.integrated ?? 0) - target) < 0.05)
    }

    @Test func badSettingsAreRefused() {
        let audio = Signals.stereo(Signals.pink(seconds: 2))
        #expect(throws: AudioMasteringError.self) { try SpectrumMatch.match(audio, to: audio, settings: MatchSettings(amount: 1.5)) }
        #expect(throws: AudioMasteringError.self) { try SpectrumMatch.match(audio, to: audio, settings: MatchSettings(bandsPerOctave: 12)) }
    }
}
