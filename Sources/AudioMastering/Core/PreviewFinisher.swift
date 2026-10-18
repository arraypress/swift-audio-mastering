//
//  PreviewFinisher.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  One preview, finished the same way as every other in its pack: silence
//  trimmed from both ends, faded, then levelled to the target under the
//  true-peak ceiling. The order matters: the loudness is measured on what
//  will be heard, after the fades have taken their share.
//
//  The trim cuts at the first and last sample over the silence line
//  (−60 dBFS by default) and keeps nothing either side: the step it leaves
//  is at most 0.1 % of full scale, under any click a listener could hear.
//

import Accelerate
import Foundation

/// Finishing previews.
public enum PreviewFinisher {

    /// Trims, fades and levels `audio`.
    public static func finish(_ audio: PCMAudio, settings: FinishSettings,
                              limiter: LimiterSettings = LimiterSettings(),
                              name: String = "the audio") throws -> (audio: PCMAudio, report: FinishReport) {
        guard settings.fadeInMs >= 0, settings.fadeOutMs >= 0 else {
            throw AudioMasteringError.badSetting("a fade cannot be negative")
        }
        var working = audio
        var cut = (start: 0, end: 0)
        if settings.trimSilence {
            let silence = SampleScan.silence(audio.channels, sampleRate: audio.sampleRate, thresholdDBFS: settings.silenceDBFS)
            guard silence.leading < audio.frameCount else { throw AudioMasteringError.noLoudness(name) }
            cut = (silence.leading, silence.trailing)
            working = trimmed(audio, start: cut.start, end: cut.end)
        }
        let fades = fade(working, inMs: settings.fadeInMs, outMs: settings.fadeOutMs)
        let (levelled, loudness) = try LoudnessNormalizer.normalize(fades.audio, to: settings.target, limiter: limiter, name: name)
        let rate = audio.sampleRate
        return (levelled, FinishReport(
            trimmedStart: Double(cut.start) / rate, trimmedEnd: Double(cut.end) / rate,
            durationBefore: audio.duration, durationAfter: levelled.duration,
            fadeInMs: fades.inMs, fadeOutMs: fades.outMs, loudness: loudness))
    }

    /// `audio` without `start` frames at the front and `end` at the back.
    public static func trimmed(_ audio: PCMAudio, start: Int, end: Int) -> PCMAudio {
        let upper = max(start, audio.frameCount - end)
        return PCMAudio(channels: audio.channels.map { Array($0[start..<upper]) }, sampleRate: audio.sampleRate)
    }

    /// Raised-cosine fades. Each is held to half the file, so a fade-in and
    /// a fade-out never overlap.
    public static func fade(_ audio: PCMAudio, inMs: Double, outMs: Double) -> (audio: PCMAudio, inMs: Double, outMs: Double) {
        let frames = audio.frameCount
        let fadeIn = min(Int((inMs / 1000 * audio.sampleRate).rounded()), frames / 2)
        let fadeOut = min(Int((outMs / 1000 * audio.sampleRate).rounded()), frames / 2)
        guard fadeIn > 0 || fadeOut > 0 else { return (audio, 0, 0) }
        var gain = [Float](repeating: 1, count: frames)
        for i in 0..<fadeIn { gain[i] = Float(0.5 - 0.5 * cos(Double.pi * Double(i) / Double(fadeIn))) }
        for i in 0..<fadeOut { gain[frames - 1 - i] *= Float(0.5 - 0.5 * cos(Double.pi * Double(i) / Double(fadeOut))) }
        let faded = PCMAudio(channels: audio.channels.map { vDSP.multiply($0, gain) }, sampleRate: audio.sampleRate)
        return (faded, Double(fadeIn) / audio.sampleRate * 1000, Double(fadeOut) / audio.sampleRate * 1000)
    }
}
