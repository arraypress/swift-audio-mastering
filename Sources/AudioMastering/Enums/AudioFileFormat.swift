//
//  AudioFileFormat.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  What this library writes, all through AVAudioFile — Apple's encoders
//  only. MEASURED on macOS 27.0.1: AVAudioFile writes WAV, AIFF and CAF
//  PCM at 16, 24 and 32-bit float, ALAC in M4A at 16 or 24 bits (it obeys
//  AVEncoderBitDepthHintKey), and FLAC — but FLAC always at 24 bits: the
//  bit-depth keys are ignored, so 16-bit FLAC is refused rather than
//  silently written as 24. Lossy outputs (AAC, MP3) are left out on
//  purpose: an encoder moves the true peak after it has been measured.
//

import Foundation

/// A container this library writes.
public enum Container: String, CaseIterable, Codable, Sendable {
    case wav, aiff, caf
    /// Apple Lossless in an MPEG-4 container.
    case m4a
    case flac

    /// The container for a file name's extension, if it is one this writes.
    public static func of(_ url: URL) -> Container? {
        switch url.pathExtension.lowercased() {
        case "wav", "wave": .wav
        case "aif", "aiff": .aiff
        case "caf": .caf
        case "m4a": .m4a
        case "flac": .flac
        default: nil
        }
    }

    public var fileExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .wav: "WAV"
        case .aiff: "AIFF"
        case .caf: "CAF"
        case .m4a: "ALAC (M4A)"
        case .flac: "FLAC"
        }
    }
}

/// How samples are stored.
public enum SampleEncoding: String, CaseIterable, Codable, Sendable {
    /// 16-bit integer, TPDF-dithered from float.
    case int16
    /// 24-bit integer. Rounding error sits 144 dB down; no dither is applied.
    case int24
    /// 32-bit float: no rounding, and peaks over 0 dBFS survive.
    case float32

    public var bits: Int {
        switch self {
        case .int16: 16
        case .int24: 24
        case .float32: 32
        }
    }

    public var isFloat: Bool { self == .float32 }
}

/// A container and an encoding.
public struct AudioFileFormat: Codable, Sendable, Equatable {
    public var container: Container
    public var encoding: SampleEncoding

    public init(container: Container, encoding: SampleEncoding = .int24) {
        self.container = container
        self.encoding = encoding
    }

    /// Why this pairing cannot be written, or nil when it can.
    public var refusal: String? {
        switch (container, encoding) {
        case (.flac, .int16): "Apple's FLAC encoder writes 24-bit only; use --bit-depth 24 or another container"
        case (.flac, .float32), (.m4a, .float32): "\(container.displayName) holds integer samples only; use --bit-depth 16 or 24"
        default: nil
        }
    }
}
