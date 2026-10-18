//
//  Statistics.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// The little arithmetic the measurements share.
enum Statistics {

    /// The value at fraction `p` of a sorted list, by nearest rank: the
    /// index rounded from `p × (n − 1)`. Tech 3342 names the percentiles but
    /// not the interpolation; at 10 values a second the choice moves a range
    /// by hundredths of an LU.
    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return .nan }
        let index = Int((Double(sorted.count - 1) * p).rounded())
        return sorted[min(max(index, 0), sorted.count - 1)]
    }

    /// A linear amplitude in dB, floored rather than allowed to reach −∞,
    /// which no JSON encoder accepts.
    static func decibels(_ amplitude: Double, floor: Double = -200) -> Double {
        amplitude > 0 ? max(20 * log10(amplitude), floor) : floor
    }

    /// A gain in dB as a linear factor.
    static func linear(_ decibels: Double) -> Double { pow(10, decibels / 20) }
}
