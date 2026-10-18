//
//  AudioMasteringError.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// Why something in this library refused or failed, in words a caller can
/// print unchanged.
public enum AudioMasteringError: Error, LocalizedError, Equatable, Sendable {

    /// No file at that path.
    case fileNotFound(String)

    /// The file exists but no decoder would read it, or it holds no audio.
    case unreadable(String, reason: String)

    /// The audio has no loudness to work from: silent, or under 0.4 s, the
    /// shortest stretch BS.1770 defines a loudness for.
    case noLoudness(String)

    /// The output could not be written.
    case cannotWrite(String, reason: String)

    /// A setting outside what the operation accepts.
    case badSetting(String)

    /// Two files that must share a shape do not (channel counts).
    case mismatched(String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let path):
            return "no file at \(path)"
        case .unreadable(let name, let reason):
            return "\(name) could not be read as audio: \(reason)"
        case .noLoudness(let name):
            return "\(name) has no measurable loudness: it is silent, or shorter than the 0.4 s BS.1770 needs"
        case .cannotWrite(let name, let reason):
            return "could not write \(name): \(reason)"
        case .badSetting(let detail):
            return detail
        case .mismatched(let detail):
            return detail
        }
    }
}
