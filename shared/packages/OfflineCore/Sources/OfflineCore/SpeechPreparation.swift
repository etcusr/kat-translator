import Foundation
struct PreparedSpeech: Sendable {
    let text: String
    let pcm: SpeechPCM
    let synthesisSeconds: Double
    let removedSilenceSeconds: Double
}
@MainActor final class SpeechPreparation {
    private var parts: [String]
    private var index = 0
    private let speech: any SpeechSynthesisBackend
    private let preferSentences: Bool
    init(text: String, speech: any SpeechSynthesisBackend, startWithSentence: Bool = false) throws {
        self.speech = speech
        self.preferSentences = !startWithSentence
        if startWithSentence, let opening = Self.openingSentences(text) {
            parts = opening
            return
        }
        let sentences = startWithSentence ? Self.supertonicParts(text) : [text]
        parts = try sentences.flatMap { try TextSegments.split($0, preferSentences: !startWithSentence) { $0.count <= 180 } }
        if let first = parts.first, first.count > 90 {
            parts.replaceSubrange(0...0, with: try TextSegments.split(first, preferSentences: preferSentences) { $0.count <= 90 })
        }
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
        guard let cut, cut < text.endIndex else { return nil }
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
            guard end < text.endIndex, text[end...].prefix(4).count == 4 else { return }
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
        while index < parts.count {
            try Task.checkCancellation()
            let text = parts[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { index += 1; continue }
            let pcm: SpeechPCM
            do { pcm = try await speech.synthesize(text: text) }
            catch PipelineError.tooLong {
                let split = try TextSegments.bisect(parts[index], preferSentences: preferSentences); parts.replaceSubrange(index...index, with: [split.0, split.1]); continue
            }
            try Task.checkCancellation()
            guard pcm.sampleRate > 0, pcm.sampleRate <= Int.max / 80, !pcm.samples.isEmpty,
                  pcm.samples.count <= pcm.sampleRate * 60 else { throw PipelineError.invalidAudio }
            // Scan the full fragment off MainActor, including samples inside pauses.
            let compact = try await Task.detached(priority: .userInitiated) {
                guard pcm.samples.allSatisfy(\.isFinite) else { throw PipelineError.invalidAudio }
                return SpeechLoudness.normalize(SpeechSilenceLimiter.compact(pcm))
            }.value
            try Task.checkCancellation()
            index += 1
            return PreparedSpeech(text: text, pcm: compact, synthesisSeconds: ProcessInfo.processInfo.systemUptime - start,
                removedSilenceSeconds: Double(pcm.samples.count - compact.samples.count) / Double(pcm.sampleRate))
        }
        return nil
    }
}
