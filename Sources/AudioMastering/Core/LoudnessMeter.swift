//
//  LoudnessMeter.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  ITU-R BS.1770-4 loudness, as EBU R128 and Tech 3341/3342 use it:
//  momentary (400 ms), short-term (3 s), integrated (gated) and the
//  loudness range.
//
//  MOVED, NOT REWRITTEN. The structure is swift-video-forge's streaming
//  meter (Support/Loudness.swift: the K-weighting from the standard's
//  analogue values, energy summed in 100 ms steps, 400 ms blocks built
//  from four steps, the two gates). Here it is public and grows what a
//  mastering tool needs — short-term loudness, the maxima, Tech 3342's
//  range, the surround channel weights — and its biquads run on
//  Accelerate's vDSP.Biquad in Double. Measured: Float biquads are
//  0.003 dB off at 25 Hz; Double agrees with a scalar Double reference to
//  1e-11 dB.
//
//  · K-weighting: the shelf (+4 dB above ~1.7 kHz) and the RLB high-pass
//    (~38 Hz) designed at the stream's own rate, so 44.1 kHz is not
//    measured with 48 kHz coefficients.
//  · Every 400 ms block every 100 ms (75 % overlap), gated at −70 LUFS and
//    then 10 LU under the mean of what passed.
//  · Channel weights: 1.0 for left, right and centre; 1.41 for the
//    surrounds; the LFE is left out (BS.1770-4 Table 3).
//

import Accelerate
import Foundation

/// A BS.1770-4 loudness meter, fed in chunks.
///
/// Not `Sendable`: it carries filter state, and two threads feeding one
/// meter would interleave their samples.
public struct LoudnessMeter {

    /// The absolute gate, LUFS (BS.1770-4 §2.4).
    public static let absoluteGate = -70.0
    /// The relative gate for integrated loudness, LU under the ungated mean.
    public static let relativeGate = -10.0
    /// The relative gate for the loudness range, LU (EBU Tech 3342).
    public static let rangeRelativeGate = -20.0

    public let sampleRate: Double
    public let channelCount: Int

    /// Each channel's weight in the sum.
    public let weights: [Double]

    /// Frames in one 100 ms step.
    public let stepLength: Int

    /// The K-weighted, channel-weighted energy of each finished 100 ms step.
    public private(set) var steps: [Double] = []

    private var filters: [vDSP.Biquad<Double>]
    private var running = 0.0
    private var count = 0

    /// - Parameters:
    ///   - sampleRate: the stream's rate; the filters are designed at it.
    ///   - channels: how many channels each chunk carries.
    public init(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        channelCount = max(1, channels)
        weights = Self.weights(channels: max(1, channels))
        stepLength = max(1, Int((sampleRate / 10).rounded()))
        let coefficients = Self.kWeighting(sampleRate: sampleRate)
        filters = (0..<max(1, channels)).map { _ in
            vDSP.Biquad(coefficients: coefficients, channelCount: 1, sectionCount: 2, ofType: Double.self)!
        }
    }

    // MARK: Feeding

    /// Feeds deinterleaved frames: one array per channel, all the same length.
    public mutating func add(_ channels: [[Float]]) {
        guard let frames = channels.first?.count, frames > 0 else { return }
        var energy = [Double](repeating: 0, count: frames)
        for channel in 0..<min(channelCount, channels.count) where weights[channel] > 0 {
            let input = vDSP.floatToDouble(channels[channel])
            let filtered = filters[channel].apply(input: input)
            // energy += weight × filtered²
            vDSP.add(multiplication: (vDSP.square(filtered), weights[channel]), energy, result: &energy)
        }
        accumulate(energy)
    }

    /// Feeds interleaved frames, as a decoder or an export pipeline delivers them.
    public mutating func add(interleaved: [Float]) {
        let frames = interleaved.count / channelCount
        guard frames > 0 else { return }
        let split = (0..<channelCount).map { channel in
            (0..<frames).map { interleaved[$0 * channelCount + channel] }
        }
        add(split)
    }

    /// Sums per-frame energy into 100 ms steps, carrying a partial step over.
    private mutating func accumulate(_ energy: [Double]) {
        var index = 0
        energy.withUnsafeBufferPointer { buffer in
            while index < buffer.count {
                let take = min(stepLength - count, buffer.count - index)
                running += vDSP.sum(UnsafeBufferPointer(rebasing: buffer[index..<(index + take)]))
                count += take
                index += take
                if count == stepLength {
                    steps.append(running)
                    (running, count) = (0, 0)
                }
            }
        }
    }

    // MARK: Reading

    /// Mean-square power of every window of `stepsPerWindow` steps, one per step.
    public func windowPowers(steps stepsPerWindow: Int) -> [Double] {
        guard steps.count >= stepsPerWindow else { return [] }
        let length = Double(stepsPerWindow * stepLength)
        // Summed afresh for every window, not slid: a running sum over a long
        // file drifts, and the gates compare the result against −70 LUFS.
        return (0...(steps.count - stepsPerWindow)).map { start in
            steps[start..<(start + stepsPerWindow)].reduce(0, +) / length
        }
    }

