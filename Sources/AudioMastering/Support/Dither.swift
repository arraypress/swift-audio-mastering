//
//  Dither.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  TPDF dither for a 16-bit file: the difference of two uniform values,
//  ±1 LSB, added before the converter rounds. It turns rounding error that
//  follows the signal (distortion on fades and reverb tails) into a steady
//  noise floor near −96 dBFS. 24-bit output needs none: its rounding error
//  sits 144 dB down.
//

import Foundation

enum Dither {

    /// The channels with TPDF dither for a `bits`-bit integer file.
    ///
    /// Seeded per call, so the same input writes the same file — a batch run
    /// twice must produce identical previews.
    static func tpdf(_ channels: [[Float]], bits: Int, seed: UInt64 = 0x6d61_7374_6572) -> [[Float]] {
        let lsb = Float(1.0 / Double(1 << (bits - 1)))
        var generator = SplitMix64(seed: seed)
        return channels.map { channel in
            channel.map { sample in
                let a = Float(generator.unit()), b = Float(generator.unit())
                return sample + (a - b) * lsb
            }
        }
    }
}

/// A small seeded generator (SplitMix64), the same on every machine.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    mutating func unit() -> Double { Double(next() >> 11) / Double(UInt64(1) << 53) }
}
