# swift-audio-mastering

Finishing audio, measured: ITU-R BS.1770-4 / EBU R128 loudness (integrated, short-term, momentary, Tech 3342 loudness range), 4× true peak, a true-peak limiter, loudness normalisation that lands on its target, reference spectrum matching, and the per-file checks a release needs (clipping, DC, silence, stereo phase, mono fold-down). AVFoundation and Accelerate only; nothing leaves the machine. The `master` CLI is the front end.

```swift
import AudioMastering

let (audio, format) = try AudioFile.read(url)            // anything AVFoundation opens, at its own rate
let loudness = LoudnessMeter.measure(audio)                // .integrated, .shortTermMax, .momentaryMax, .range
TruePeak.dBTP(of: audio.channels)                          // 4× oversampled, BS.1770-4 Annex 2

let report = AudioCheck.inspect(audio, format: format)     // every measurement, each with a verdict
report.verdicts.filter { $0.level >= .warn }

let (levelled, how) = try LoudnessNormalizer.normalize(audio, to: LoudnessPreset.streaming.target)
how.after.integrated                                       // −14.00, under −1 dBTP; how.limiter says what it took

let (matched, match) = try SpectrumMatch.match(audio, to: reference, settings: MatchSettings(amount: 0.7))
match.distanceBefore; match.distanceAfter; match.curve     // dB, and the EQ applied per ⅙ octave

try AudioFile.write(levelled, to: out, as: AudioFileFormat(container: .wav, encoding: .int24))
```

## What it reuses, and what it does not

| Piece | From | Why |
|---|---|---|
| BS.1770 loudness meter | **moved from swift-video-forge** (`Support/Loudness.swift`, internal there) | The K-weighting from the standard's analogue values, 100 ms steps, four-step blocks and both gates are video-forge's. Here it is public and grows short-term loudness, maxima, the Tech 3342 range and the surround weights, and its biquads run on `vDSP.Biquad<Double>`. Float biquads were measured 0.003 dB off at 25 Hz; Double matches a scalar Double reference to 1e-11 dB. |
| True-peak interpolator | video-forge's shape, **a different kernel** | See *True peak* below: an even-length kernel reads Tech 3341's true-peak cases up to 0.17 dB low. |
| Decoding | AudioTimbre's `AudioDecoder` (swift-media-kit) | The decoder muse already uses: any AVFoundation file as deinterleaved float at its own rate. |
| Stereo correlation, peak/RMS | AudioTimbre's `StereoAnalysis` and `Loudness.measure` | Already the fleet's measurements; `check` reports them, not a second copy. |
| FFT | Accelerate's `vDSP_fft_zrip`, wrapped once in `Support/RealFFT.swift` | The sibling FFTs (paul-stretch's `PSFFT`, AudioTimbre's `Spectrum`, vocal-isolation's `DFTSetup`) are internal to their libraries and each a thin vDSP wrapper; there is nothing public to depend on. |
| Limiter | written here | Apple's `AUPeakLimiter` (paul-stretch's effects) and `AUDynamicsProcessor` (`aud clean`) watch sample values and promise no ceiling. A −1 dBTP delivery spec is about the peak between samples. |
| Resampling | none | Nothing here changes a sample rate. True peak is a polyphase FIR on `vDSP_conv`, and spectra are compared on a frequency axis, so a 44.1 kHz mix matches a 48 kHz reference without either being resampled. |
| Test fixtures | swift-fixture-kit (tests only) | The click and noise fixtures in the loudness tests. |

The fleet also holds **paul-stretch's `Loudness.integrated`** (public, batch, stereo): it agrees with this meter to 0.01 LU on all nine files compared (six synthetic, three real), as the same algorithm should. Its `normalize` caps the *sample* peak although its comment says "true-peak safety". Moving paul-stretch and video-forge onto this library is a follow-up for their next releases. Note that paul-stretch supports macOS 10.15/iOS 13 and this library floors at macOS 14/iOS 17.

