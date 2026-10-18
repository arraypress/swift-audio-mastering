//
//  ConformanceTests.swift
//  AudioMasteringTests
//
//  Created by David Sherlock on 2026.
//
//  The meter against the EBU's conformance cases, synthesised here with the
//  levels and durations Tech 3341 (loudness, true peak) and Tech 3342
//  (loudness range) give, and against ITU-R BS.2217-style true-peak sines.
//  The expected values are the documents' (−23.0 LUFS, 10 LU…) or, where a
//  case is built here, worked out from the construction: a sine of amplitude
//  A has a true peak of exactly 20·log10(A) whatever its phase.
//
//  Each test asserts the document's tolerance AND the accuracy measured
//  when this was written (the README records it), so a change that loses
//  accuracy fails before it fails the standard.
//

import AudioMastering
import Foundation
import Testing

struct ConformanceTests {

    /// Tech 3341's tolerance for M, S and I.
    static let loudnessTolerance = 0.1
    /// The accuracy measured on these cases when written: the worst was
    /// 3341-6 at −0.060 LU (the K-filter's gain at 1 kHz is 0.037 dB under
    /// the 0.691 the formula's constant assumes).
    static let measuredLoudness = 0.07

    static func expectLoudness(_ value: Double?, _ expected: Double, _ label: String) {
        guard let value else { Issue.record("\(label): no value"); return }
        print(String(format: "conformance %@: %.3f (expected %.1f, Δ %+.3f)", label, value, expected, value - expected))
        #expect(abs(value - expected) <= loudnessTolerance, "\(label): \(value) vs \(expected)")
        #expect(abs(value - expected) <= measuredLoudness, "\(label): \(value) drifted from the measured accuracy")
    }

    // MARK: Tech 3341 — loudness

    @Test func case1StereoSineAtMinus23() {
        let summary = LoudnessMeter.measure(Signals.stereo(Signals.sine(1000, dBFS: -23, seconds: 20)))
        Self.expectLoudness(summary.integrated, -23, "3341-1 I")
        Self.expectLoudness(summary.momentaryMax, -23, "3341-1 M")
        Self.expectLoudness(summary.shortTermMax, -23, "3341-1 S")
    }

    @Test func case2StereoSineAtMinus33() {
        let summary = LoudnessMeter.measure(Signals.stereo(Signals.sine(1000, dBFS: -33, seconds: 20)))
        Self.expectLoudness(summary.integrated, -33, "3341-2 I")
        Self.expectLoudness(summary.momentaryMax, -33, "3341-2 M")
        Self.expectLoudness(summary.shortTermMax, -33, "3341-2 S")
    }

    @Test func case3RelativeGateDropsTheQuietParts() {
        let x = Signals.sequence([(10, -36), (60, -23), (10, -36)])
        Self.expectLoudness(LoudnessMeter.integrated(Signals.stereo(x)), -23, "3341-3 I")
    }

    @Test func case4AbsoluteGateDropsNearSilence() {
        let x = Signals.sequence([(10, -72), (10, -36), (60, -23), (10, -36), (10, -72)])
        Self.expectLoudness(LoudnessMeter.integrated(Signals.stereo(x)), -23, "3341-4 I")
    }

    @Test func case6FiveChannelWeights() {
        // L, R at −28 dBFS, C at −24, Ls, Rs at −30, weighted 1.41.
        let levels = [-28.0, -28, -24, -30, -30]
        let audio = PCMAudio(channels: levels.map { Signals.sine(1000, dBFS: $0, seconds: 20) }, sampleRate: 48_000)
        Self.expectLoudness(LoudnessMeter.integrated(audio), -23, "3341-6 I (5.0)")
    }

