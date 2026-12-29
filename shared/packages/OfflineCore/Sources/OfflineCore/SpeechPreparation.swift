import Foundation
struct PreparedSpeech: Sendable {
    let text: String
    let pcm: SpeechPCM
    let synthesisSeconds: Double
    let removedSilenceSeconds: Double
}
@MainActor final class SpeechPreparation {
    // The last slice is next. A long document and retries share their
    // original storage until a fragment is handed to the synthesizer.
    private var parts: [Substring]
    private var first = true
    private let speech: any SpeechSynthesisBackend
    private let preferSentences: Bool
    init(text: String, speech: any SpeechSynthesisBackend, startWithSentence: Bool = false) throws {
        self.speech = speech
        self.preferSentences = !startWithSentence
        if startWithSentence, let opening = Self.openingSentences(text) {
            parts = opening.reversed().map { $0[...] }
            return
        }
        let sentences = startWithSentence ? Self.supertonicParts(text) : [text]
        parts = sentences.reversed().map { $0[...] }
    }

    // Bound the lookahead even for a very long paragraph. Leave room for
    // the last words rather than sending a tiny tail to a separate call.
    private func nextBoundary(in input: Substring, limit: Int) throws -> String.Index {
        let pending = input.drop(while: \.isWhitespace)
        guard let end = pending.index(pending.startIndex, offsetBy: limit, limitedBy: pending.endIndex),
              end < pending.endIndex else { return pending.endIndex }
        let last = pending.index(end, offsetBy: limit / 4, limitedBy: pending.endIndex) == nil
            ? pending.index(pending.endIndex, offsetBy: -(limit / 4)) : end
        let window = pending[..<last]
        if preferSentences {
            for i in window.dropFirst(limit / 3).indices.reversed() where ".!?。！？؟।\n".contains(pending[i]) {
                let next = pending.index(after: i)
                // A dot inside a host name or a short title is not a sentence.
                if Self.insideToken(pending, at: next) { continue }
                if pending[i] == "." {
                    let word = pending[..<i].reversed().prefix(while: { !$0.isWhitespace })
                    if word.count <= 2 || word.contains(".") { continue }
                }
                return next
            }
        }
        // Prefer a balanced phrase, but use the full budget before cutting
        // through a word or synthesizing a very short prefix on its own.
        // A thin or nonbreaking space can be a thousands separator. Inspect
        // both neighbours in the full input, even at the edge of the budget.
        func wordBreak(_ index: String.Index) -> Bool {
            pending[index].isWhitespace &&
                !TranslationNumberBoundary.inside(pending[..<index], pending[index...]) &&
                !Self.insideSpokenExpression(pending, at: index)
        }
        if let space = window.dropFirst(limit / 3).indices.last(where: wordBreak)
            ?? pending[...end].indices.last(where: wordBreak) {
            return space
        }
        // An unspaced language or a token longer than the model limit.
        // Keep the existing decimal-aware fallback on a bounded prefix.
        let prefix = String(pending.prefix(2 * limit))
        let pieces = try TextSegments.split(prefix, preferSentences: false) { $0.count <= limit }
        return pending.index(pending.startIndex, offsetBy: pieces[0].count)
    }

    // Keep Pocket's currency normalization and AM/PM fallback decisions
    // intact. Only inspect a small neighbourhood of a candidate space.
    private static let spokenExpression = try? NSRegularExpression(
        pattern: #"(?i)(?:\bat\h+)?\b[0-9]{1,2}:[0-9]{2}(?:\h+[ap]\.?\h*m\b)?|(?:\bUSD\h+\$?[0-9]+|[0-9]+(?=\h))(?:\h+(?:USD|(?:US\h+)?dollars?|cents?)\b)?"#
    )

    private static func insideSpokenExpression(_ text: Substring, at index: String.Index) -> Bool {
        let left = text[..<index].suffix(24)
        let right = text[index...].prefix(24)
        guard left.contains(where: \.isNumber) || right.contains(where: \.isNumber),
              let pattern = spokenExpression else { return false }
        let sample = String(left) + right
        let cut = left.utf16.count
        return pattern.matches(in: sample, range: NSRange(location: 0, length: sample.utf16.count))
            .contains { $0.range.location < cut && NSMaxRange($0.range) > cut }
    }

