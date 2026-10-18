//
//  LoudnessTarget.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// Where a file should land: integrated loudness and a true-peak ceiling.
public struct LoudnessTarget: Codable, Sendable, Equatable {

    /// Integrated loudness, LUFS.
    public var integrated: Double

    /// The highest true peak allowed, dBTP.
    public var truePeak: Double

    public init(integrated: Double, truePeak: Double = -1) {
        self.integrated = integrated
        self.truePeak = truePeak
    }
}
