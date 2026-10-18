//
//  SourceFormat.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// What a file holds on disk, before it is decoded to float.
public struct SourceFormat: Codable, Sendable, Equatable {

    /// The container, from the extension: `WAV`, `AIFF`, `MP3`, `M4A`…
    public let container: String

    /// The encoding: `PCM`, `AAC`, `MP3`, `ALAC`, `FLAC`, `Opus`…
    public let codec: String

    public let sampleRate: Double
    public let channels: Int

    /// Bits per sample for PCM and lossless codecs; nil for a lossy codec,
    /// which has no bit depth of its own.
    public let bitDepth: Int?

    /// True for floating-point PCM.
    public let isFloat: Bool

    /// True for a perceptual codec (MP3, AAC, Opus…).
    public let isLossy: Bool

    /// Frames, as the file reports them.
    public let frames: Int

    public init(container: String, codec: String, sampleRate: Double, channels: Int,
                bitDepth: Int?, isFloat: Bool, isLossy: Bool, frames: Int) {
        self.container = container
        self.codec = codec
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitDepth = bitDepth
        self.isFloat = isFloat
        self.isLossy = isLossy
        self.frames = frames
    }
}
