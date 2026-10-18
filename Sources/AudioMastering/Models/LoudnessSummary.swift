//
//  LoudnessSummary.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// The BS.1770-4 / EBU R128 figures for a programme.
///
/// A figure the signal is too short or too quiet to define is nil rather
/// than a number: integrated loudness needs one 400 ms block above the
/// −70 LUFS gate, short-term loudness and the range need 3 s.
public struct LoudnessSummary: Codable, Sendable, Equatable {

    /// Integrated (gated, whole-programme) loudness, LUFS.
    public let integrated: Double?

    /// The loudest 400 ms window, LUFS.
    public let momentaryMax: Double?

    /// The loudest 3 s window, LUFS.
    public let shortTermMax: Double?

    /// Loudness range per EBU Tech 3342, LU.
    public let range: Double?

    /// Short-term loudness every 100 ms, LUFS; nil when not asked for.
    public let shortTerm: [Double]?

    public init(integrated: Double?, momentaryMax: Double?, shortTermMax: Double?,
                range: Double?, shortTerm: [Double]? = nil) {
        self.integrated = integrated
        self.momentaryMax = momentaryMax
        self.shortTermMax = shortTermMax
        self.range = range
        self.shortTerm = shortTerm
    }
}
