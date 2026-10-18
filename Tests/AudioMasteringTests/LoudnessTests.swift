//
//  LoudnessTests.swift
//  AudioMasteringTests
//
//  Created by David Sherlock on 2026.
//
//  Gain to a target under a true-peak ceiling, over the signals the brief
//  names: a sine, white and pink noise, a transient-heavy drum loop, and
//  FixtureKit's click and noise, each also driven to within a hair of full
//  scale. Every case is checked twice: in memory, and after a round trip
//  through a 24-bit WAV, measured from the file — the number a caller gets.
//

@testable import AudioMastering
import Foundation
import FixtureKit
import Testing

struct LoudnessTests {

    /// A FixtureKit file, read back as audio.
    static func fixture(_ make: (URL) throws -> Fixture) throws -> PCMAudio {
        let scratch = try Scratch("master-fixture")
        let url = scratch.file("fixture.wav")
        _ = try make(url)
        return try AudioFile.read(url).audio
    }

    /// The signals, by name, each with the targets it can reach. "hot" ones
    /// peak at −0.3 dBFS or over.
    static func signals() throws -> [(String, PCMAudio, [LoudnessTarget])] {
        let drums = Signals.drums(seconds: 12)
        let drumPeak = drums.map(abs).max()!
        let all = targets
        return [
            ("sine 1 kHz −20 dBFS", Signals.stereo(Signals.faded(Signals.sine(1000, dBFS: -20, seconds: 10))), all),
            ("sine 100 Hz −0.3 dBFS (hot)", Signals.stereo(Signals.faded(Signals.sine(100, dBFS: -0.3, seconds: 10))), all),
            ("white noise", PCMAudio(channels: [Signals.white(seconds: 10, amplitude: 0.3, seed: 1), Signals.white(seconds: 10, amplitude: 0.3, seed: 2)], sampleRate: 48_000), all),
            ("pink noise", PCMAudio(channels: [Signals.pink(seconds: 10, seed: 5), Signals.pink(seconds: 10, seed: 6)], sampleRate: 48_000), all),
            ("drums −6 dBFS", Signals.stereo(drums.map { $0 * 0.5 / drumPeak }), all),
            ("drums −0.1 dBFS (hot)", Signals.stereo(drums.map { $0 * 0.9886 / drumPeak }), all),
            // A click is all peak (PLR 22.6 dB): −14 LUFS and up would take
            // crushing it, so it is held to the targets a limiter can reach
            // (and `aClickCannotBeMadeLoudAndSaysSo` covers the rest).
            ("fixture click 128 BPM −0.1 dBFS (hot)", try fixture { try AudioFixture.click(bpm: 128, seconds: 10, peakDBFS: -0.1, to: $0) },
             [LoudnessTarget(integrated: -23, truePeak: -1), LoudnessTarget(integrated: -20, truePeak: -1)]),
            ("fixture noise −12 dBFS", try fixture { try AudioFixture.noise(seconds: 10, peakDBFS: -12, to: $0) }, all),
        ]
    }

    static let targets: [LoudnessTarget] = [
        LoudnessTarget(integrated: -14, truePeak: -1),
        LoudnessTarget(integrated: -9, truePeak: -1),
        LoudnessTarget(integrated: -8, truePeak: -0.3),
        LoudnessTarget(integrated: -23, truePeak: -1),
    ]

    @Test func everySignalLandsOnEveryTargetUnderTheCeiling() throws {
        let scratch = try Scratch("master-loudness")
        var worstMiss = 0.0, worstPeak = -100.0, limitedCases = 0
        var cases = 0
        for (name, audio, reachable) in try Self.signals() {
            for target in reachable {
                cases += 1
                let (output, report) = try LoudnessNormalizer.normalize(audio, to: target)
                let label = "\(name) → \(target.integrated) LUFS / \(target.truePeak) dBTP"

                // In memory.
                let miss = (report.after.integrated ?? 0) - target.integrated
                #expect(abs(miss) <= 0.05, "\(label): \(miss) LU off in memory")
                #expect(report.truePeakAfter <= target.truePeak, "\(label): \(report.truePeakAfter) dBTP")

                // From the file.
                let url = scratch.file("out.wav")
                try? FileManager.default.removeItem(at: url)
                try AudioFile.write(output, to: url, as: AudioFileFormat(container: .wav, encoding: .int24))
                let written = try AudioFile.read(url).audio
                let fileLoudness = try #require(LoudnessMeter.integrated(written))
                let filePeak = TruePeak.dBTP(of: written.channels)
                #expect(abs(fileLoudness - target.integrated) <= 0.5, "\(label): file at \(fileLoudness)")
                #expect(filePeak <= target.truePeak, "\(label): file peaks at \(filePeak) dBTP")
                worstMiss = max(worstMiss, abs(fileLoudness - target.integrated))
                worstPeak = max(worstPeak, filePeak - target.truePeak)
                if let limiter = report.limiter {
                    limitedCases += 1
                    #expect(limiter.passes == 1, "\(label): \(limiter.passes) limiter passes")
                }
            }
        }
        print(String(format: "loudness: %d cases, worst miss from the file %.3f LU, highest peak %.3f dB relative to the ceiling, limiter engaged in %d", cases, worstMiss, worstPeak, limitedCases))
        #expect(limitedCases >= 10, "the hot material and the club targets must exercise the limiter")
    }