    @Test func aSinesLoudnessIsWhatTheFiltersResponsePredicts() {
        // Exactness, which the ±0.1 LU tolerances cannot give: a stereo sine
        // of amplitude A reads −0.691 + 20·log10(A) + 20·log10|H(f)|, with
        // |H| the K-filter's frequency response — worked out here from the
        // coefficients in the frequency domain, not by filtering.
        func response(_ c: [Double], _ f: Double, _ rate: Double) -> Double {
            let w = 2 * Double.pi * f / rate
            var magnitude = 1.0
            for s in 0..<2 {
                let (b0, b1, b2, a1, a2) = (c[s * 5], c[s * 5 + 1], c[s * 5 + 2], c[s * 5 + 3], c[s * 5 + 4])
                let nr = b0 + b1 * cos(w) + b2 * cos(2 * w), ni = -(b1 * sin(w) + b2 * sin(2 * w))
                let dr = 1 + a1 * cos(w) + a2 * cos(2 * w), di = -(a1 * sin(w) + a2 * sin(2 * w))
                magnitude *= ((nr * nr + ni * ni) / (dr * dr + di * di)).squareRoot()
            }
            return magnitude
        }
        for (frequency, rate) in [(1000.0, 48_000.0), (100.0, 44_100.0), (5000.0, 48_000.0)] {
            let measured = LoudnessMeter.integrated(Signals.stereo(Signals.sine(frequency, dBFS: -20, seconds: 10, rate: rate), rate: rate))!
            let predicted = -0.691 - 20 + 20 * log10(response(LoudnessMeter.kWeighting(sampleRate: rate), frequency, rate))
            print(String(format: "conformance %g Hz at %g kHz: %.4f LUFS, predicted %.4f", frequency, rate / 1000, measured, predicted))
            #expect(abs(measured - predicted) < 0.005)
        }
        // And the response is the standard's: +4 dB above the shelf, ~0 at 1 kHz.
        #expect(abs(20 * log10(response(LoudnessMeter.kWeighting(sampleRate: 48_000), 10_000, 48_000)) - 4.0) < 0.1)
    }

    @Test func theFiltersAreDesignedAtTheFilesOwnRate() {
        for rate in [44_100.0, 96_000.0] {
            let x = Signals.sine(1000, dBFS: -23, seconds: 20, rate: rate)
            Self.expectLoudness(LoudnessMeter.integrated(Signals.stereo(x, rate: rate)), -23, "3341-1 at \(Int(rate))")
        }
    }

    @Test func monoIsOneChannelNotTwo() {
        // BS.1770 sums the channels present: one channel is 3.01 dB under two.
        let summary = LoudnessMeter.measure(Signals.mono(Signals.sine(1000, dBFS: -23, seconds: 20)))
        Self.expectLoudness(summary.integrated, -26.01, "mono 1 kHz at −23 dBFS")
    }

    @Test func shortTermIsConstantOverAThreeSecondPeriod() {
        // 1.5 s at −20 and 1.5 s at −30, repeated: every 3 s window holds one
        // period, so S is flat at the power mean of the two levels.
        let x = Signals.sequence(Array(repeating: [(1.5, -20.0), (1.5, -30.0)], count: 8).flatMap { $0 })
        var meter = LoudnessMeter(sampleRate: 48_000, channels: 2)
        meter.add([x, x])
        let expected = 10 * log10((pow(10, -2.0) + pow(10, -3.0)) / 2)
        let values = meter.shortTerm
        Self.expectLoudness(values.min(), expected, "S constant, lowest")
        Self.expectLoudness(values.max(), expected, "S constant, highest")
    }

    @Test func momentaryIsConstantOverA400msPeriod() {
        let x = Signals.sequence(Array(repeating: [(0.2, -20.0), (0.2, -30.0)], count: 50).flatMap { $0 })
        var meter = LoudnessMeter(sampleRate: 48_000, channels: 2)
        meter.add([x, x])
        let expected = 10 * log10((pow(10, -2.0) + pow(10, -3.0)) / 2)
        Self.expectLoudness(meter.momentary.min(), expected, "M constant, lowest")
        Self.expectLoudness(meter.momentary.max(), expected, "M constant, highest")
    }

