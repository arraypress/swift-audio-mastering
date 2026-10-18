//
//  AudioCheck.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  Everything a finishing pass should know about a file, measured once:
//  loudness (BS.1770-4), peaks sampled and true, full-scale runs, DC,
//  silence at either end, stereo correlation and what a mono fold-down
//  loses, crest factor and the format. Each figure gets a verdict from
//  `Thresholds`, where every line drawn is written down with its source.
//
//  The correlation and the peak/RMS figures are AudioTimbre's
//  (swift-media-kit, the library muse measures with), not second copies.
//

import Accelerate
import AudioTimbre
import Foundation

/// Measuring a file for `check`.
public enum AudioCheck {

    /// Reads and measures a file.
    ///
    /// - Parameters:
    ///   - target: judges the loudness against it; without one it is
    ///     described against the −14 LUFS streaming services play at.
    ///   - ceiling: the true-peak line, dBTP: this, else the target's, else −1.
    public static func inspect(_ url: URL, target: LoudnessTarget? = nil, ceiling: Double? = nil) throws -> CheckReport {
        let (audio, format) = try AudioFile.read(url)
        guard audio.frameCount > 0 else {
            throw AudioMasteringError.unreadable(url.lastPathComponent, reason: "it holds no samples")
        }
        return inspect(audio, format: format, target: target, ceiling: ceiling)
    }

    /// Measures audio already in memory.
    public static func inspect(_ audio: PCMAudio, format: SourceFormat, target: LoudnessTarget? = nil, ceiling: Double? = nil) -> CheckReport {
        let loudness = LoudnessMeter.measure(audio)
        let rate = audio.sampleRate

        // Peak and RMS per channel from AudioTimbre, combined as power.
        let levels = audio.channels.map { Loudness.measure($0) }
        let samplePeak = levels.map(\.peak).max() ?? -120
        let meanSquare = levels.map { pow(10, $0.rms / 10) }.reduce(0, +) / Double(max(1, levels.count))
        let rms = 10 * log10(max(meanSquare, 1e-24))
        let truePeak = max(TruePeak.dBTP(of: audio.channels), samplePeak)

        let clipping = SampleScan.clipping(audio.channels, sampleRate: rate)
        let dc = SampleScan.dcOffset(audio.channels)
        let silence = SampleScan.silence(audio.channels, sampleRate: rate)
        let leading = Double(silence.leading) / rate, trailing = Double(silence.trailing) / rate

        var correlation: Double?
        var monoLoss: Double?
        if audio.channelCount == 2 {
            correlation = StereoAnalysis.measure(left: audio.channels[0], right: audio.channels[1])?.correlation
            monoLoss = Self.monoLoss(audio, stereoLoudness: loudness.integrated)
        }
        let plr = loudness.integrated.map { truePeak - $0 }

        var verdicts = [
            Thresholds.format(format),
            Thresholds.loudness(loudness.integrated, target: target),
            Thresholds.truePeak(truePeak, ceiling: ceiling ?? target?.truePeak ?? Thresholds.truePeakCeiling),
            Thresholds.samplePeak(samplePeak, overs: clipping.overs),
            Thresholds.clipping(clipping),
            Thresholds.dcOffset(dc),
        ]
        verdicts += Thresholds.silence(leading: leading, trailing: trailing, duration: audio.duration)
        verdicts += Thresholds.stereo(correlation: correlation, monoLoss: monoLoss)
        verdicts.append(Thresholds.dynamics(crest: samplePeak - rms, plr: plr, range: loudness.range))

        return CheckReport(
            format: format, duration: audio.duration, loudness: loudness,
            samplePeak: samplePeak, truePeak: truePeak, clipping: clipping, dcOffset: dc,
            leadingSilence: leading, trailingSilence: trailing,
            correlation: correlation, monoLoss: monoLoss,
            crestFactor: samplePeak - rms, peakToLoudness: plr, verdicts: verdicts)
    }

    /// The loudness of the (L+R)/2 fold-down, played on both speakers, less
    /// the stereo loudness. K-weighted like the loudness itself, so a bass
    /// line that cancels counts for what a listener loses.
    static func monoLoss(_ audio: PCMAudio, stereoLoudness: Double?) -> Double? {
        guard audio.channelCount == 2, let stereoLoudness else { return nil }
        let mono = vDSP.multiply(0.5, vDSP.add(audio.channels[0], audio.channels[1]))
        let folded = LoudnessMeter.integrated(PCMAudio(channels: [mono, mono], sampleRate: audio.sampleRate))
        // A fold-down that cancels completely has no loudness at all.
        return (folded ?? LoudnessMeter.absoluteGate) - stereoLoudness
    }
}