    @Test func plainGainWhenItFits() throws {
        let audio = Signals.stereo(Signals.faded(Signals.sine(1000, dBFS: -30, seconds: 10)))
        let (output, report) = try LoudnessNormalizer.normalize(audio, to: LoudnessTarget(integrated: -23, truePeak: -1))
        #expect(report.limiter == nil)
        #expect(abs(report.gainDB - 7.037) < 0.01, "−30.037 LUFS to −23 is 7.04 dB")
        // A pure gain: every sample scaled by the same factor.
        let factor = Float(pow(10, report.gainDB / 20))
        let worst = zip(output.channels[0], audio.channels[0]).map { abs($0 - $1 * factor) }.max()!
        #expect(worst < 1e-6)
    }

    @Test func turningDownNeedsNoLimiter() throws {
        let audio = Signals.stereo(Signals.drums(seconds: 8).map { $0 * 1.2 })
        let (_, report) = try LoudnessNormalizer.normalize(audio, to: LoudnessTarget(integrated: -23, truePeak: -1))
        #expect(report.gainDB < 0 && report.limiter == nil)
    }

    @Test func silenceIsRefused() {
        let audio = Signals.stereo([Float](repeating: 0, count: 48_000 * 2))
        #expect(throws: AudioMasteringError.noLoudness("the audio")) {
            try LoudnessNormalizer.normalize(audio, to: LoudnessTarget(integrated: -14))
        }
    }

    // MARK: The limiter itself

    @Test func theLimiterNeverLetsATruePeakThrough() {
        for (gain, ceiling) in [(6.0, -1.0), (12.0, -1.0), (18.0, -0.1), (9.0, -3.0)] {
            let audio = LoudnessNormalizer.scaledAudio(Signals.stereo(Signals.drums(seconds: 6)), gainDB: gain)
            let (limited, report) = TruePeakLimiter.limit(audio, ceilingDBTP: ceiling)
            let peak = TruePeak.dBTP(of: limited.channels)
            #expect(peak <= ceiling, "+\(gain) dB into \(ceiling) dBTP: \(peak)")
            #expect(peak >= ceiling - 0.1, "and it uses the room: \(peak)")
            #expect(report != nil)
        }
    }

    @Test func theLimiterLeavesQuietPassagesBitExact() throws {
        // One loud hit at 1 s in a quiet tone: far from it, the gain is exactly 1.
        var x = Signals.sine(440, dBFS: -30, seconds: 4)
        for i in 0..<480 { x[48_000 + i] += Float(sin(Double(i) * 0.3)) * 1.5 }
        let audio = Signals.stereo(x)
        let (limited, report) = TruePeakLimiter.limit(audio, ceilingDBTP: -1)
        #expect(try #require(report).maxReductionDB > 3)
        // Before the 3 ms look-ahead reaches the hit, not one sample moves.
        let before = (0..<(48_000 - 145)).filter { limited.channels[0][$0] != x[$0] }
        #expect(before.isEmpty, "\(before.count) samples changed ahead of the look-ahead")
        // After it, the release is exponential (τ 100 ms): from 4.6 dB of
        // reduction, within 0.01 dB of unity by 1 s, and exactly unity (in
        // Float) by 2 s.
        let settled = (48_000 + 480 + 48_000)..<x.count
        let worst = settled.map { x[$0] == 0 ? 1 : Double(limited.channels[0][$0] / x[$0]) }.min()!
        #expect(20 * log10(worst) > -0.01)
        let after = ((48_000 + 480 + 96_000)..<x.count).filter { limited.channels[0][$0] != x[$0] }
        #expect(after.isEmpty)
    }

    @Test func aSteadyToneIsLimitedWithoutDistortion() {
        // 3 dB over the ceiling, held: the gain settles to a constant, so the
        // output is the input scaled — no harmonics.
        let x = Signals.faded(Signals.sine(1000, dBFS: 2, seconds: 3))
        let (limited, _) = TruePeakLimiter.limit(Signals.stereo(x), ceilingDBTP: -1)
        let middle = 48_000..<96_000
        let ratio = Double(limited.channels[0][middle.lowerBound + 12]) / Double(x[middle.lowerBound + 12])
        var residual = 0.0, signal = 0.0
        for i in middle {
            residual += pow(Double(limited.channels[0][i]) - ratio * Double(x[i]), 2)
            signal += pow(Double(limited.channels[0][i]), 2)
        }
        let distortion = 10 * log10(residual / signal)
        print(String(format: "limiter on a steady 1 kHz tone 3 dB over: residual %.1f dB", distortion))
        #expect(distortion < -80)
    }

    /// Pushes `x` `over` dB into a −1 dBTP ceiling.
    static func pushed(_ x: [Float], over: Double) -> (input: PCMAudio, output: PCMAudio) {
        let input = LoudnessNormalizer.scaledAudio(Signals.mono(x), gainDB: -1 - TruePeak.dBTP(of: [x]) + over)
        return (input, TruePeakLimiter.limit(input, ceilingDBTP: -1).audio)
    }

    /// What the output holds that the input scaled does not, dB under the output.
    static func null(_ input: PCMAudio, _ output: PCMAudio) -> Double {
        let x = input.channels[0], y = output.channels[0]
        let scale = zip(x, y).map { Double($0) * Double($1) }.reduce(0, +) / x.map { Double($0) * Double($0) }.reduce(0, +)
        var residual = 0.0, signal = 0.0
        for i in x.indices {
            residual += pow(Double(y[i]) - scale * Double(x[i]), 2)
            signal += Double(y[i]) * Double(y[i])
        }
        return 10 * log10(residual / signal)
    }

    @Test func modestLimitingIsTransparent() {
        // A bass tone 2 dB into the ceiling: the gain cannot be steady (the
        // waveform peaks every 5 ms), so this is the distortion figure.
        let bass = Self.pushed(Signals.faded(Signals.sine(100, dBFS: -6, seconds: 4)), over: 2)
        let bassNull = Self.null(bass.input, bass.output)
        // Broadband material 2 dB over: the tonal balance must not move.
        let pink = Self.pushed(Signals.pink(seconds: 6, rmsDBFS: -14), over: 2)
        let pinkShift = SpectrumMatch.distance(SpectrumMatch.spectrum(of: pink.input), SpectrumMatch.spectrum(of: pink.output))
        let drums = Self.pushed(Signals.drums(seconds: 8), over: 2)
        let drumShift = SpectrumMatch.distance(SpectrumMatch.spectrum(of: drums.input), SpectrumMatch.spectrum(of: drums.output))
        print(String(format: "limiter 2 dB over: 100 Hz tone residual %.1f dB; balance shift pink %.3f dB, drums %.3f dB", bassNull, pinkShift, drumShift))
        #expect(bassNull < -40)
        #expect(pinkShift < 0.05)
        #expect(drumShift < 0.5)
    }

    @Test func aClickCannotBeMadeLoudAndSaysSo() throws {
        // −14 LUFS from a click track at −22.7 with its peak at −0.1 dBFS: the
        // limiter takes the peaks, the release swallows each 30 ms burst, and
        // the loudness stops rising. The result must say it missed — under
        // the ceiling still — rather than pretend.
        let click = try Self.fixture { try AudioFixture.click(bpm: 128, seconds: 10, peakDBFS: -0.1, to: $0) }
        let (_, report) = try LoudnessNormalizer.normalize(click, to: LoudnessTarget(integrated: -14, truePeak: -1))
        let reached = try #require(report.after.integrated)
        #expect(reached < -14.5, "this target is out of reach; \(reached) would mean the click was crushed")
        #expect(report.truePeakAfter <= -1)
        #expect(report.gainDB <= LoudnessNormalizer.maximumGainDB)
    }

    @Test func slidingMinimumAndBoxesAreWhatTheyClaim() {
        let x: [Double] = [1, 0.5, 0.8, 0.2, 0.9, 1, 1, 0.7]
        #expect(TruePeakLimiter.slidingMinimum(x, window: 3) == [1, 0.5, 0.5, 0.2, 0.2, 0.2, 0.9, 0.7])
        let averaged = TruePeakLimiter.movingAverage([0, 0, 0, 0], length: 2)
        #expect(averaged == [0.5, 0, 0, 0])
    }
}
