//
//  BandSpectrum.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// A long-term average spectrum smoothed into fractional-octave bands.
public struct BandSpectrum: Codable, Sendable, Equatable {
    /// Bands per octave: 3 or 6.
    public let bandsPerOctave: Int
    /// Band centres, Hz, on the base-2 grid through 1 kHz.
    public let frequencies: [Double]
    /// Power spectral density in each band, dB (relative: only the shape and
    /// the differences between two spectra mean anything).
    public let levels: [Double]
}

/// The equaliser `match` applies, band by band.
public struct EQCurve: Codable, Sendable, Equatable {
    public let frequencies: [Double]
    /// Gain at each band centre, dB, after amount and limits.
    public let gains: [Double]

    /// A curve through band centres (Hz, ascending), linear in log-frequency
    /// between them and flat beyond the ends when applied.
    public init(frequencies: [Double], gains: [Double]) {
        self.frequencies = frequencies
        self.gains = gains
    }
    /// The deepest cut and the largest boost, dB.
    public var maxCut: Double { -(gains.min() ?? 0) }
    public var maxBoost: Double { gains.max() ?? 0 }
}

/// How `match` works.
public struct MatchSettings: Codable, Sendable, Equatable {
    /// How much of the difference to apply, 0…1.
    public var amount: Double
    /// Smoothing: 3 (⅓ octave) or 6 (⅙ octave) bands per octave.
    public var bandsPerOctave: Int
    /// The most any band is raised, dB.
    public var maxBoostDB: Double
    /// The most any band is lowered, dB.
    public var maxCutDB: Double
    /// Match the reference's integrated loudness too, rather than keeping the input's.
    public var matchLoudness: Bool
    /// The true-peak ceiling the result keeps under, dBTP.
    public var truePeak: Double

    public init(amount: Double = 1, bandsPerOctave: Int = 6, maxBoostDB: Double = 6, maxCutDB: Double = 6,
                matchLoudness: Bool = false, truePeak: Double = -1) {
        self.amount = amount
        self.bandsPerOctave = bandsPerOctave
        self.maxBoostDB = maxBoostDB
        self.maxCutDB = maxCutDB
        self.matchLoudness = matchLoudness
        self.truePeak = truePeak
    }
}

/// What `match` did.
public struct MatchReport: Codable, Sendable, Equatable {
    public let settings: MatchSettings
    public let curve: EQCurve
    /// RMS difference in shape between the input and the reference, dB,
    /// over 50 Hz–12 kHz, level removed.
    public let distanceBefore: Double
    /// The same between the output and the reference.
    public let distanceAfter: Double
    /// The input's integrated loudness before anything was done, LUFS.
    public let inputLoudness: Double
    /// The reference's, LUFS.
    public let referenceLoudness: Double
    /// The loudness pass after the EQ (its `before` is the equalised signal's).
    public let loudness: NormalizeReport
}
