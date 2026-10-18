//
//  SpectrumMatch.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  Matching a mix's tonal balance to a reference's.
//
//  1. The long-term average spectrum of each: Hann-windowed frames of about
//     170 ms (8192 samples at 44.1/48 kHz), half-overlapped, power averaged
//     over every frame and channel, as a density per hertz — so a 44.1 kHz
//     input and a 48 kHz reference are compared on one frequency axis and
//     nothing is resampled.
//  2. Smoothed into ⅓- or ⅙-octave bands (the base-2 grid through 1 kHz),
//     20 Hz to 20 kHz or just under Nyquist.
//  3. The difference per band, with the level difference removed (its mean
//     over 50 Hz–12 kHz), times the amount, then held inside the boost and
//     cut limits. Nothing is boosted under 30 Hz, or where the input has
//     nothing to boost (60 dB under its strongest band — the empty top of a
//     band-limited MP3): those bands may only be cut.
//  4. Applied as a LINEAR-PHASE FIR (16384 taps at 48 kHz, Hann-windowed
//     frequency sampling), by FFT overlap-add on vDSP, its delay removed so
//     the output lines up with the input sample for sample. Linear phase so
//     an EQ of ±6 dB moves no transient in time relative to another band.
//  5. The loudness put back where it was (or onto the reference's), under
//     the true-peak ceiling, by `LoudnessNormalizer`.
//
//  The distance reported before and after is the RMS of the per-band
//  difference over 50 Hz–12 kHz with the level difference removed: 0 dB is
//  the same tonal balance.
//

import Accelerate
import Foundation

/// Spectrum matching.
public enum SpectrumMatch {

    /// The band range the level offset and the distance are taken over, Hz.
    public static let comparedBand = 50.0...12_000.0
    /// Under this, bands may only be cut, Hz.
    public static let lowestBoost = 30.0
    /// A band this far under the input's strongest is empty: cut only, dB.
    public static let emptyBandDB = 60.0

    // MARK: Spectrum

    /// The frame size for the long-term spectrum: about 170 ms, a power of two.
    static func frameSize(sampleRate: Double) -> Int {
        var size = 1024
        while Double(size) < 0.15 * sampleRate { size *= 2 }
        return size
    }

    /// Power spectral density per bin of `audio`, averaged over frames and channels.
    static func averageSpectrum(_ audio: PCMAudio) -> (density: [Double], binHz: Double) {
        let size = frameSize(sampleRate: audio.sampleRate)
        let half = size / 2
        let fft = RealFFT(size: size)
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        let windowPower = Double(vDSP.sumOfSquares(window))
        var total = [Double](repeating: 0, count: half + 1)
        var frames = 0
        let hop = half
        for channel in audio.channels {
            var start = 0
            repeat {
                var frame = [Float](repeating: 0, count: size)
                let end = min(start + size, channel.count)
                if end > start { frame.replaceSubrange(0..<(end - start), with: channel[start..<end]) }
                let power = fft.power(vDSP.multiply(frame, window))
                vDSP.add(total, vDSP.floatToDouble(power), result: &total)
                frames += 1
                start += hop
            } while start + size <= channel.count
        }
        // A density: per hertz, per unit window energy, so frame sizes compare.
        let scale = 1 / (Double(max(frames, 1)) * windowPower * audio.sampleRate)
        return (vDSP.multiply(scale, total), audio.sampleRate / Double(size))
    }

    /// The band centres for a resolution, up to `top` Hz.
    static func centres(bandsPerOctave: Int, top: Double) -> [Double] {
        let b = Double(bandsPerOctave)
        let low = Int((log2(20.0 / 1000) * b).rounded(.up)), high = Int((log2(top / 1000) * b).rounded(.down))
        guard high >= low else { return [] }
        return (low...high).map { 1000 * pow(2, Double($0) / b) }
    }

    /// The highest band centre a sample rate supports: 20 kHz, or a sixth of
    /// an octave under Nyquist.
    static func top(sampleRate: Double) -> Double { min(20_000, sampleRate / 2 / pow(2, 1.0 / 6)) }

    /// The smoothed long-term spectrum of `audio`.
    public static func spectrum(of audio: PCMAudio, bandsPerOctave: Int = 6, top: Double? = nil) -> BandSpectrum {
        let (density, binHz) = averageSpectrum(audio)
        let frequencies = centres(bandsPerOctave: bandsPerOctave, top: top ?? Self.top(sampleRate: audio.sampleRate))
        let half = pow(2, 1 / (2 * Double(bandsPerOctave)))
        let levels = frequencies.map { centre -> Double in
            let lo = Int((centre / half / binHz).rounded(.up)), hi = Int((centre * half / binHz).rounded(.down))
            let power: Double
            if hi >= lo, lo >= 0, hi < density.count {
                power = density[lo...hi].reduce(0, +) / Double(hi - lo + 1)
            } else {
                // Narrower than a bin (the lowest bands): interpolate at the centre.
                let position = centre / binHz
                let i = min(Int(position), density.count - 2)
                let t = position - Double(i)
                power = density[i] * (1 - t) + density[i + 1] * t
            }
            return 10 * log10(max(power, 1e-30))
        }
        return BandSpectrum(bandsPerOctave: bandsPerOctave, frequencies: frequencies, levels: levels)
    }

    // MARK: Curve and distance

    /// The per-band difference `reference − input` over the compared band, level removed.
    static func shapeDifference(_ input: BandSpectrum, _ reference: BandSpectrum) -> [Double] {
        let count = min(input.levels.count, reference.levels.count)
        let difference = (0..<count).map { reference.levels[$0] - input.levels[$0] }
        let compared = (0..<count).filter { comparedBand.contains(input.frequencies[$0]) }
        let offset = compared.isEmpty ? 0 : compared.map { difference[$0] }.reduce(0, +) / Double(compared.count)
        return difference.map { $0 - offset }
    }

