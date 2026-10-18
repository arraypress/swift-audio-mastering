//
//  FinishReport.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// How to finish one preview.
public struct FinishSettings: Codable, Sendable, Equatable {
    public var target: LoudnessTarget
    /// Cut silence (at or under `silenceDBFS`) from both ends.
    public var trimSilence: Bool
    public var silenceDBFS: Double
    /// Raised-cosine fades, ms; 0 for none.
    public var fadeInMs: Double
    public var fadeOutMs: Double

    public init(target: LoudnessTarget, trimSilence: Bool = false, silenceDBFS: Double = Thresholds.silenceDBFS,
                fadeInMs: Double = 0, fadeOutMs: Double = 0) {
        self.target = target
        self.trimSilence = trimSilence
        self.silenceDBFS = silenceDBFS
        self.fadeInMs = fadeInMs
        self.fadeOutMs = fadeOutMs
    }
}

/// What finishing did to one preview.
public struct FinishReport: Codable, Sendable, Equatable {
    /// Seconds cut from the start and from the end.
    public let trimmedStart: Double
    public let trimmedEnd: Double
    /// Seconds before and after.
    public let durationBefore: Double
    public let durationAfter: Double
    /// The fades applied, ms (shortened to half the file when it is shorter).
    public let fadeInMs: Double
    public let fadeOutMs: Double
    public let loudness: NormalizeReport
}
