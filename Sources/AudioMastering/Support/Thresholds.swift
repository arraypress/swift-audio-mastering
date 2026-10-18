//
//  Thresholds.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  Every line `check` draws, with where it comes from. Three kinds:
//  a published standard (EBU R128, BS.1770, a platform's own spec), plain
//  arithmetic (what unrelated channels lose in a mono fold-down), and house
//  rules — said to be house rules, with the reason, because no standard
//  exists for "how much silence before a preview is too much".
//  The README's threshold table is this file.
//

import Foundation

/// The lines `check` draws.
public enum Thresholds {

    // MARK: Loudness

    /// The tolerance on a stated target, LU. EBU R128 (2020) §2: ±0.5 LU
    /// where exact normalisation is achievable (file-based delivery).
    public static let targetTolerance = 0.5
    /// The wider tolerance, LU. EBU R128 (2020) §2: ±1.0 LU for live programmes.
    public static let targetLiveTolerance = 1.0
    /// What streaming services play at, LUFS (Spotify for Artists,
    /// "Loudness normalization"), the reference when no target is given.
    public static let streamingReference = -14.0

    // MARK: Peaks

    /// The true-peak ceiling when no target names one, dBTP. EBU R128 (2020)
    /// and Spotify's mastering guidance: −1 dBTP.
    public static let truePeakCeiling = -1.0
    /// Over this, dBTP, a DAC or a lossy encoder clips (full scale).
    public static let truePeakFail = 0.0

    /// Full scale for clipping, linear: 32767/32768, the largest positive
    /// 16-bit value, so a 16-bit file at its rail counts.
    public static let fullScale = 32_767.0 / 32_768.0
    /// Consecutive full-scale samples that count as a clip. The digital-meter
    /// convention for an "over": one sample at full scale can be a legitimate
    /// peak, several in a row are a flattened waveform; three is the usual count.
    public static let clipRunLength = 3

    // MARK: DC, silence, stereo

    /// DC offset, dBFS: warn above −60 (0.1 % of full scale), fail above −40
    /// (1 %). House rule: under −60 dBFS an offset costs less than 0.01 dB of
    /// headroom; at −40 it is an asymmetric waveform that thumps at every edit.
    public static let dcWarn = -60.0
    public static let dcFail = -40.0

    /// Silence, dBFS: a sample at or under this level counts as silent. House
    /// rule: the noise floor of a 10-bit recording, well above dither (−96)
    /// and well under any audible tail of a preview.
    public static let silenceDBFS = -60.0
    /// Leading silence, s. House rule: a preview player that waits longer
    /// than 0.1 s before sounding reads as slow to start.
    public static let leadingSilenceWarn = 0.1
    /// Trailing silence, s. House rule: past 1 s a preview ends with a gap
    /// a listener notices.
    public static let trailingSilenceWarn = 1.0

    /// Left–right correlation. The phase-meter scale: +1 mono, 0 unrelated,
    /// −1 inverted. Warn under −0.2, fail under −0.5 — house rules: very wide
    /// synth patches sit a little either side of 0 (−0.29…+0.22 across 13 real
    /// preset previews), so a reading just under 0 is width, not a fault; mono
    /// loss says how much it costs.
    public static let correlationWarn = -0.2
    public static let correlationFail = -0.5

    /// Mono fold-down loss, dB. Arithmetic: summing (L+R)/2, identical
    /// channels lose 0 dB and unrelated ones exactly 3.01 dB; losing more needs
    /// anti-phase content, which cancels. Warn half a dB past that (house
    /// rule: room for two unrelated channels' measured loss to wander), fail
    /// past 6 dB (house rule: three quarters of the energy gone).
    public static let monoLossWarn = -3.5
    public static let monoLossFail = -6.0

    // MARK: Format

    /// Sample rate, Hz: under 44.1 kHz the top of the audible band is gone.
    /// CD audio, and the floor every distributor accepts.
    public static let minimumSampleRate = 44_100.0

    // MARK: Verdicts

    static func loudness(_ integrated: Double?, target: LoudnessTarget?) -> Verdict {
        guard let integrated else {
            return Verdict("loudness", .info, "no integrated loudness: silent, or shorter than the 0.4 s BS.1770 needs")
        }
        let value = String(format: "%.1f LUFS", integrated)
        if let target {
            let miss = integrated - target.integrated
            let words = String(format: "%@, %.1f LU %@ the %.1f LUFS target", value, abs(miss),
                               miss > 0 ? "over" : "under", target.integrated)
            if abs(miss) <= targetTolerance { return Verdict("loudness", .ok, String(format: "%@, on the %.1f LUFS target (±0.5 LU)", value, target.integrated)) }
            if abs(miss) <= targetLiveTolerance { return Verdict("loudness", .warn, words + " (EBU R128 allows ±0.5 LU for files)") }
            return Verdict("loudness", .fail, words)
        }
        let gap = integrated - streamingReference
        if abs(gap) < 0.5 {
            return Verdict("loudness", .info, "\(value): where streaming services play (−14 LUFS)")
        }
        if gap > 0 {
            return Verdict("loudness", .info, String(format: "%@: %.1f LU over the −14 LUFS streaming services play at, so they turn it down %.1f dB", value, gap, gap))
        }
        return Verdict("loudness", .info, String(format: "%@: %.1f LU under the −14 LUFS streaming services play at; they raise it only as far as its peaks allow", value, -gap))
    }

