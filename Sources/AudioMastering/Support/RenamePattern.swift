//
//  RenamePattern.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  Output names for a batch, from a pattern:
//
//    {name}      the input's name, without its extension   "Bass 01 - Reese"
//    {slug}      the same, lower case, runs of anything but letters and
//                digits as one hyphen                       "bass-01-reese"
//    {index}     the file's position in the batch, from 1   "7"
//    {index:3}   zero-padded to 3 digits                    "007"
//    {parent}    the folder it is in                        "Basses"
//
//  The extension is added after, from the output format. `/` and `:` in a
//  result become `-`, so a name cannot climb out of the output folder.
//

import Foundation

/// A pattern of `{token}`s and literal text.
public struct RenamePattern: Sendable, Equatable {

    public let pattern: String

    public static let tokens = ["name", "slug", "index", "index:N", "parent"]

    /// - Throws: ``AudioMasteringError/badSetting(_:)`` for an unknown token,
    ///   an unclosed brace, or a pattern with no token at all (every file
    ///   would get the same name).
    public init(_ pattern: String) throws {
        self.pattern = pattern
        _ = try render(name: "x", index: 1, parent: "p")
        guard pattern.contains("{name}") || pattern.contains("{slug}") || pattern.contains("{index") else {
            throw AudioMasteringError.badSetting("the rename pattern \"\(pattern)\" names every file the same; include {name}, {slug} or {index}")
        }
    }

    /// The name for one file, without an extension.
    public func render(name: String, index: Int, parent: String) throws -> String {
        var output = ""
        var rest = Substring(pattern)
        while let open = rest.firstIndex(of: "{") {
            output += rest[..<open]
            guard let close = rest[open...].firstIndex(of: "}") else {
                throw AudioMasteringError.badSetting("the rename pattern \"\(pattern)\" has an unclosed {")
            }
            let token = String(rest[rest.index(after: open)..<close])
            output += try value(of: token, name: name, index: index, parent: parent)
            rest = rest[rest.index(after: close)...]
        }
        output += rest
        let safe = output.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        guard !safe.isEmpty, safe != ".", safe != ".." else {
            throw AudioMasteringError.badSetting("the rename pattern \"\(pattern)\" gives \(name) an empty name")
        }
        return safe
    }

    private func value(of token: String, name: String, index: Int, parent: String) throws -> String {
        switch token {
        case "name": return name
        case "slug": return Self.slug(name)
        case "index": return String(index)
        case "parent": return parent
        default:
            if token.hasPrefix("index:"), let width = Int(token.dropFirst(6)), (1...9).contains(width) {
                let digits = String(index)
                return String(repeating: "0", count: max(0, width - digits.count)) + digits
            }
            throw AudioMasteringError.badSetting("the rename pattern has an unknown token {\(token)}; known: \(Self.tokens.map { "{\($0)}" }.joined(separator: " "))")
        }
    }

    /// Lower case, runs of anything but letters and digits as one hyphen.
    public static func slug(_ text: String) -> String {
        var out = ""
        var pendingHyphen = false
        for character in text.lowercased() {
            if character.isLetter || character.isNumber {
                if pendingHyphen, !out.isEmpty { out += "-" }
                out.append(character)
                pendingHyphen = false
            } else {
                pendingHyphen = true
            }
        }
        return out
    }
}
