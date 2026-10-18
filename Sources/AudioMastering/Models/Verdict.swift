//
//  Verdict.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// How a check came out, in order of concern.
public enum VerdictLevel: String, Codable, Sendable, Comparable, CaseIterable {
    /// Within the stated threshold.
    case ok
    /// A measurement reported for what it is; nothing to pass or fail.
    case info
    /// Outside the threshold, but playable as it is.
    case warn
    /// A fault a listener or a platform will hit.
    case fail

    private var rank: Int { Self.allCases.firstIndex(of: self)! }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

/// One check's result in words.
public struct Verdict: Codable, Sendable, Equatable {
    /// Which check: `loudness`, `true-peak`, `clipping`…
    public let check: String
    public let level: VerdictLevel
    /// A plain sentence: what was measured and what it means.
    public let message: String

    public init(_ check: String, _ level: VerdictLevel, _ message: String) {
        self.check = check
        self.level = level
        self.message = message
    }
}