    static func truePeak(_ dBTP: Double, ceiling: Double) -> Verdict {
        let value = String(format: "%.2f dBTP", dBTP)
        if dBTP <= ceiling { return Verdict("true-peak", .ok, String(format: "%@, under the %.1f dBTP ceiling", value, ceiling)) }
        if dBTP <= truePeakFail {
            return Verdict("true-peak", .warn, String(format: "%@, over the %.1f dBTP ceiling: a lossy encode of it may clip", value, ceiling))
        }
        return Verdict("true-peak", .fail, "\(value): over full scale between samples, so it clips in a DAC or an encoder")
    }

    static func samplePeak(_ dBFS: Double, overs: Int) -> Verdict {
        if overs > 0 {
            return Verdict("sample-peak", .fail, String(format: "%.2f dBFS: %d samples over full scale, which clip when written as integer audio", dBFS, overs))
        }
        return Verdict("sample-peak", .info, String(format: "%.2f dBFS", dBFS))
    }

    static func clipping(_ report: ClippingReport) -> Verdict {
        if report.runs > 0 {
            let at = report.firstRunAt.map { String(format: ", the first at %.2f s", $0) } ?? ""
            return Verdict("clipping", .fail, "\(report.runs) clipped run\(report.runs == 1 ? "" : "s") (\(clipRunLength)+ samples in a row at full scale, the longest \(report.longestRun))\(at)")
        }
        if report.fullScaleSamples > 0 {
            return Verdict("clipping", .ok, "\(report.fullScaleSamples) sample\(report.fullScaleSamples == 1 ? "" : "s") touch full scale, never \(clipRunLength) in a row")
        }
        return Verdict("clipping", .ok, "nothing at full scale")
    }

    static func dcOffset(_ dBFS: Double) -> Verdict {
        let value = dBFS <= -200 ? "none" : String(format: "%.1f dBFS", dBFS)
        if dBFS > dcFail { return Verdict("dc-offset", .fail, "\(value): the waveform sits off centre and thumps at edits") }
        if dBFS > dcWarn { return Verdict("dc-offset", .warn, "\(value), over the −60 dBFS line") }
        return Verdict("dc-offset", .ok, value)
    }

    static func silence(leading: Double, trailing: Double, duration: Double) -> [Verdict] {
        if leading >= duration {
            return [Verdict("silence", .fail, "silent throughout (nothing over −60 dBFS)")]
        }
        let lead = leading > leadingSilenceWarn
            ? Verdict("leading-silence", .warn, String(format: "%.2f s of silence before it starts", leading))
            : Verdict("leading-silence", .ok, String(format: "%.3f s", leading))
        let tail = trailing > trailingSilenceWarn
            ? Verdict("trailing-silence", .warn, String(format: "%.2f s of silence after it ends", trailing))
            : Verdict("trailing-silence", .ok, String(format: "%.3f s", trailing))
        return [lead, tail]
    }

    static func stereo(correlation: Double?, monoLoss: Double?) -> [Verdict] {
        var verdicts: [Verdict] = []
        if let correlation {
            let value = String(format: "%.2f", correlation)
            if correlation < correlationFail {
                verdicts.append(Verdict("correlation", .fail, "\(value): the channels are mostly in opposite phase"))
            } else if correlation < correlationWarn {
                verdicts.append(Verdict("correlation", .warn, "\(value): on balance the channels oppose each other"))
            } else {
                verdicts.append(Verdict("correlation", .ok, value))
            }
        }
        if let monoLoss {
            let value = String(format: "%.1f dB in mono", monoLoss)
            if monoLoss < monoLossFail {
                verdicts.append(Verdict("mono", .fail, "\(value): anti-phase content cancels when summed"))
            } else if monoLoss < monoLossWarn {
                verdicts.append(Verdict("mono", .warn, "\(value): more than unrelated channels lose (3.0 dB), so some of it cancels"))
            } else {
                verdicts.append(Verdict("mono", .ok, "\(value) (unrelated channels lose 3.0)"))
            }
        }
        return verdicts
    }

    static func dynamics(crest: Double, plr: Double?, range: Double?) -> Verdict {
        var parts = [String(format: "crest factor %.1f dB", crest)]
        if let plr { parts.append(String(format: "peak to loudness %.1f dB", plr)) }
        if let range { parts.append(String(format: "loudness range %.1f LU", range)) }
        return Verdict("dynamics", .info, parts.joined(separator: ", "))
    }

    static func format(_ format: SourceFormat) -> Verdict {
        let rate = String(format: "%g kHz", format.sampleRate / 1000)
        let depth = format.bitDepth.map { "\($0)-bit\(format.isFloat ? " float" : "") " } ?? ""
        let words = "\(depth)\(format.codec), \(rate), \(format.channels == 1 ? "mono" : format.channels == 2 ? "stereo" : "\(format.channels) channels")"
        if let bits = format.bitDepth, bits < 16 {
            return Verdict("format", .fail, "\(words): under 16 bits, the noise floor is audible")
        }
        if format.isLossy {
            return Verdict("format", .warn, "\(words): a lossy source; mastering it bakes in the codec's artefacts")
        }
        if format.sampleRate < minimumSampleRate {
            return Verdict("format", .warn, "\(words): under 44.1 kHz the top of the audible band is gone")
        }
        return Verdict("format", .ok, words)
    }
}
