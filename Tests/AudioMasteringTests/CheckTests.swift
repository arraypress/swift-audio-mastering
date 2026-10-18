//
//  CheckTests.swift
//  AudioMasteringTests
//
//  Created by David Sherlock on 2026.
//
//  Each `check` measurement against a signal built to have a known answer,
//  and each verdict on both sides of its line.
//

@testable import AudioMastering
import AVFoundation
import Foundation
import Testing

struct CheckTests {

    static let pcm24 = SourceFormat(container: "WAV", codec: "PCM", sampleRate: 48_000, channels: 2, bitDepth: 24, isFloat: false, isLossy: false, frames: 0)

    static func check(_ audio: PCMAudio, target: LoudnessTarget? = nil) -> CheckReport {
        AudioCheck.inspect(audio, format: pcm24, target: target)
    }

    static func level(_ report: CheckReport, _ check: String) -> VerdictLevel? {
        report.verdicts.first { $0.check == check }?.level
    }

    @Test func aCleanMasterPassesEverything() {
        let pink = PCMAudio(channels: [Signals.faded(Signals.pink(seconds: 10, seed: 1)), Signals.faded(Signals.pink(seconds: 10, seed: 2))], sampleRate: 48_000)
        let (audio, _) = try! LoudnessNormalizer.normalize(pink, to: LoudnessTarget(integrated: -14))
        let report = Self.check(audio)
        #expect(report.worst <= .info, "\(report.verdicts.filter { $0.level > .info })")
        #expect(abs((report.loudness.integrated ?? 0) + 14) < 0.05)
        #expect(report.truePeak <= -1)
    }

    @Test func clippingIsRunsAtFullScale() {
        // A sine driven past full scale and flattened at ±1: every half cycle
        // is a run of samples on the rail.
        let clipped = Signals.sine(100, dBFS: 3, seconds: 2).map { min(max($0, -1), 1) }
        let report = Self.check(Signals.stereo(clipped))
        #expect(report.clipping.runs == 2 * 2 * 100 * 2, "two runs per cycle, per channel")
        #expect(Self.level(report, "clipping") == .fail)
        // One or two samples at full scale are a peak, not a clip.
        var touch = Signals.sine(100, dBFS: -6, seconds: 1)
        touch[1000] = 1; touch[1001] = 1; touch[5000] = -1
        let touched = Self.check(Signals.mono(touch))
        #expect(touched.clipping.runs == 0 && touched.clipping.fullScaleSamples == 3)
        #expect(Self.level(touched, "clipping") == .ok)
        // Exactly three in a row is.
        touch[7000] = 1; touch[7001] = 1; touch[7002] = 1
        #expect(Self.check(Signals.mono(touch)).clipping.runs == 1)
    }

    @Test func floatOversAreSamplePeakFailures() {
        let hot = Signals.faded(Signals.sine(1000, dBFS: 2, seconds: 2))
        let report = Self.check(Signals.stereo(hot))
        #expect(report.clipping.overs > 0)
        #expect(Self.level(report, "sample-peak") == .fail)
        #expect(Self.level(report, "true-peak") == .fail)
    }

    @Test func dcOffsetIsTheChannelMean() {
        let tone = Signals.sine(1000, dBFS: -12, seconds: 2)
        for (offset, expected) in [(0.0005, VerdictLevel.ok), (0.005, .warn), (0.02, .fail)] {
            let report = Self.check(Signals.stereo(tone.map { $0 + Float(offset) }))
            #expect(abs(report.dcOffset - 20 * log10(offset)) < 0.1)
            #expect(Self.level(report, "dc-offset") == expected, "\(offset)")
        }
    }

    @Test func silenceAtTheEndsIsMeasuredToTheSample() {
        let tone = Signals.sine(1000, dBFS: -12, seconds: 2)
        let x = [Float](repeating: 0, count: 24_000) + tone + [Float](repeating: 0, count: 96_000)
        let report = Self.check(Signals.stereo(x))
        // The sine's first sample is 0, its second is above −60 dBFS.
        #expect(abs(report.leadingSilence - 24_001 / 48_000) < 1e-9)
        #expect(abs(report.trailingSilence - (96_000 + 1) / 48_000) < 2 / 48_000)
        #expect(Self.level(report, "leading-silence") == .warn)
        #expect(Self.level(report, "trailing-silence") == .warn)
        let silent = Self.check(Signals.stereo([Float](repeating: 0, count: 48_000)))
        #expect(Self.level(silent, "silence") == .fail)
    }

