//
//  SampleScan.swift
//  AudioMastering
//
//  Created by David Sherlock on 2026.
//
//  The per-sample measurements: full-scale runs, DC, and where the sound
//  starts and stops.
//

import Accelerate
import Foundation

enum SampleScan {

    /// Full-scale runs, per channel.
    static func clipping(_ channels: [[Float]], sampleRate: Double) -> ClippingReport {
        let rail = Float(Thresholds.fullScale)
        var runs = 0, fullScale = 0, longest = 0, overs = 0
        var first: Int?
        for channel in channels {
            var run = 0
            func close(at index: Int) {
                if run >= Thresholds.clipRunLength {
                    runs += 1
                    let start = index - run
                    first = min(first ?? start, start)
                }
                longest = max(longest, run)
                run = 0
            }
            for (index, sample) in channel.enumerated() {
                let magnitude = abs(sample)
                if magnitude > 1 { overs += 1 }
                if magnitude >= rail {
                    fullScale += 1
                    run += 1
                } else if run > 0 {
                    close(at: index)
                }
            }
            close(at: channel.count)
        }
        return ClippingReport(runs: runs, fullScaleSamples: fullScale, longestRun: longest,
                              firstRunAt: first.map { Double($0) / sampleRate }, overs: overs)
    }

    /// The largest channel mean, dBFS.
    static func dcOffset(_ channels: [[Float]]) -> Double {
        let largest = channels.map { channel in
            channel.isEmpty ? 0 : abs(vDSP.sum(vDSP.floatToDouble(channel)) / Double(channel.count))
        }.max() ?? 0
        return Statistics.decibels(largest)
    }

    /// Seconds of silence before the first and after the last sample above
    /// `thresholdDBFS` in any channel; the whole length each for silence.
    static func silence(_ channels: [[Float]], sampleRate: Double,
                        thresholdDBFS: Double = Thresholds.silenceDBFS) -> (leading: Int, trailing: Int) {
        let frames = channels.first?.count ?? 0
        let level = Float(Statistics.linear(thresholdDBFS))
        var first = frames, last = -1
        for channel in channels {
            if let index = channel.firstIndex(where: { abs($0) > level }) { first = min(first, index) }
            if let index = channel.lastIndex(where: { abs($0) > level }) { last = max(last, index) }
        }
        guard last >= 0 else { return (frames, frames) }
        return (first, frames - 1 - last)
    }
}
