//
//  AudioFile.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  Files in and out. Reading goes through AudioTimbre's `AudioDecoder`
//  (swift-media-kit, the decoder muse already uses): whatever AVFoundation
//  opens arrives as deinterleaved float at the file's own rate. What the
//  decoder does not say — bit depth, codec, lossy or not — comes from the
//  file's own stream description.
//
//  Writing is AVAudioFile, into a temporary file beside the destination
//  that is moved into place only once it is complete and closed: the
//  writer flushes its header on deinit, a reader that arrives earlier
//  sees zero frames, and a failed write must not leave half a file under
//  the name a caller asked for.
//

import AudioTimbre
import AudioToolbox
import AVFoundation
import Foundation

/// Reading and writing audio files.
public enum AudioFile {

    /// Decodes a file to float samples and reports what it was on disk.
    public static func read(_ url: URL) throws -> (audio: PCMAudio, format: SourceFormat) {
        let format = try self.format(of: url)
        do {
            let decoded = try AudioDecoder.decode(fileAt: url)
            return (PCMAudio(channels: decoded.channels, sampleRate: decoded.sampleRate), format)
        } catch let error as AudioTimbreError {
            throw AudioMasteringError.unreadable(url.lastPathComponent, reason: error.localizedDescription)
        }
    }

    /// What a file holds on disk, without decoding it.
    public static func format(of url: URL) throws -> SourceFormat {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AudioMasteringError.fileNotFound(url.path)
        }
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url)
        } catch {
            throw AudioMasteringError.unreadable(url.lastPathComponent, reason: error.localizedDescription)
        }
        let description = file.fileFormat.streamDescription.pointee
        let codec = Self.codecName(description.mFormatID)
        let lossless: Set<AudioFormatID> = [kAudioFormatLinearPCM, kAudioFormatAppleLossless, kAudioFormatFLAC]
        let bits: Int?
        switch description.mFormatID {
        case kAudioFormatLinearPCM:
            bits = Int(description.mBitsPerChannel)
        case kAudioFormatAppleLossless, kAudioFormatFLAC:
            // The source bit depth lives in the flags: 1 → 16, 2 → 20, 3 → 24, 4 → 32.
            bits = [1: 16, 2: 20, 3: 24, 4: 32][Int(description.mFormatFlags)]
        default:
            bits = nil
        }
        return SourceFormat(
            container: url.pathExtension.isEmpty ? "?" : url.pathExtension.uppercased(),
            codec: codec,
            sampleRate: file.fileFormat.sampleRate,
            channels: Int(file.fileFormat.channelCount),
            bitDepth: bits,
            isFloat: description.mFormatID == kAudioFormatLinearPCM && description.mFormatFlags & kAudioFormatFlagIsFloat != 0,
            isLossy: !lossless.contains(description.mFormatID),
            frames: Int(file.length)
        )
    }

    /// Writes `audio` to `url` in `format`, replacing nothing unless `replacing`.
    ///
    /// The sample rate is the audio's own. 16-bit output is TPDF-dithered
    /// with a fixed seed, so the same input writes the same file.
    public static func write(_ audio: PCMAudio, to url: URL, as format: AudioFileFormat, replacing: Bool = false) throws {
        if let refusal = format.refusal { throw AudioMasteringError.badSetting(refusal) }
        guard audio.frameCount > 0 else {
            throw AudioMasteringError.cannotWrite(url.lastPathComponent, reason: "no samples")
        }
        let manager = FileManager.default
        if manager.fileExists(atPath: url.path), !replacing {
            throw AudioMasteringError.cannotWrite(url.lastPathComponent, reason: "a file is already there")
        }
        // The extension decides AVAudioFile's file type, so the temporary keeps it.
        let partial = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.deletingPathExtension().lastPathComponent).partial-\(UUID().uuidString.prefix(8))")
            .appendingPathExtension(url.pathExtension)
        defer { try? manager.removeItem(at: partial) }

        let samples = format.encoding == .int16 ? Dither.tpdf(audio.channels, bits: 16) : audio.channels
        do {
            try writePCM(samples, sampleRate: audio.sampleRate, to: partial, format: format)
            if replacing, manager.fileExists(atPath: url.path) {
                _ = try manager.replaceItemAt(url, withItemAt: partial)
            } else {
                try manager.moveItem(at: partial, to: url)
            }
        } catch let error as AudioMasteringError {
            throw error
        } catch {
            throw AudioMasteringError.cannotWrite(url.lastPathComponent, reason: error.localizedDescription)
        }
    }

    /// The AVAudioFile settings for a format.
    static func settings(for format: AudioFileFormat, sampleRate: Double, channels: Int) -> [String: Any] {
        var settings: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
        switch format.container {
        case .wav, .aiff, .caf:
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = format.encoding.bits
            settings[AVLinearPCMIsFloatKey] = format.encoding.isFloat
            settings[AVLinearPCMIsBigEndianKey] = format.container == .aiff
            settings[AVLinearPCMIsNonInterleaved] = false
        case .m4a:
            settings[AVFormatIDKey] = kAudioFormatAppleLossless
            // ALAC obeys the hint (measured); AVLinearPCMBitDepthKey writes 32-bit.
            settings[AVEncoderBitDepthHintKey] = format.encoding.bits
        case .flac:
            settings[AVFormatIDKey] = kAudioFormatFLAC
            settings[AVEncoderBitDepthHintKey] = 24
        }
        return settings
    }

    private static func writePCM(_ channels: [[Float]], sampleRate: Double, to url: URL, format: AudioFileFormat) throws {
        let frames = channels.first?.count ?? 0
        guard let processing = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                             channels: AVAudioChannelCount(channels.count), interleaved: false) else {
            throw AudioMasteringError.cannotWrite(url.lastPathComponent, reason: "\(sampleRate) Hz × \(channels.count) channels is not a format AVFoundation accepts")
        }
        // In its own scope: the writer must be gone before anything reads the file.
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings(for: format, sampleRate: sampleRate, channels: channels.count),
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunk = 1 << 16
            guard let buffer = AVAudioPCMBuffer(pcmFormat: processing, frameCapacity: AVAudioFrameCount(chunk)) else {
                throw AudioMasteringError.cannotWrite(url.lastPathComponent, reason: "could not allocate a buffer")
            }
            var start = 0
            while start < frames {
                let count = min(chunk, frames - start)
                buffer.frameLength = AVAudioFrameCount(count)
                for (index, channel) in channels.enumerated() {
                    channel.withUnsafeBufferPointer { source in
                        buffer.floatChannelData![index].update(from: source.baseAddress! + start, count: count)
                    }
                }
                try file.write(from: buffer)
                start += count
            }
        }
        // Read back rather than trusted: a file whose length is wrong would
        // be measured, reported and shipped.
        let written = try AVAudioFile(forReading: url)
        guard written.length == AVAudioFramePosition(frames) else {
            throw AudioMasteringError.cannotWrite(url.lastPathComponent, reason: "wrote \(frames) frames, the file reports \(written.length)")
        }
    }

    static func codecName(_ id: AudioFormatID) -> String {
        let known: [AudioFormatID: String] = [
            kAudioFormatLinearPCM: "PCM", kAudioFormatMPEG4AAC: "AAC", kAudioFormatMPEG4AAC_HE: "AAC",
            kAudioFormatMPEG4AAC_HE_V2: "AAC", kAudioFormatMPEG4AAC_LD: "AAC", kAudioFormatMPEG4AAC_ELD: "AAC",
            kAudioFormatMPEGLayer3: "MP3", kAudioFormatMPEGLayer2: "MP2", kAudioFormatAppleLossless: "ALAC",
            kAudioFormatFLAC: "FLAC", kAudioFormatOpus: "Opus", kAudioFormatAC3: "AC-3", kAudioFormatEnhancedAC3: "E-AC-3",
            kAudioFormatULaw: "µ-law", kAudioFormatALaw: "A-law", kAudioFormatAppleIMA4: "IMA4",
        ]
        if let name = known[id] { return name }
        // Anything else by its four-character code.
        let bytes = withUnsafeBytes(of: id.bigEndian) { Array($0) }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
}
