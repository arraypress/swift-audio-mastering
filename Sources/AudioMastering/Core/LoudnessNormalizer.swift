//
//  LoudnessNormalizer.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  Gain to a target integrated loudness, under a true-peak ceiling.
//
//  Plain gain when it fits. When the gain would push the true peak over the
//  ceiling, the limiter takes the peaks — and that costs loudness, because
//  the energy it removes was part of the integrated figure. So the gain is
//  found, not computed: apply, limit, measure, correct, until the measured
//  loudness is within 0.01 LU of the target or the gain stops buying any.
//  The slope is 1 LU per dB without limiting (one correction lands it);
//  with limiting each dB buys less, and a secant step follows the curve.
//

import Accelerate
import Foundation

/// What normalising did, measured in memory.
public struct NormalizeReport: Codable, Sendable, Equatable {
    public let target: LoudnessTarget
    public let before: LoudnessSummary
    public let truePeakBefore: Double
    /// The static gain applied ahead of the limiter, dB.
    public let gainDB: Double
    /// Nil when the limiter was not needed.
    public let limiter: LimiterReport?
    public let after: LoudnessSummary
    public let truePeakAfter: Double
    /// Gain-limit-measure rounds taken.
    public let iterations: Int
}

/// Loudness normalisation with a true-peak ceiling.
public enum LoudnessNormalizer {

    /// How close the in-memory result must come before searching stops, LU.
    public static let convergence = 0.01

    /// The most gain this will add, dB. A file that needs more is either
    /// nearly silent or a mistake, and 30 dB of make-up gain on a noise floor
    /// is not a master.
    public static let maximumGainDB = 30.0

    /// Normalises `audio` to `target`.
    ///
    /// - Throws: ``AudioMasteringError/noLoudness(_:)`` when the audio has no
    ///   integrated loudness (silent, or under 0.4 s).
    public static func normalize(_ audio: PCMAudio, to target: LoudnessTarget,
                                 limiter settings: LimiterSettings = LimiterSettings(),
                                 name: String = "the audio") throws -> (audio: PCMAudio, report: NormalizeReport) {
        let before = LoudnessMeter.measure(audio)
        guard let start = before.integrated else { throw AudioMasteringError.noLoudness(name) }
        let peakBefore = TruePeak.dBTP(of: audio.channels)

        var gain = min(target.integrated - start, maximumGainDB)
        var best: (error: Double, audio: PCMAudio, gain: Double, limiter: LimiterReport?)?
        var history: [(gain: Double, loudness: Double)] = []
        var iterations = 0

        while iterations < 12 {
            iterations += 1
            let scaled = scaledAudio(audio, gainDB: gain)
            let limited = TruePeakLimiter.limit(scaled, ceilingDBTP: target.truePeak, settings: settings)
            guard let loudness = LoudnessMeter.integrated(limited.audio) else { break }
            let error = target.integrated - loudness
            if best == nil || abs(error) < abs(best!.error) {
                best = (error, limited.audio, gain, limited.report)
            }
            if abs(error) <= convergence { break }
            history.append((gain, loudness))

            // Secant over the last two rounds, else a slope of 1.
            var next = gain + error
            if history.count >= 2 {
                let (g0, l0) = history[history.count - 2], (g1, l1) = history[history.count - 1]
                let slope = (l1 - l0) / (g1 - g0)
                if slope.isFinite, slope > 0.01 { next = g1 + error / slope }
            }
            next = min(next, maximumGainDB)
            // No more to be had: the limiter is eating every extra dB.
            if abs(next - gain) < 1e-4 { break }
            gain = next
        }

        guard let chosen = best else { throw AudioMasteringError.noLoudness(name) }
        let after = LoudnessMeter.measure(chosen.audio)
        return (chosen.audio, NormalizeReport(
            target: target, before: before, truePeakBefore: peakBefore, gainDB: chosen.gain,
            limiter: chosen.limiter, after: after, truePeakAfter: TruePeak.dBTP(of: chosen.audio.channels),
            iterations: iterations))
    }

    /// `audio` with a fixed gain.
    public static func scaledAudio(_ audio: PCMAudio, gainDB: Double) -> PCMAudio {
        let factor = Float(Statistics.linear(gainDB))
        return PCMAudio(channels: audio.channels.map { vDSP.multiply(factor, $0) }, sampleRate: audio.sampleRate)
    }
}