    /// Momentary loudness (400 ms) every 100 ms, LUFS.
    public var momentary: [Double] { windowPowers(steps: 4).map(Self.lufs) }

    /// Short-term loudness (3 s) every 100 ms, LUFS.
    public var shortTerm: [Double] { windowPowers(steps: 30).map(Self.lufs) }

    /// Integrated loudness in LUFS, or nil when no block passes the absolute gate.
    public var integrated: Double? { Self.gated(windowPowers(steps: 4)) }

    /// Loudness range in LU (EBU Tech 3342), or nil under 3 s or for silence.
    public var loudnessRange: Double? { Self.range(shortTermPowers: windowPowers(steps: 30)) }

    /// Everything at once.
    public func summary(includingSeries: Bool = false) -> LoudnessSummary {
        let blocks = windowPowers(steps: 4)
        let short = windowPowers(steps: 30)
        let audible = { (power: Double) in Self.lufs(power) > Self.absoluteGate }
        return LoudnessSummary(
            integrated: Self.gated(blocks),
            momentaryMax: blocks.filter(audible).max().map(Self.lufs),
            shortTermMax: short.filter(audible).max().map(Self.lufs),
            range: Self.range(shortTermPowers: short),
            shortTerm: includingSeries ? short.map(Self.lufs) : nil
        )
    }

    // MARK: The standard's arithmetic

    /// The loudness of a mean-square power, LUFS (BS.1770-4 eq. 2).
    public static func lufs(_ power: Double) -> Double { -0.691 + 10 * log10(max(power, 1e-20)) }

    /// BS.1770-4's two gates over a set of 400 ms block powers.
    public static func gated(_ powers: [Double]) -> Double? {
        let loud = powers.filter { lufs($0) > absoluteGate }
        guard !loud.isEmpty else { return nil }
        let threshold = lufs(loud.reduce(0, +) / Double(loud.count)) + relativeGate
        let kept = loud.filter { lufs($0) > threshold }
        guard !kept.isEmpty else { return nil }
        return lufs(kept.reduce(0, +) / Double(kept.count))
    }

    /// EBU Tech 3342: short-term values gated at −70 LUFS and then 20 LU
    /// under their power mean; the range is the 95th percentile minus the 10th.
    public static func range(shortTermPowers powers: [Double]) -> Double? {
        let loud = powers.filter { lufs($0) > absoluteGate }
        guard !loud.isEmpty else { return nil }
        let threshold = lufs(loud.reduce(0, +) / Double(loud.count)) + rangeRelativeGate
        let kept = loud.map(lufs).filter { $0 > threshold }.sorted()
        guard !kept.isEmpty else { return nil }
        return Statistics.percentile(kept, 0.95) - Statistics.percentile(kept, 0.10)
    }

    /// BS.1770-4 Table 3, for the channel orders AVFoundation hands over:
    /// mono, stereo, 5.0 (L R C Ls Rs) and 5.1 (L R C LFE Ls Rs). Any other
    /// count weighs every channel 1.0.
    public static func weights(channels: Int) -> [Double] {
        switch channels {
        case 5: return [1, 1, 1, 1.41, 1.41]
        case 6: return [1, 1, 1, 0, 1.41, 1.41]
        default: return Array(repeating: 1, count: channels)
        }
    }

    /// The two K-weighting biquads at a sample rate, from the standard's
    /// analogue values, in vDSP's order: b0 b1 b2 a1 a2 per section.
    public static func kWeighting(sampleRate rate: Double) -> [Double] {
        // Stage 1: the high shelf, +4 dB above about 1.7 kHz.
        let f0 = 1681.974450955533, gain = 3.999843853973347, q = 0.7071752369554196
        let k = tan(Double.pi * f0 / rate)
        let vh = pow(10, gain / 20), vb = pow(vh, 0.4996667741545416)
        let a0 = 1 + k / q + k * k
        let shelf = [(vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0,
                     (vh - vb * k / q + k * k) / a0, 2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0]
        // Stage 2: the RLB high-pass at about 38 Hz.
        let f1 = 38.13547087602444, q1 = 0.5003270373238773
        let k1 = tan(Double.pi * f1 / rate)
        let d0 = 1 + k1 / q1 + k1 * k1
        let pass = [1 / d0, -2 / d0, 1 / d0, 2 * (k1 * k1 - 1) / d0, (1 - k1 / q1 + k1 * k1) / d0]
        return shelf + pass
    }
}

public extension LoudnessMeter {

    /// The loudness figures of a whole programme.
    static func measure(_ audio: PCMAudio, includingSeries: Bool = false) -> LoudnessSummary {
        var meter = LoudnessMeter(sampleRate: audio.sampleRate, channels: audio.channelCount)
        let chunk = 1 << 16
        var start = 0
        while start < audio.frameCount {
            let end = min(start + chunk, audio.frameCount)
            meter.add(audio.channels.map { Array($0[start..<end]) })
            start = end
        }
        return meter.summary(includingSeries: includingSeries)
    }

    /// Integrated loudness alone, LUFS.
    static func integrated(_ audio: PCMAudio) -> Double? { measure(audio).integrated }
}