    @Test func stereoCorrelationAndMonoLoss() {
        let a = Signals.pink(seconds: 8, seed: 3), b = Signals.pink(seconds: 8, seed: 4)
        let identical = Self.check(PCMAudio(channels: [a, a], sampleRate: 48_000))
        #expect(abs((identical.correlation ?? 0) - 1) < 1e-6)
        #expect(abs(identical.monoLoss ?? 1) < 0.01)

        let unrelated = Self.check(PCMAudio(channels: [a, b], sampleRate: 48_000))
        print(String(format: "check: unrelated channels correlate %.3f, lose %.2f dB in mono", unrelated.correlation ?? 9, unrelated.monoLoss ?? 9))
        #expect(abs(unrelated.correlation ?? 1) < 0.05)
        #expect(abs((unrelated.monoLoss ?? 0) + 3.01) < 0.15)
        #expect(Self.level(unrelated, "mono") == .ok)

        let inverted = Self.check(PCMAudio(channels: [a, a.map { -$0 }], sampleRate: 48_000))
        #expect(abs((inverted.correlation ?? 0) + 1) < 1e-6)
        #expect(Self.level(inverted, "correlation") == .fail)
        #expect(Self.level(inverted, "mono") == .fail)

        // A bass line in opposite phase under a shared pad: some of it cancels.
        let bass = Signals.sine(60, dBFS: -8, seconds: 8), pad = Signals.pink(seconds: 8, rmsDBFS: -26, seed: 5)
        let wrong = Self.check(PCMAudio(channels: [zip(bass, pad).map { $0 + $1 }, zip(bass, pad).map { -$0 + $1 }], sampleRate: 48_000))
        #expect((wrong.monoLoss ?? 0) < Thresholds.monoLossWarn)
        #expect(Self.level(wrong, "mono")! >= .warn)
    }

    @Test func crestFactorOfASineIsThreeDecibels() {
        let report = Self.check(Signals.stereo(Signals.sine(1000, dBFS: -6, seconds: 4)))
        #expect(abs(report.crestFactor - 3.01) < 0.02)
    }

    @Test func aTargetIsJudgedWithinHalfAnLU() {
        let pink = Signals.stereo(Signals.faded(Signals.pink(seconds: 10, seed: 9)))
        let (audio, _) = try! LoudnessNormalizer.normalize(pink, to: LoudnessTarget(integrated: -16))
        #expect(Self.level(Self.check(audio, target: LoudnessTarget(integrated: -16)), "loudness") == .ok)
        #expect(Self.level(Self.check(audio, target: LoudnessTarget(integrated: -15.3)), "loudness") == .warn)
        #expect(Self.level(Self.check(audio, target: LoudnessTarget(integrated: -14)), "loudness") == .fail)
    }

    @Test func theFormatIsReadFromTheFile() throws {
        let scratch = try Scratch("master-check")
        let audio = Signals.stereo(Signals.faded(Signals.sine(1000, dBFS: -12, seconds: 2)), rate: 44_100)
        let wav = scratch.file("a.wav")
        try AudioFile.write(audio, to: wav, as: AudioFileFormat(container: .wav, encoding: .int16))
        let report = try AudioCheck.inspect(wav)
        #expect(report.format.bitDepth == 16 && report.format.codec == "PCM" && report.format.sampleRate == 44_100 && !report.format.isLossy)
        #expect(Self.level(report, "format") == .ok)

        // An AAC file, written with Apple's encoder for the test only.
        let m4a = scratch.file("b.m4a")
        do {
            let file = try AVAudioFile(forWriting: m4a, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000])
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(audio.frameCount))!
            buffer.frameLength = AVAudioFrameCount(audio.frameCount)
            for c in 0..<2 { audio.channels[c].withUnsafeBufferPointer { buffer.floatChannelData![c].update(from: $0.baseAddress!, count: audio.frameCount) } }
            try file.write(from: buffer)
        }
        let lossy = try AudioCheck.inspect(m4a)
        #expect(lossy.format.isLossy && lossy.format.codec == "AAC" && lossy.format.bitDepth == nil)
        #expect(Self.level(lossy, "format") == .warn)
    }

    @Test func aMissingFileIsNotFound() {
        #expect(throws: AudioMasteringError.fileNotFound("/nonexistent/x.wav")) { try AudioCheck.inspect(URL(fileURLWithPath: "/nonexistent/x.wav")) }
    }
}