    // Sentence enumeration can also return boundaries inside a single token.
    // Keep punctuation that normally needs no following space (e.g. 。) intact.
    private static func insideToken(_ text: Substring, at cut: String.Index) -> Bool {
        cut > text.startIndex && cut < text.endIndex &&
            ".!?".contains(text[text.index(before: cut)]) && !text[cut].isWhitespace
    }

    // Supertonic returns one buffer per call. Leave enough speech in the first
    // sentence to play while the next one is rendered. Never cut inside a word.
    static func openingSentences(_ text: String) -> [String]? {
        guard text.utf16.count <= 180, text.count <= 90 else { return nil }
        var cut: String.Index?
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .substringNotRequired]) {
            _, _, range, stop in
            cut = range.upperBound
            stop = true
        }
        guard let cut, cut < text.endIndex, !insideToken(text[...], at: cut) else { return nil }
        let first = text[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = text[cut...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard first.count >= 12, rest.count >= 4, rest.count <= first.count,
              let last = first.last, ".!?。！？।".contains(last) else { return nil }
        if last == ".", let word = first.split(whereSeparator: { $0.isWhitespace }).last,
           word.count <= 2 || (word.count == 3 && word.first?.isUppercase == true) ||
           word.dropLast().contains(".") || rest.first?.isLowercase == true { return nil }
        return [String(text[..<cut]), String(text[cut...])]
    }

    // Keep the ranges in the original string so that cached prefixes, punctuation and
    // whitespace survive intact. Group short greetings with the following sentence.
    static func supertonicParts(_ text: String) -> [String] {
        guard text.utf16.count > 90 else { return [text] }
        var result: [String] = []
        var start = text.startIndex
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .substringNotRequired]) {
            _, _, range, _ in
            let end = range.upperBound
            guard end < text.endIndex, !insideToken(text[...], at: end), text[end...].prefix(4).count == 4 else { return }
            let sentence = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let last = sentence.last(where: { !")]»\"'”’」』）".contains($0) }),
                  ".!?。！？؟।".contains(last) else { return }
            let minimum = "。！？".contains(last) ? 12 : 28
            guard text[start..<end].prefix(minimum).count == minimum else { return }
            if last == ".", let word = sentence.split(whereSeparator: { $0.isWhitespace }).last,
               word.count <= 2 || (word.count == 3 && word.first?.isUppercase == true) ||
               word.dropLast().contains(".") || text[end].isLowercase { return }
            result.append(String(text[start..<end]))
            start = end
        }
        result.append(String(text[start...]))
        return result
    }

    func next() async throws -> PreparedSpeech? {
        let start = ProcessInfo.processInfo.systemUptime
        while let pending = parts.last {
            try Task.checkCancellation()
            let cut = try nextBoundary(in: pending, limit: first ? 90 : 180)
            if cut < pending.endIndex {
                parts.removeLast()
                parts.append(pending[cut...])
                parts.append(pending[..<cut])
            }
            let text = pending[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { parts.removeLast(); continue }
            let pcm: SpeechPCM
            do { pcm = try await speech.synthesize(text: text) }
            catch PipelineError.tooLong {
                try Task.checkCancellation()
                let split = try TextSegments.bisect(text, preferSentences: false)
                parts.removeLast()
                parts.append(split.1[...])
                parts.append(split.0[...])
                continue
            }
            try Task.checkCancellation()
            guard (1...192_000).contains(pcm.sampleRate),
                  !pcm.samples.isEmpty, pcm.samples.count <= pcm.sampleRate * 60 else { throw PipelineError.invalidAudio }
            // Invalid samples cannot belong to a quiet run. Validate the retained
            // signal while computing loudness, off the main actor.
            let compact = try await Task.detached(priority: .userInitiated) {
                try SpeechLoudness.normalizeValidated(SpeechSilenceLimiter.compact(pcm))
            }.value
            try Task.checkCancellation()
            parts.removeLast()
            first = false
            return PreparedSpeech(text: text, pcm: compact, synthesisSeconds: ProcessInfo.processInfo.systemUptime - start,
                removedSilenceSeconds: Double(pcm.samples.count - compact.samples.count) / Double(pcm.sampleRate))
        }
        return nil
    }
}
