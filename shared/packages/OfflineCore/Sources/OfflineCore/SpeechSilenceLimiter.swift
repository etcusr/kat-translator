import Foundation
public enum SpeechSilenceLimiter {
    /// Only runs whose every sample is very quiet are shortened; retain guard audio at both edges.
    public static func compact(_ pcm: SpeechPCM) -> SpeechPCM {
        guard (1...192_000).contains(pcm.sampleRate), !pcm.samples.isEmpty else { return pcm }
        let frame = max(1, pcm.sampleRate / 50)
        let cap = pcm.sampleRate
        let edge = max(1, pcm.sampleRate * 80 / 1000)
        let samples = pcm.samples
        // A normal fragment needs no new buffer. Only collect the interiors of
        // pauses that exceed the cap, then copy the retained spans in bulk.
        var cuts: [Range<Int>] = []
        var removed = 0
        var position = 0
        while position < samples.count {
            let start = position
            while position < samples.count {
                let next = min(samples.count, position + frame)
                guard samples[position..<next].allSatisfy({ abs($0) < 0.0015 }) else { break }
                position = next
            }
            let keep = start == 0 || position == samples.count ? edge : cap
            if position - start > keep {
                let left = keep / 2
                let cut = (start + left)..<(position - (keep - left))
                cuts.append(cut)
                removed += cut.count
            }
            // The first non-quiet frame ended this run. Skip it exactly once.
            position += frame
        }
        guard !cuts.isEmpty else { return pcm }
        var output: [Float] = []
        output.reserveCapacity(samples.count - removed)
        var copied = 0
        for cut in cuts {
            output.append(contentsOf: samples[copied..<cut.lowerBound])
            copied = cut.upperBound
        }
        output.append(contentsOf: samples[copied...])
        return SpeechPCM(samples: output, sampleRate: pcm.sampleRate)
    }
}
