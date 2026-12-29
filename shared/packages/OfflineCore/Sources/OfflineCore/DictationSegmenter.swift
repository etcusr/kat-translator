/// Chooses a prefix of unprocessed 16 kHz mono PCM. Advance the input by
/// exactly the returned count. On Stop, drain the remaining slice with
/// `final: true`, including samples that arrived during the last inference.
public enum DictationSegmenter {
    private static let rate = 16_000
    public static let lookaheadSamples = 20 * rate

    public static func next(in samples: [Float], final: Bool, pause: Int? = nil,
                            minimumSeconds: Int = 6) -> Int? {
        next(in: samples[...], final: final, pause: pause, minimumSeconds: minimumSeconds)
    }

    public static func next(in samples: ArraySlice<Float>, final: Bool, pause: Int? = nil,
                            minimumSeconds: Int = 6) -> Int? {
        boundary(in: samples, final: final, pause: pause, minimumSeconds: minimumSeconds)?.length
    }

    /// The length and an optional confirmed VAD pause are relative to
    /// the beginning of this slice, even if its startIndex is nonzero.
    /// A heavier recognizer can amortize startup over longer chunks (6–12 s).
    /// Only a confirmed VAD pause or sustained quiet can end a sentence.
    /// On Stop, a bounded window can contain only the first 20 s of the
    /// remaining recording. Reserve the tail using the full remaining length.
    public static func boundary(in samples: ArraySlice<Float>, final: Bool, pause: Int? = nil,
                                minimumSeconds: Int = 6, remainingSamples: Int? = nil) -> (length: Int, isPause: Bool)? {
        let count = samples.count
        guard count > 0 else { return nil }
        let remaining = max(count, remainingSamples ?? count)
        if final && remaining <= lookaheadSamples { return (count, false) }
        let minimum = min(12, max(6, minimumSeconds)) * rate
        guard count >= minimum else { return nil }

        // If a backlog remains at Stop, do not manufacture a tiny last chunk.
        let reserve = remaining >= 2 * minimum ? minimum : 6 * rate
        let limit = min(lookaheadSamples, count, final ? remaining - reserve : count)
        if let pause, pause >= minimum, pause <= limit { return (pause, true) }

        let frame = rate / 50 // 20 ms
        let quietFrames = 18 // 360 ms, longer than gaps inside a word
        let forced = count >= lookaheadSamples
        var quiet = 0
        var average: Float = 0
        var previous: Float = 0, earlier: Float = 0
        var bestEnergy = Float.infinity
        let target = min(16 * rate, limit)
        var best = target

        return samples.withUnsafeBufferPointer { pcm in
            for end in stride(from: frame, through: limit, by: frame) {
                var energy: Float = 0
                for i in (end - frame)..<end { energy += pcm[i] * pcm[i] }

                // Compare energy with the recent signal (~1 s), not a fixed
                // microphone gain. Digital silence before speech is not a pause.
                quiet = energy * 32 < average ? quiet + 1 : 0
                average += (energy - average) * 0.02
                let midpoint = end - quietFrames * frame / 2
                if midpoint >= minimum && quiet >= quietFrames { return (midpoint, true) }

                // With a 24–26 s Whisper backlog the tail reservation can
                // otherwise leave a single forced cut in the middle of a word.
                // Accept 120 ms of quiet up to one second earlier, without
                // treating such a short gap as the end of a sentence.
                if final, forced, minimum == 12 * rate, limit < minimum + 2 * rate,
                   quiet >= 6, end >= minimum - rate + 3 * frame, end <= minimum {
                    return (end - 3 * frame, false)
                }

                // For uninterrupted speech, prefer a quiet 60 ms interval
                // over an isolated zero crossing. Keep some audio in reserve.
                if forced && end >= 12 * rate + 3 * frame / 2 && end <= 18 * rate {
                    let score = earlier + previous + energy
                    let cut = end - 3 * frame / 2
                    if score < bestEnergy || (score == bestEnergy && abs(cut - target) < abs(best - target)) {
                        bestEnergy = score
                        best = cut
                    }
                }
                earlier = previous
                previous = energy
            }
            return forced ? (best, false) : nil
        }
    }

    /// Use the previous chunk's boundary. A forced cut can split a sentence,
    /// even if the recognizer capitalized the beginning of the next chunk.
    public static func join(_ prefix: String, _ text: String, afterPause: Bool) -> String {
        var left = prefix[...]
        while left.last?.isWhitespace == true { left.removeLast() }
        let right = text.drop(while: \.isWhitespace)
        guard let last = left.last else { return String(right) }
        guard let first = right.first else { return String(left) }
        if ".,!?…:;،؛؟。，、！？：；»›".contains(first) || "«‹¿¡".contains(last) ||
            first.unicodeScalars.first?.properties.generalCategory == .closePunctuation ||
            last.unicodeScalars.first?.properties.generalCategory == .openPunctuation {
            return String(left) + right
        }
        // A forced boundary can fall inside a Chinese or Japanese word,
        // date or counter. Do not remove ordinary Korean or Latin spacing.
        if (isHanOrKana(first) && (isHanOrKana(last) || last.isNumber || "。，、！？：；".contains(last))) ||
            (isHanOrKana(last) && first.isNumber) {
            return String(left) + right
        }
        let sentence = afterPause && last.isLetter && first.isLetter && first.isUppercase
        return String(left) + (sentence ? ". " : " ") + right
    }

    private static func isHanOrKana(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return scalar.properties.isIdeographic || (0x3040...0x30FF).contains(scalar.value) ||
            (0xFF66...0xFF9F).contains(scalar.value)
    }
}
