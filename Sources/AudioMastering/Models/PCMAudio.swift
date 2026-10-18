//
//  PCMAudio.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// Audio in memory: one array of samples per channel, all the same length,
/// at the file's own sample rate. Nothing in this library resamples.
public struct PCMAudio: Sendable, Equatable {

    /// Deinterleaved samples, one array per channel, full scale at ±1.
    public var channels: [[Float]]

    /// Samples per second.
    public var sampleRate: Double

    public init(channels: [[Float]], sampleRate: Double) {
        self.channels = channels
        self.sampleRate = sampleRate
    }

    /// Frames (samples per channel).
    public var frameCount: Int { channels.first?.count ?? 0 }

    public var channelCount: Int { channels.count }

    /// Length in seconds.
    public var duration: Double { sampleRate > 0 ? Double(frameCount) / sampleRate : 0 }
}