    @Test func silenceAndShortClipsHaveNoLoudness() {
        #expect(LoudnessMeter.integrated(Signals.stereo([Float](repeating: 0, count: 96_000))) == nil)
        let short = LoudnessMeter.measure(Signals.stereo(Signals.sine(1000, dBFS: -20, seconds: 0.35)))
        #expect(short.integrated == nil, "under one 400 ms block")
        let twoSeconds = LoudnessMeter.measure(Signals.stereo(Signals.sine(1000, dBFS: -20, seconds: 2)))
        #expect(twoSeconds.integrated != nil && twoSeconds.shortTermMax == nil && twoSeconds.range == nil,
                "short-term and range need 3 s")
    }

    @Test func aProgrammeEntirelyUnderTheAbsoluteGateHasNoLoudness() {
        // −75 dBFS is under the −70 LUFS gate throughout: no integrated
        // loudness, where −68 dBFS just clears it.
        #expect(LoudnessMeter.integrated(Signals.stereo(Signals.sine(1000, dBFS: -75, seconds: 10))) == nil)
        Self.expectLoudness(LoudnessMeter.integrated(Signals.stereo(Signals.sine(1000, dBFS: -68, seconds: 10))), -68, "just over the gate")
    }

    @Test func feedingInChunksMatchesFeedingAtOnce() {
        let x = Signals.white(seconds: 7.37, amplitude: 0.3)
        var whole = LoudnessMeter(sampleRate: 48_000, channels: 1)
        whole.add([x])
        var pieces = LoudnessMeter(sampleRate: 48_000, channels: 1)
        var start = 0
        for size in [1, 999, 4800, 12_345, 100_000] + Array(repeating: 77_777, count: 10) where start < x.count {
            let end = min(start + size, x.count)
            pieces.add([Array(x[start..<end])])
            start = end
        }
        #expect(pieces.steps.count == whole.steps.count)
        #expect(abs((pieces.integrated ?? 0) - (whole.integrated ?? 1)) < 1e-9)
    }

    // MARK: Tech 3342 — loudness range

    static func expectRange(_ segments: [(Double, Double)], _ expected: Double, _ label: String) {
        let x = Signals.sequence(segments)
        let range = LoudnessMeter.measure(Signals.stereo(x)).range
        guard let range else { Issue.record("\(label): no range"); return }
        print(String(format: "conformance %@: %.3f LU (expected %.0f, Δ %+.3f)", label, range, expected, range - expected))
        #expect(abs(range - expected) <= 1, "\(label): Tech 3342 allows ±1 LU")
        #expect(abs(range - expected) <= 0.1, "\(label): drifted from the measured accuracy")
    }

    @Test func range1() { Self.expectRange([(20, -20), (20, -30)], 10, "3342-1 LRA") }
    @Test func range2() { Self.expectRange([(20, -20), (20, -15)], 5, "3342-2 LRA") }
    @Test func range3() { Self.expectRange([(20, -40), (20, -20)], 20, "3342-3 LRA") }
    @Test func range4() { Self.expectRange([(20, -50), (20, -35), (20, -20), (20, -35), (20, -50)], 15, "3342-4 LRA") }

    @Test func rangeOfARampIsItsPercentileSpread() {
        // A 1 kHz tone ramped from −40 to −10 dBFS over 60 s: short-term
        // loudness is (nearly) uniform in dB, so after the gates the range is
        // 0.95 − 0.10 = 0.85 of the span kept. The gate itself is worked out
        // here from the ideal short-term values (the level at each 3 s
        // window's centre), not by the code under test.
        let rate = 48_000.0, seconds = 60.0
        let x = (0..<Int(seconds * rate)).map { i -> Float in
            let t = Double(i) / rate
            return Float(pow(10, (-40 + 30 * t / seconds) / 20) * sin(2 * .pi * 1000 * t))
        }
        let measured = LoudnessMeter.measure(Signals.stereo(x)).range
        let ideal = stride(from: 1.5, through: seconds - 1.5, by: 0.1).map { -40 + 30 * $0 / seconds }
        let mean = 10 * log10(ideal.map { pow(10, $0 / 10) }.reduce(0, +) / Double(ideal.count))
        let expected = 0.85 * (ideal.max()! - (mean - 20))
        print(String(format: "conformance ramp LRA: %.3f LU (expected %.3f)", measured ?? .nan, expected))
        #expect(abs((measured ?? 0) - expected) < 0.3)
    }

    // MARK: True peak — Tech 3341 cases 15–19 / BS.2217

    static func expectTruePeak(frequency: Double, amplitude: Double, phase: Double, rate: Double = 48_000, _ label: String) {
        let x = Signals.faded(Signals.sine(frequency, amplitude: amplitude, seconds: 1, rate: rate, phase: phase), rate: rate)
        let measured = TruePeak.dBTP(of: [x, x])
        let expected = 20 * log10(amplitude)
        print(String(format: "conformance %@: %.3f dBTP (expected %.3f, Δ %+.3f)", label, measured, expected, measured - expected))
        #expect(measured - expected <= 0.2 && measured - expected >= -0.4, "\(label): Tech 3341 allows +0.2/−0.4 dB")
        #expect(abs(measured - expected) <= 0.01, "\(label): drifted from the measured accuracy")
    }

    @Test func truePeakCases() {
        for rate in [48_000.0, 44_100.0] {
            let r = Int(rate / 1000)
            Self.expectTruePeak(frequency: rate / 4, amplitude: 0.5, phase: 0, rate: rate, "3341-15 fs/4 0° @\(r)k")
            Self.expectTruePeak(frequency: rate / 4, amplitude: 0.5, phase: 45, rate: rate, "3341-16 fs/4 45° @\(r)k")
            Self.expectTruePeak(frequency: rate / 6, amplitude: 0.5, phase: 60, rate: rate, "3341-17 fs/6 60° @\(r)k")
            Self.expectTruePeak(frequency: rate / 8, amplitude: 0.5, phase: 67.5, rate: rate, "3341-18 fs/8 67.5° @\(r)k")
            Self.expectTruePeak(frequency: rate / 4, amplitude: 1.41, phase: 45, rate: rate, "3341-19 fs/4 45° +3 dB @\(r)k")
        }
    }

    @Test func theInterSamplePeakIsAboveTheSamplePeak() {
        // fs/4 at 45°: every sample at ±0.354 of a 0.5 sine — 3 dB under the true peak.
        let x = Signals.faded(Signals.sine(12_000, amplitude: 0.5, seconds: 1, phase: 45))
        let samplePeak = 20 * log10(Double(x.map(abs).max()!))
        #expect(abs(samplePeak - (-9.03)) < 0.01)
        #expect(abs(TruePeak.dBTP(of: [x]) - (-6.02)) < 0.01)
    }

    @Test func theWorstUnderReadAcrossTheBand() {
        // Not a conformance case: the price of a 4× grid, measured over sines
        // from 1 to 20 kHz at 13 phases each. Faded in and out, because a sine
        // that starts at full level against silence really does ring over its
        // amplitude when reconstructed (+1.0 dB, measured), and that is the
        // edge being measured rather than the sine.
        var worstUnder = 0.0, worstOver = 0.0
        for frequency in stride(from: 1000.0, through: 20_000, by: 500) {
            for phase in stride(from: 0.0, to: 90, by: 7) {
                let x = Signals.faded(Signals.sine(frequency, amplitude: 0.5, seconds: 0.05, phase: phase))
                let error = TruePeak.dBTP(of: [x]) - 20 * log10(0.5)
                worstUnder = min(worstUnder, error)
                worstOver = max(worstOver, error)
            }
        }
        print(String(format: "true peak 1–20 kHz @48k: worst under-read %.3f dB, worst over-read %+.3f dB", worstUnder, worstOver))
        #expect(worstUnder >= -0.3 && worstOver <= 0.01)
    }
}