**muse's loudness is Apple's MusicUnderstanding** (`LoudnessResult`), not BS.1770 code of the fleet's. Measured against the synthesised EBU cases it matches (−23, −23, −22.6, −24.5 LUFS), so it gates. On real wide-stereo previews it was 0.3 and 1.3 LU off (one preview −13.7 vs −13.99, another −19.0 vs −20.34), and its `peakDb` is a sample peak, not a true peak: −9 dB on a sine whose true peak is −6.02 dBTP. On real files it also reads under the file's actual sample peak (−3.3 vs −1.94). Use this library where the number has to be the standard's.

## Measured accuracy

Every case is synthesised in the tests with the levels and durations the documents give. Tolerances are the documents'. The tests also hold the accuracy measured here, so a change that loses accuracy fails before it fails the standard.

| Cases | Expected | Measured | Tolerance |
|---|---|---|---|
| EBU Tech 3341 case 1 (1 kHz stereo at −23 dBFS): I, M, S | −23.0 LUFS | −23.037 each | ±0.1 LU |
| Tech 3341 case 2 (−33 dBFS): I, M, S | −33.0 | −33.037 each | ±0.1 |
| Tech 3341 case 3 (relative gate: −36 / −23 / −36 dBFS) | −23.0 | −23.057 | ±0.1 |
| Tech 3341 case 4 (absolute gate: −72 / −36 / −23 / −36 / −72) | −23.0 | −23.057 | ±0.1 |
| Tech 3341 case 6 (5.0: L R −28, C −24, Ls Rs −30 dBFS) | −23.0 | −23.060 | ±0.1 |
| Case 1 at 44.1 and 96 kHz | −23.0 | −23.038, −23.032 | ±0.1 |
| Short-term constant over a 3 s period, momentary over 0.4 s | −22.60 | −22.633 (flat) | ±0.1 |
| EBU Tech 3342 cases 1–4 (LRA) | 10, 5, 20, 15 LU | 10.000, 5.000, 20.000, 15.000 | ±1 LU |
| A 60 s ramp −40 → −10 dBFS (LRA, percentiles exercised) | 23.935 LU | 23.950 | test: ±0.3 |
| Tech 3341 cases 15–19 true peak (fs/4 0° and 45°, fs/6 60°, fs/8 67.5°, fs/4 45° +3 dB) at 48 and 44.1 kHz | −6.02 / +2.98 dBTP | ±0.000 (10 cases) | +0.2 / −0.4 dB |
| Sines 1–20 kHz at 13 phases each (4× grid limit) | 20·log10(A) | worst −0.262, worst over +0.000 dB | BS.1770 Annex 2 |

**Within ±0.1 LU on all 11 EBU Tech 3341 loudness readings (worst −0.060), exact on the 4 Tech 3342 range cases, and within ±0.002 dB on the 10 true-peak cases.** The −0.037 common to the 1 kHz cases is the standard's own: the K-filter's gain at 1 kHz is 0.037 dB short of the 0.691 dB the loudness formula's constant assumes.

## Loudness normalisation and the limiter

