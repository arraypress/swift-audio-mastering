//
//  Signals.swift
//  AudioMasteringTests
//
//  Created by David Sherlock on 2026.
//
//  Test signals whose loudness and peaks are known by construction: sines
//  at a stated level (EBU Tech 3341/3342 state levels as the sine's peak in
//  dBFS), sequences of them, seeded noise, pink noise, and a drum loop.
//

import AudioMastering
import Foundation

enum Signals {

    /// A sine of peak `dBFS` (amplitude 10^(dBFS/20)), phase in degrees.
    static func sine(_ frequency: Double, dBFS: Double, seconds: Double, rate: Double = 48_000, phase: Double = 0) -> [Float] {
        let amplitude = pow(10, dBFS / 20)
        let count = Int((seconds * rate).rounded())
        let step = 2 * Double.pi * frequency / rate, start = phase * .pi / 180
        return (0..<count).map { Float(amplitude * sin(step * Double($0) + start)) }
    }

    /// A sine of a given linear amplitude.
    static func sine(_ frequency: Double, amplitude: Double, seconds: Double, rate: Double = 48_000, phase: Double = 0) -> [Float] {
        sine(frequency, dBFS: 20 * log10(amplitude), seconds: seconds, rate: rate, phase: phase)
    }

    /// 1 kHz segments one after another: (seconds, dBFS). Each segment starts
    /// at phase 0 — the Tech 3341 files are cut the same way.
    static func sequence(_ segments: [(Double, Double)], frequency: Double = 1000, rate: Double = 48_000) -> [Float] {
        segments.flatMap { sine(frequency, dBFS: $0.1, seconds: $0.0, rate: rate) }
    }

    /// `x` with 5 ms raised-cosine fades at both ends, so a steady tone's true
    /// peak is measured rather than the ringing of an abrupt start.
    static func faded(_ x: [Float], rate: Double = 48_000) -> [Float] {
        var y = x
        let n = min(Int(0.005 * rate), y.count / 2)
        for i in 0..<n {
            let g = Float(0.5 - 0.5 * cos(Double.pi * Double(i) / Double(n)))
            y[i] *= g
            y[y.count - 1 - i] *= g
        }
        return y
    }

    static func stereo(_ x: [Float], rate: Double = 48_000) -> PCMAudio { PCMAudio(channels: [x, x], sampleRate: rate) }

    static func mono(_ x: [Float], rate: Double = 48_000) -> PCMAudio { PCMAudio(channels: [x], sampleRate: rate) }

    /// Uniform white noise, seeded, peak ±amplitude.
    static func white(seconds: Double, amplitude: Double = 0.5, rate: Double = 48_000, seed: UInt64 = 7) -> [Float] {
        var generator = Generator(seed: seed)
        return (0..<Int(seconds * rate)).map { _ in Float((generator.unit() * 2 - 1) * amplitude) }
    }

    /// Pink noise (−3 dB/octave), Paul Kellett's filter over seeded white noise,
    /// scaled so its RMS is `rmsDBFS`.
    static func pink(seconds: Double, rmsDBFS: Double = -20, rate: Double = 48_000, seed: UInt64 = 11) -> [Float] {
        var generator = Generator(seed: seed)
        var (b0, b1, b2, b3, b4, b5, b6) = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        var out = [Float](repeating: 0, count: Int(seconds * rate))
        for i in out.indices {
            let white = generator.unit() * 2 - 1
            b0 = 0.99886 * b0 + white * 0.0555179
            b1 = 0.99332 * b1 + white * 0.0750759
            b2 = 0.96900 * b2 + white * 0.1538520
            b3 = 0.86650 * b3 + white * 0.3104856
            b4 = 0.55000 * b4 + white * 0.5329522
            b5 = -0.7616 * b5 - white * 0.0168980
            out[i] = Float(b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362)
            b6 = white * 0.115926
        }
        // DC-free: the filter's slowest pole leaves a mean that `check` would
        // rightly report (−44 dBFS over 10 s, measured).
        let mean = Float(out.reduce(0.0) { $0 + Double($1) } / Double(out.count))
        out = out.map { $0 - mean }
        let rms = (out.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(out.count)).squareRoot()
        let scale = Float(pow(10, rmsDBFS / 20) / rms)
        return out.map { $0 * scale }
    }

    /// A drum loop at `bpm`: a kick (pitch-swept sine) on every beat, a snare
    /// (noise burst + 190 Hz body) on 2 and 4, closed hats (high-passed noise)
    /// on every eighth. Transient-heavy, crest factor well over 12 dB.
    static func drums(seconds: Double, bpm: Double = 124, rate: Double = 48_000, seed: UInt64 = 3) -> [Float] {
        var generator = Generator(seed: seed)
        var out = [Float](repeating: 0, count: Int(seconds * rate))
        let beat = 60 / bpm
        func add(at time: Double, length: Double, _ voice: (Double) -> Double) {
            let start = Int(time * rate)
            for i in 0..<Int(length * rate) where start + i < out.count {
                out[start + i] += Float(voice(Double(i) / rate))
            }
        }
        var t = 0.0, index = 0
        while t < seconds {
            var phase = 0.0
            add(at: t, length: 0.35) { s in
                phase += 2 * .pi * (45 + 120 * exp(-s * 30)) / rate
                return 0.9 * sin(phase) * exp(-s * 9)
            }
            if index % 2 == 1 {
                add(at: t, length: 0.2) { s in (0.5 * (generator.unit() * 2 - 1) + 0.4 * sin(2 * .pi * 190 * s)) * exp(-s * 22) }
            }
            for half in 0..<2 {
                var last = 0.0
                add(at: t + Double(half) * beat / 2, length: 0.05) { s in
                    let white = generator.unit() * 2 - 1
                    defer { last = white }
                    return 0.25 * (white - last) * exp(-s * 80)
                }
            }
            t += beat
            index += 1
        }
        return out
    }
}

/// SplitMix64, seeded.
struct Generator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func unit() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(UInt64(1) << 53)
    }
}

/// A scratch folder per test, removed afterwards.
final class Scratch {
    let url: URL
    init(_ name: String = "master") throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String) -> URL { url.appendingPathComponent(name) }
}