    /// How far apart two spectra are in shape, dB RMS over 50 Hz–12 kHz.
    public static func distance(_ a: BandSpectrum, _ b: BandSpectrum) -> Double {
        let difference = shapeDifference(a, b)
        let compared = difference.indices.filter { comparedBand.contains(a.frequencies[$0]) }
        guard !compared.isEmpty else { return 0 }
        return (compared.map { difference[$0] * difference[$0] }.reduce(0, +) / Double(compared.count)).squareRoot()
    }

    /// The EQ that moves `input`'s balance toward `reference`'s.
    public static func curve(from input: BandSpectrum, to reference: BandSpectrum, settings: MatchSettings) -> EQCurve {
        let difference = shapeDifference(input, reference)
        let strongest = input.levels.max() ?? 0
        let gains = difference.indices.map { index -> Double in
            var gain = difference[index] * settings.amount
            let empty = input.levels[index] < strongest - emptyBandDB
            if input.frequencies[index] < lowestBoost || empty { gain = min(gain, 0) }
            return min(max(gain, -settings.maxCutDB), settings.maxBoostDB)
        }
        return EQCurve(frequencies: Array(input.frequencies.prefix(gains.count)), gains: gains)
    }

    // MARK: Filter

    /// A linear-phase FIR whose magnitude follows `curve`: `length` taps,
    /// delay `length / 2`.
    static func filter(for curve: EQCurve, sampleRate: Double, length: Int) -> [Float] {
        let half = length / 2
        let logs = curve.frequencies.map(log2)
        // The curve on the FFT grid, linear in log-frequency between band
        // centres and flat beyond the ends.
        let magnitudes = (0...half).map { bin -> Float in
            let frequency = Double(bin) * sampleRate / Double(length)
            guard let first = curve.gains.first, let last = curve.gains.last else { return 1 }
            let gain: Double
            if frequency <= curve.frequencies.first! {
                gain = first
            } else if frequency >= curve.frequencies.last! {
                gain = last
            } else {
                let position = log2(frequency)
                let upper = logs.firstIndex { $0 >= position }!
                let t = (position - logs[upper - 1]) / (logs[upper] - logs[upper - 1])
                gain = curve.gains[upper - 1] * (1 - t) + curve.gains[upper] * t
            }
            return Float(pow(10, gain / 20))
        }
        // Zero-phase impulse: the inverse transform of a real, even spectrum.
        let fft = RealFFT(size: length)
        let zeroPhase = fft.inverseOfRealSpectrum(magnitudes)
        // Centred and windowed: h[n] = h0[n − L/2] · w[n].
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: length, isHalfWindow: false)
        return (0..<length).map { n in zeroPhase[(n - half + length) % length] * window[n] }
    }

    /// `audio` through the curve, aligned to the input.
    public static func apply(_ curve: EQCurve, to audio: PCMAudio) -> PCMAudio {
        let length = 2 * frameSize(sampleRate: audio.sampleRate)
        let taps = filter(for: curve, sampleRate: audio.sampleRate, length: length)
        let convolver = Convolver(taps: taps)
        let delay = length / 2
        let channels = audio.channels.map { channel -> [Float] in
            let full = convolver.convolve(channel)
            return Array(full[delay..<(delay + channel.count)])
        }
        return PCMAudio(channels: channels, sampleRate: audio.sampleRate)
    }

    // MARK: All of it

    /// Matches `input` to `reference`.
    public static func match(_ input: PCMAudio, to reference: PCMAudio, settings: MatchSettings = MatchSettings(),
                             limiter: LimiterSettings = LimiterSettings(),
                             name: String = "the input") throws -> (audio: PCMAudio, report: MatchReport) {
        guard (0...1).contains(settings.amount) else { throw AudioMasteringError.badSetting("the amount is 0…1; got \(settings.amount)") }
        guard [3, 6].contains(settings.bandsPerOctave) else { throw AudioMasteringError.badSetting("bands per octave is 3 or 6; got \(settings.bandsPerOctave)") }
        guard settings.maxBoostDB >= 0, settings.maxCutDB >= 0, settings.maxBoostDB <= 24, settings.maxCutDB <= 24 else {
            throw AudioMasteringError.badSetting("the boost and cut limits are 0…24 dB")
        }
        guard let inputLoudness = LoudnessMeter.integrated(input) else { throw AudioMasteringError.noLoudness(name) }
        guard let referenceLoudness = LoudnessMeter.integrated(reference) else { throw AudioMasteringError.noLoudness("the reference") }

        let top = min(Self.top(sampleRate: input.sampleRate), Self.top(sampleRate: reference.sampleRate))
        let before = spectrum(of: input, bandsPerOctave: settings.bandsPerOctave, top: top)
        let target = spectrum(of: reference, bandsPerOctave: settings.bandsPerOctave, top: top)
        let eq = curve(from: before, to: target, settings: settings)
        let equalised = apply(eq, to: input)

        let level = LoudnessTarget(integrated: settings.matchLoudness ? referenceLoudness : inputLoudness, truePeak: settings.truePeak)
        let (output, loudness) = try LoudnessNormalizer.normalize(equalised, to: level, limiter: limiter, name: name)
        let after = spectrum(of: output, bandsPerOctave: settings.bandsPerOctave, top: top)
        return (output, MatchReport(settings: settings, curve: eq,
                                    distanceBefore: distance(before, target), distanceAfter: distance(after, target),
                                    inputLoudness: inputLoudness, referenceLoudness: referenceLoudness, loudness: loudness))
    }
}
