//
//  FileTests.swift
//  AudioMasteringTests
//
//  Created by David Sherlock on 2026.
//
//  Writing every container and encoding Apple's encoders offer, reading each
//  back, and the finishing steps a batch uses.
//

@testable import AudioMastering
import Foundation
import Testing

struct FileTests {

    @Test func everyFormatRoundTrips() throws {
        let scratch = try Scratch("master-files")
        let audio = PCMAudio(channels: [Signals.faded(Signals.pink(seconds: 1, rmsDBFS: -20, rate: 44_100, seed: 1)),
                                        Signals.faded(Signals.pink(seconds: 1, rmsDBFS: -20, rate: 44_100, seed: 2))], sampleRate: 44_100)
        let cases: [(Container, SampleEncoding, Float)] = [
            (.wav, .int16, 1.0 / 16_384), (.wav, .int24, 1.0 / 4_000_000), (.wav, .float32, 0),
            (.aiff, .int24, 1.0 / 4_000_000), (.aiff, .float32, 0), (.caf, .float32, 0),
            (.m4a, .int16, 1.0 / 16_384), (.m4a, .int24, 1.0 / 4_000_000), (.flac, .int24, 1.0 / 4_000_000),
        ]
        for (container, encoding, tolerance) in cases {
            let url = scratch.file("x-\(container)-\(encoding).\(container.fileExtension)")
            try AudioFile.write(audio, to: url, as: AudioFileFormat(container: container, encoding: encoding))
            let (back, format) = try AudioFile.read(url)
            #expect(back.frameCount == audio.frameCount && back.sampleRate == 44_100 && back.channelCount == 2)
            #expect(format.bitDepth == encoding.bits, "\(container) \(encoding): \(format.bitDepth ?? 0) bits")
            let worst = zip(back.channels[1], audio.channels[1]).map { abs($0 - $1) }.max()!
            #expect(worst <= tolerance, "\(container) \(encoding): \(worst)")
        }
    }

    @Test func unwritablePairingsAreRefusedBeforeWriting() throws {
        let scratch = try Scratch("master-files")
        let audio = Signals.stereo(Signals.sine(1000, dBFS: -6, seconds: 0.5))
        for format in [AudioFileFormat(container: .flac, encoding: .int16), AudioFileFormat(container: .m4a, encoding: .float32)] {
            #expect(throws: AudioMasteringError.self) { try AudioFile.write(audio, to: scratch.file("x.\(format.container.fileExtension)"), as: format) }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.url.path).isEmpty, "nothing left behind")
    }

    @Test func anExistingFileIsNotReplacedUnlessAsked() throws {
        let scratch = try Scratch("master-files")
        let url = scratch.file("keep.wav")
        try Data("not audio".utf8).write(to: url)
        let audio = Signals.stereo(Signals.sine(1000, dBFS: -6, seconds: 0.5))
        // Refused before any work, with the reason the CLI's --force hint keys on.
        #expect(throws: AudioMasteringError.cannotWrite("keep.wav", reason: "a file is already there")) {
            try AudioFile.write(audio, to: url, as: AudioFileFormat(container: .wav))
        }
        #expect(try Data(contentsOf: url) == Data("not audio".utf8))
        try AudioFile.write(audio, to: url, as: AudioFileFormat(container: .wav), replacing: true)
        #expect(try AudioFile.read(url).audio.frameCount == audio.frameCount)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.url.path) == ["keep.wav"], "no partial file left")
    }

    @Test func sixteenBitIsDitheredTheSameEveryTime() throws {
        let scratch = try Scratch("master-files")
        let audio = Signals.stereo(Signals.faded(Signals.sine(440, dBFS: -40, seconds: 1)))
        try AudioFile.write(audio, to: scratch.file("a.wav"), as: AudioFileFormat(container: .wav, encoding: .int16))
        try AudioFile.write(audio, to: scratch.file("b.wav"), as: AudioFileFormat(container: .wav, encoding: .int16))
        #expect(try Data(contentsOf: scratch.file("a.wav")) == Data(contentsOf: scratch.file("b.wav")))
        // Dither is ±1 LSB TPDF: the error stays inside 1.5 LSB and is not zero.
        let back = try AudioFile.read(scratch.file("a.wav")).audio
        let errors = zip(back.channels[0], audio.channels[0]).map { abs($0 - $1) }
        #expect(errors.max()! <= 1.5 / 32_768 && errors.max()! > 0.5 / 32_768)
    }

    // MARK: Finishing

    @Test func trimCutsToTheFirstAndLastAudibleSample() throws {
        let tone = Signals.faded(Signals.sine(1000, dBFS: -12, seconds: 2))
        let x = [Float](repeating: 0.0005, count: 4800) + tone + [Float](repeating: 0, count: 9600)  // 0.0005 = −66 dBFS
        let settings = FinishSettings(target: LoudnessTarget(integrated: -14), trimSilence: true)
        let (out, report) = try PreviewFinisher.finish(Signals.stereo(x), settings: settings)
        let first = tone.firstIndex { abs($0) > 0.001 }!, last = tone.lastIndex { abs($0) > 0.001 }!
        #expect(out.frameCount == last - first + 1)
        #expect(abs(report.trimmedStart - Double(4800 + first) / 48_000) < 1e-9)
        #expect(abs(report.trimmedEnd - Double(9600 + tone.count - 1 - last) / 48_000) < 1e-9)
        #expect(abs((report.loudness.after.integrated ?? 0) + 14) < 0.05)
    }

    @Test func fadesAreRaisedCosinesHeldToHalfTheFile() {
        let ones = Signals.mono([Float](repeating: 1, count: 48_000))
        let faded = PreviewFinisher.fade(ones, inMs: 10, outMs: 20)
        let x = faded.audio.channels[0]
        #expect(x[0] == 0 && x[240] > 0.49 && x[240] < 0.51 && x[480] == 1)
        // A raised cosine, not a line: a quarter of the way in it is at 0.146.
        #expect(abs(x[120] - 0.1464) < 0.002)
        #expect(x[47_999] < 1e-6 && abs(x[48_000 - 480] - 0.5) < 0.01)
        let long = PreviewFinisher.fade(ones, inMs: 900, outMs: 900)
        #expect(long.inMs == 500 && long.outMs == 500)
    }

    @Test func renamePatterns() throws {
        let pattern = try RenamePattern("{index:3} {slug} ({parent})")
        #expect(try pattern.render(name: "Bass 01 — Reese!!", index: 7, parent: "Basses") == "007 bass-01-reese (Basses)")
        #expect(try RenamePattern("{name}").render(name: "a/b:c", index: 1, parent: "") == "a-b-c")
        #expect(throws: AudioMasteringError.self) { try RenamePattern("{nope}") }
        #expect(throws: AudioMasteringError.self) { try RenamePattern("{name") }
        #expect(throws: AudioMasteringError.self) { try RenamePattern("preview") }
        #expect(RenamePattern.slug("  Ünïcode Pad 2  ") == "ünïcode-pad-2")
    }

    @Test func presetsCarryTheirNumbersAndSources() {
        #expect(LoudnessPreset.streaming.target == LoudnessTarget(integrated: -14, truePeak: -1))
        #expect(LoudnessPreset.apple.target.integrated == -16)
        #expect(LoudnessPreset.club.target.integrated == -9)
        #expect(LoudnessPreset.broadcast.target.integrated == -23)
        #expect(LoudnessPreset.allCases.allSatisfy { !$0.source.isEmpty })
        #expect(LoudnessPreset.named("Broadcast") == .broadcast)
    }
}