`LoudnessNormalizer.normalize` applies plain gain when it fits. When the gain would push the true peak over the ceiling, the limiter takes the peaks, and the gain is found again, by secant search over apply, limit and measure, until the measured loudness is within 0.01 LU. Measured over 30 cases (sine, white and pink noise, a synthetic drum loop at −6 and −0.1 dBFS, a 100 Hz sine at −0.3 dBFS, FixtureKit's click and noise fixtures) × targets −14, −9, −8 (−0.3 dBTP) and −23 LUFS:

- **Worst miss from the written 24-bit file: 0.034 LU.** Highest true peak: 0.020 dB under the ceiling (the first pass aims 0.02 dB under). The limiter engaged in 10 cases and needed one pass in every one.
- **A click track cannot be made loud, and says so.** FixtureKit's click (30 ms bursts, PLR 22.6 dB) reaches −23 and −20 LUFS. At −14 the limiter takes the peaks, the release swallows each burst, and the loudness stops rising at −18.8. The report says it missed, still under the ceiling.

The limiter is look-ahead (3 ms), linked across channels, and gated on the true peak (the same 4× envelope the meter uses). **Its guarantee is arithmetic, not tuning.** It takes the gain each sample needs, holds the minimum over the next L+1 samples, releases exponentially (τ 100 ms) without ever rising above that hold, then smooths through two box filters whose span is L+1. Every value the boxes average is at most what the sample being limited needs, so the smooth attack never lets a peak through. The output is measured anyway and the pass repeated if the gain's movement inside the interpolator nudged a peak over. That never happened on the test signals. Measured transparency:

| Material, pushed into a −1 dBTP ceiling | Result |
|---|---|
| 1 kHz tone, 3 dB over | gain settles to a constant: residual −148.9 dB (no distortion) |
| 100 Hz tone, 2 dB over (peaks every 5 ms, so the gain cannot be steady) | residual −45.7 dB |
| Pink noise, 2 dB over | tonal balance moves 0.018 dB |
| Drum loop, 2 dB over | tonal balance moves 0.31 dB |
| A loud hit in a quiet tone | not one sample changes before the 3 ms look-ahead; within 0.01 dB of unity 1 s after; bit-exact 2 s after |

## Reference matching

`SpectrumMatch.match` compares long-term average spectra: Hann-windowed frames of about 170 ms, half overlapped, power averaged over every frame and channel, as a density per hertz. These are smoothed into ⅙-octave (or ⅓) bands on the base-2 grid through 1 kHz. The per-band difference, with the level difference removed (its mean over 50 Hz–12 kHz), is scaled by `amount` and held inside the boost and cut limits (6 dB each by default). Nothing is boosted under 30 Hz, or where the input band is 60 dB under its strongest (the empty top of a band-limited MP3). The curve is applied as a **linear-phase FIR** (16384 taps at 44.1/48 kHz, Hann-windowed frequency sampling) by FFT overlap-add, with its delay removed, so the output lines up with the input sample for sample and no band moves in time. The loudness is then put back (or set to the reference's) under the true-peak ceiling.

The spectral distance is the RMS of the per-band difference over 50 Hz–12 kHz with the level removed. Measured: pink noise against pink noise through an RBJ-cookbook −4 dB at 250 Hz and +4 dB shelf at 6 kHz (independent biquads, not this library's FIR) **drops from 1.96 to 0.06 dB**. The curve found reads −4 and +4 back within 0.75 dB, and the same holds against a 48 kHz reference from a 44.1 kHz input (1.96 → 0.08 dB). A flat curve is the identity to 1e-5.

## Thresholds and where they come from

`Support/Thresholds.swift` is this table.

| Check | Line | Source |
|---|---|---|
| Loudness, with a target | ok within ±0.5 LU, warn within ±1.0, fail beyond | EBU R128 (2020): ±0.5 LU for file-based delivery, ±1.0 LU for live |
| Loudness, no target | described against −14 LUFS (info) | Spotify for Artists, "Loudness normalization": playback at −14 LUFS |
| True peak | ok ≤ ceiling (−1 dBTP default), warn ≤ 0 dBTP, fail above | EBU R128 and Spotify's guidance: −1 dBTP; over 0 dBTP a DAC or encoder clips |
| Sample peak | fail when a float file holds samples over full scale | they clip when written as integer audio |
| Clipping | fail on any run of ≥ 3 consecutive samples at ≥ 32767/32768 of full scale | the digital-meter convention for an "over": one full-scale sample can be a peak, several in a row are a flattened waveform; three is the usual count. 32767/32768 so a 16-bit file at its rail counts |
| DC offset | warn over −60 dBFS (0.1 %), fail over −40 dBFS (1 %) | house rule: under −60 dBFS it costs < 0.01 dB of headroom; at −40 it is an asymmetric waveform that thumps at edits |
| Silence | a sample ≤ −60 dBFS is silent; warn on > 0.1 s leading, > 1 s trailing | house rules (no standard exists): a preview that waits longer than 0.1 s reads as slow to start; past 1 s a tail is a noticeable gap |
| Correlation | warn under −0.2, fail under −0.5 | phase-meter convention (+1 mono, 0 unrelated, −1 inverted); the cuts are house rules. 13 real wide synth previews read −0.29…+0.22, so a reading just under 0 is width, not a fault |
| Mono fold-down loss | ok down to −3.5 dB, warn to −6, fail beyond | arithmetic: summing (L+R)/2, identical channels lose 0 dB and unrelated ones 3.01 dB (measured −3.01 on independent pink noise). Losing more needs anti-phase content. The 0.5 dB margin and the −6 cut are house rules |
| Crest factor, PLR, LRA | reported (info) | no pass/fail line exists that suits every genre |
| Format | fail under 16 bits; warn for a lossy codec or under 44.1 kHz | CD audio is the floor every distributor accepts; a lossy source bakes its artefacts into the master |

## True peak

BS.1770-4 Annex 2's example interpolator has 48 taps. An even length puts all four interpolated points 1/8 sample off the sample grid, so none of them is the sample itself. video-forge's meter, where this file's shape comes from, inherited that, and measured on the Tech 3341 cases it read an fs/4 sine at 45° 0.17 dB low (fs/6 at 60°: 0.07 dB low). Here the kernel is **129 taps (4 × 32 + 1, Kaiser β 10), centred on a tap**. Phase 0 is the samples themselves, phases 1–3 land exactly on the quarter points, and those cases read exact.

**Why 32 taps a phase:** content near Nyquist. Full-band white noise has no single true peak: the reading climbs with the interpolator's length. Measured on 3 s of it: 12 taps/phase −1.81 dBTP, 16 −1.43, 32 −1.10, 256 −0.53. A limiter should err high. No 4× meter avoids a sine near the top of the band peaking between the quarter points: over 1–20 kHz the worst under-read is 0.26 dB.

## Formats

Reading is whatever AVFoundation opens: WAV, AIFF/AIFC, CAF, MP3, AAC/M4A, ALAC, FLAC. Writing goes through AVAudioFile only, at the audio's own sample rate. Measured on macOS 27.0.1:

| Container | Encodings |
|---|---|
| WAV, AIFF, CAF | 16-bit (TPDF-dithered, seeded, so the same input writes the same file), 24-bit, 32-bit float |
| M4A (Apple Lossless) | 16 or 24-bit. ALAC obeys `AVEncoderBitDepthHintKey`; `AVLinearPCMBitDepthKey` writes 32-bit |
| FLAC | 24-bit only. Apple's encoder ignores both bit-depth keys, so 16-bit FLAC is refused rather than silently written as 24 |

Lossy outputs (AAC, MP3) are left out on purpose: an encoder moves the true peak after it was measured. Every write goes to a temporary file beside the destination, is read back for its frame count, and is then moved into place.

## Limits

- Files are decoded whole into memory: a 4-minute stereo 44.1 kHz file is 84 MB of float.
- More than two channels: loudness weights 5.0 (L R C Ls Rs) and 5.1 (L R C LFE Ls Rs) per BS.1770-4. Other layouts weigh every channel 1.0, and correlation and mono loss are stereo only.
- Mono is one channel, as BS.1770 sums it: a mono file reads 3.01 LU under the same signal in both channels. Some players treat mono as dual-mono.
- A true peak read at 4× can sit up to 0.26 dB under the real one near the top of the band (sines at 16–20 kHz); the ceiling is enforced on the 4× reading.
- `match` is a static EQ: it matches tonal balance, not dynamics or stereo width.

## Requirements

macOS 14+ / iOS 17+, Swift 6.2. Built and measured on macOS 27.0.1 (Apple M3 Max).

## License

MIT — see [LICENSE](LICENSE).
