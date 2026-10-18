//
//  LoudnessPreset.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  Named targets, each with where its numbers come from. A platform that
//  does not publish its figure says so here rather than being quoted as if
//  it did.
//

import Foundation

/// A named loudness target.
public enum LoudnessPreset: String, CaseIterable, Codable, Sendable {
    case streaming
    case apple
    case club
    case broadcast

    public var target: LoudnessTarget {
        switch self {
        case .streaming: LoudnessTarget(integrated: -14, truePeak: -1)
        case .apple: LoudnessTarget(integrated: -16, truePeak: -1)
        case .club: LoudnessTarget(integrated: -9, truePeak: -1)
        case .broadcast: LoudnessTarget(integrated: -23, truePeak: -1)
        }
    }

    /// One line on what it is for.
    public var summary: String {
        switch self {
        case .streaming: "Spotify, YouTube, Tidal, Amazon: what they normalise playback to"
        case .apple: "Apple Music (Sound Check) and Apple Podcasts"
        case .club: "DJ and club masters, played without normalisation"
        case .broadcast: "TV and radio in Europe (EBU R128)"
        }
    }

    /// Where the numbers come from.
    public var source: String {
        switch self {
        case .streaming:
            "Spotify for Artists, \"Loudness normalization\": playback normalised to −14 LUFS integrated; masters should stay under −1 dBTP (−2 dBTP when louder than −14 LUFS). YouTube, Tidal and Amazon also play back near −14 LUFS, by third-party measurement; they publish no figure."
        case .apple:
            "Apple Podcasts asks for −16 LUFS ±1 dB and a true peak no higher than −1 dBFS. Apple Music's Sound Check normalises to about −16 LUFS by third-party measurement; Apple publishes no figure for music."
        case .club:
            "No standard: club and DJ masters are commonly delivered at −9 to −6 LUFS. −9 is the quieter end, kept under −1 dBTP for safe playback through DJ software gain; pass --target -8 for louder."
        case .broadcast:
            "EBU R128 (2020): programme loudness −23.0 LUFS (±0.5 LU for file-based delivery), maximum true peak −1 dBTP."
        }
    }

    /// The preset for a name, case-insensitively.
    public static func named(_ name: String) -> LoudnessPreset? {
        LoudnessPreset(rawValue: name.lowercased())
    }
}
