//
//  CheckReport.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// Runs of samples at full scale.
public struct ClippingReport: Codable, Sendable, Equatable {
    /// Runs of at least ``Thresholds/clipRunLength`` consecutive samples at
    /// full scale, counted per channel.
    public let runs: Int
    /// Samples at or over full scale, in any run, every channel.
    public let fullScaleSamples: Int
    /// The longest run, samples.
    public let longestRun: Int
    /// When the first run starts, seconds; nil without one.
    public let firstRunAt: Double?
    /// Samples over full scale (only a float file can hold them).
    public let overs: Int
}

/// Everything `check` measures about one file, and what it makes of it.
public struct CheckReport: Codable, Sendable, Equatable {
    public let format: SourceFormat
    public let duration: Double
    public let loudness: LoudnessSummary
    /// dBFS.
    public let samplePeak: Double
    /// dBTP.
    public let truePeak: Double
    public let clipping: ClippingReport
    /// The largest channel mean, dBFS (−200 for none at all).
    public let dcOffset: Double
    /// Seconds before the first sample over the silence threshold.
    public let leadingSilence: Double
    /// Seconds after the last one.
    public let trailingSilence: Double
    /// Left–right correlation, −1…1; nil unless stereo.
    public let correlation: Double?
    /// The (L+R)/2 fold-down's loudness minus the stereo loudness, dB; nil
    /// unless stereo with a measurable loudness. 0 for identical channels,
    /// −3.01 for unrelated ones; lower means anti-phase content cancels.
    public let monoLoss: Double?
    /// Sample peak over RMS, dB.
    public let crestFactor: Double
    /// True peak over integrated loudness (PLR), dB.
    public let peakToLoudness: Double?
    public let verdicts: [Verdict]

    /// The worst verdict.
    public var worst: VerdictLevel { verdicts.map(\.level).max() ?? .ok }
}
