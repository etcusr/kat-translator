import Foundation

/// Source hard line breaks (including blank lines) are structure, not model tokens.
/// Keep a complete paragraph as the smallest independent request.
public struct ParagraphTranslation: Sendable {
    public let parts: [String]
    public let separators: [String]
    /// Counts explicit nonempty hard lines, exactly as the paragraph plan does.
    /// A flat source is one paragraph; no inferred boundaries are introduced.
    public static func nonemptyLineCount(in text: String) -> Int {
        text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    public init?(_ text: String) {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var parts: [String] = [], separators: [String] = []
        var breaks = 0
        for line in lines {
            let value = String(line).trimmingCharacters(in: .whitespaces)
            if value.isEmpty {
                if !parts.isEmpty { breaks += 1 }
                continue
            }
            if !parts.isEmpty { separators.append(String(repeating: "\n", count: max(1, breaks + 1))) }
            parts.append(value)
            breaks = 0
        }
        guard parts.count > 1 else { return nil }
        self.parts = parts; self.separators = separators
    }

    /// May also join a completed prefix during streaming.
    public func join(_ translations: [String]) -> String {
        precondition(translations.count <= parts.count)
        return translations.enumerated().map { index, text in
            (index == 0 ? "" : separators[index - 1]) + text.trimmingCharacters(in: .whitespacesAndNewlines)
        }.joined()
    }

    // Keep the entire model output verbatim except for separators. Foundation
    // sentence ranges know decimals and abbreviations and work with CJK too.
    private static func sentences(_ text: String) -> [String] {
        var result: [String] = [], start = text.startIndex
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
            guard range.upperBound > start else { return }
            result.append(String(text[start..<range.upperBound]))
            start = range.upperBound
        }
        if start < text.endIndex {
            if result.isEmpty { result.append(String(text[start...])) }
            else { result[result.count - 1] += String(text[start...]) }
        }
        return result.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // Numbers and isolated Latin identifiers can act as invariant anchors.
    // Only use values that occur once on both sides; do not assume spellings
    // or translated names have to survive byte for byte.
    private static let markerPattern = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}])[A-Z]{1,6}[0-9]*(?![\p{L}\p{N}])|(?<![0-9])[0-9]+(?:[.,][0-9]+)?(?![0-9])"#)
    private func markersMatch(_ groups: [String]) -> Bool {
        guard let pattern = Self.markerPattern else { return true }
        func positions(_ texts: [String]) -> [String: [Int]] {
            var result: [String: [Int]] = [:]
            for (index, text) in texts.enumerated() {
                for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    if let range = Range(match.range, in: text) {
                        result[String(text[range]), default: []].append(index)
                    }
                }
            }
            return result
        }
        let source = positions(parts), target = positions(groups)
        for (marker, location) in source where location.count == 1 {
            if let other = target[marker], other.count == 1, other[0] != location[0] { return false }
        }
        return true
    }

    /// Equal total sentence counts may hide a merge in one paragraph and split
    /// in another. Reject a count-based boundary if a feasible adjacent boundary
    /// is materially closer to the source paragraph's cumulative length.
    private func boundariesPlausible(counts: [Int], targets: [String]) -> Bool {
        let sourceTotal = parts.reduce(0) { $0 + $1.count }
        var offsets = [0]
        for target in targets { offsets.append(offsets.last! + target.count) }
        guard sourceTotal > 0, let targetTotal = offsets.last, targetTotal > 0 else { return false }
        var sourcePrefix = 0, boundary = 0
        for index in 0..<parts.count-1 {
            sourcePrefix += parts[index].count
            boundary += counts[index]
            let expected = Double(sourcePrefix) / Double(sourceTotal)
            func error(_ i: Int) -> Double { abs(Double(offsets[i]) / Double(targetTotal) - expected) }
            let margin = max(0.005, 0.15 * Double(min(parts[index].count, parts[index+1].count)) / Double(sourceTotal))
            let current = error(boundary)
            if counts[index] > 1, current - error(boundary-1) > margin { return false }
            if counts[index+1] > 1, current - error(boundary+1) > margin { return false }
        }
        return true
    }

    /// Repeated, numbered headings are explicit boundaries even when the
    /// translated text has mixed newlines or a heading in the same line.
    /// Require every heading once, in source order, with the same literal
    /// label within each language and a preceding sentence ending. Do not guess
    /// structure from ordinary numbers in prose or change any translated words.
    private func numberedHeadingGroups(_ whole: String) -> [String]? {
        guard (3...64).contains(parts.count),
              let heading = try? NSRegularExpression(pattern: #"^([\p{L}\p{M}][\p{L}\p{M} \t]{0,40})[ \t]+([0-9]{2,12})[ \t]*[.。:：)](?![0-9])"#) else { return nil }
        func prefix(_ value: String) -> (String, String, String.Index)? {
            guard let m = heading.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let label = Range(m.range(at: 1), in: value), let number = Range(m.range(at: 2), in: value),
                  let all = Range(m.range, in: value) else { return nil }
            return (String(value[label]).trimmingCharacters(in: .whitespaces), String(value[number]), all.upperBound)
        }
        let source = parts.compactMap(prefix)
        guard source.count == parts.count, let first = source.first,
              source.allSatisfy({ $0.0 == first.0 }),
              zip(parts, source).allSatisfy({ !$0.0[$0.1.2...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        let ids = source.map { $0.1 }
        guard Set(ids).count == ids.count else { return nil }
        let original = parts.joined(separator: "\n")
        let target = whole.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let translated = prefix(target), translated.1 == ids[0] else { return nil }
        var starts: [String.Index] = [], ends: [String.Index] = []
        let label = NSRegularExpression.escapedPattern(for: translated.0)
        for id in ids {
            let number = NSRegularExpression.escapedPattern(for: id)
            guard let token = try? NSRegularExpression(pattern: #"(?<!\p{N})"# + number + #"(?!\p{N})"#),
                  token.numberOfMatches(in: original, range: NSRange(original.startIndex..., in: original)) == 1,
                  token.numberOfMatches(in: target, range: NSRange(target.startIndex..., in: target)) == 1,
                  let pattern = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{M}\p{N}])"# + label + #"[ \t]+"# + number + #"[ \t]*[.。:：)](?![0-9])"#),
                  let match = pattern.firstMatch(in: target, range: NSRange(target.startIndex..., in: target)),
                  let range = Range(match.range, in: target) else { return nil }
            if let last = ends.last {
                guard range.lowerBound > last,
                      let before = target[..<range.lowerBound].last(where: {!$0.isWhitespace}),
                      ".!?。！？".contains(before) else { return nil }
            } else if range.lowerBound != target.startIndex { return nil }
            starts.append(range.lowerBound); ends.append(range.upperBound)
        }
        var groups: [String] = []
        for i in starts.indices {
            let end = i+1 < starts.count ? starts[i+1] : target.endIndex
            guard ends[i] < end,
                  !target[ends[i]..<end].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            groups.append(String(target[starts[i]..<end]))
        }
        let sourceTotal = parts.reduce(0) { $0+$1.count }, targetTotal = target.count
        guard zip(parts,groups).allSatisfy({ a,b in
            let ratio = (Double(b.trimmingCharacters(in: .whitespacesAndNewlines).count)/Double(targetTotal)) /
                        (Double(a.count)/Double(sourceTotal))
            return (0.25...4.0).contains(ratio)
        }), markersMatch(groups) else { return nil }
        return groups
    }

    /// The common case needs only one inference. Never independently translate
    /// adjacent sentences when the contextual output can be placed in order.
    public func contextual(_ whole: String) -> String? {
        if let formatted = Self(whole), formatted.parts.count == parts.count {
            return markersMatch(formatted.parts) ? join(formatted.parts) : numberedHeadingGroups(whole).map(join)
        }
        if let groups = numberedHeadingGroups(whole) { return join(groups) }
        let counts = parts.map { max(1, Self.sentences($0).count) }
        let targets = Self.sentences(whole)
        guard targets.count == counts.reduce(0, +), boundariesPlausible(counts: counts, targets: targets) else { return nil }
        var offset = 0, grouped: [String] = []
        for count in counts {
            grouped.append(targets[offset..<offset+count].joined())
            offset += count
        }
        // Avoid assigning a very short heading to a long paragraph (or vice
        // versa) when the model happened to merge and split different sentences.
        let sourceTotal = max(1, parts.reduce(0) { $0 + $1.count })
        let targetTotal = max(1, whole.count)
        guard zip(parts, grouped).allSatisfy({ item, output in
            let expected = Double(item.count) / Double(sourceTotal)
            let actual = Double(output.trimmingCharacters(in: .whitespacesAndNewlines).count) / Double(targetTotal)
            return expected > 0 && actual / expected >= 0.25 && actual / expected <= 4
        }) else { return nil }
        return markersMatch(grouped) ? join(grouped) : nil
    }

    /// When sentence counts differ, use the independent translations only as
    /// anchors for partitioning the intact contextual output. Never drop words.
    public func align(_ whole: String, anchors: [String]) -> String? {
        let sentences = Self.sentences(whole)
        guard anchors.count == parts.count, parts.count <= 64,
              sentences.count >= parts.count, sentences.count <= 128 else { return nil }
        func grams(_ value: String) -> Set<String> {
            let chars = Array(value.lowercased().filter { $0.isLetter || $0.isNumber })
            guard chars.count >= 3 else { return chars.isEmpty ? [] : [String(chars)] }
            return Set((0...chars.count-3).map { String(chars[$0...$0+2]) })
        }
        let fingerprints = anchors.map(grams)
        struct Candidate { let score: Double; let texts: [String] }
        var states: [Int:Candidate] = [0: .init(score: 0, texts: [])]
        for (index, anchor) in fingerprints.enumerated() {
            let count = max(1, Self.sentences(parts[index]).count)
            var next: [Int:Candidate] = [:]
            for (begin, prior) in states {
                let maximum = min(sentences.count - (parts.count - index - 1), begin + max(6, count + 3))
                guard maximum > begin else { continue }
                var group = ""
                for end in (begin+1)...maximum {
                    group += sentences[end-1]
                    let other = grams(group)
                    let denominator = anchor.count + other.count
                    guard denominator > 0 else { continue }
                    let similarity = 2 * Double(anchor.intersection(other).count) / Double(denominator)
                    guard similarity >= 0.35 else { continue }
                    let score = prior.score + similarity
                    if score > (next[end]?.score ?? -1) {
                        next[end] = .init(score: score, texts: prior.texts + [group])
                    }
                }
            }
            states = next
            if states.isEmpty { return nil }
        }
        guard let best = states[sentences.count], markersMatch(best.texts) else { return nil }
        return join(best.texts)
    }

    /// Accept an ordered structured answer, or a single already-formatted answer
    /// with exactly the original number of nonempty paragraphs.
    func restore(_ translations: [String]) throws -> String {
        if translations.count == parts.count { return join(translations) }
        if translations.count == 1, let formatted = Self(translations[0]), formatted.parts.count == parts.count {
            return join(formatted.parts)
        }
        throw PlanFailure.invalid
    }
}

public extension TranslationBackend {
    func translateParagraphs(text: String, source: SpeechLanguage, target: SpeechLanguage, provisional: Bool = false,
                             progress: @escaping @Sendable (TranslationProgress) -> Void,
                             partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        guard let plan = ParagraphTranslation(text) else {
            if provisional { return try await translateProvisional(text: text, source: source, target: target, progress: progress, partial: partial) }
            return try await translate(text: text, source: source, target: target, progress: progress, partial: partial)
        }
        // Whole-document inference first: the model sees antecedents and
        // context. Only repeat per paragraph if structure cannot be recovered.
        let totalCharacters = text.count
        let wholeProgress: @Sendable (TranslationProgress) -> Void = { update in
            progress(.init(completedCharacters: min(totalCharacters / 2, update.completedCharacters / 2),
                totalCharacters: totalCharacters, completedParts: 0, totalParts: plan.parts.count, revision: 0))
        }
        let whole: TranslationResult
        if provisional {
            whole = try await translateProvisional(text: text, source: source, target: target, progress: wholeProgress, partial: partial)
        } else {
            whole = try await translate(text: text, source: source, target: target, progress: wholeProgress, partial: { _ in })
        }
        try Task.checkCancellation()
        guard !whole.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PipelineError.inference }
        if let restored = plan.contextual(whole.text) {
            progress(.init(completedCharacters: totalCharacters, totalCharacters: totalCharacters,
                completedParts: plan.parts.count, totalParts: plan.parts.count, revision: 0))
            partial(restored)
            return .init(text: restored, firstTokenSeconds: whole.firstTokenSeconds,
                         processingSeconds: whole.processingSeconds, fragments: whole.fragments)
        }
        // Fallback paragraphs have no cross-paragraph context. Reuse an
        // exact repeat within this request only, preserving every separator.
        var results: [String] = []
        results.reserveCapacity(plan.parts.count)
        var translated: [String: Int] = [:]
        var elapsed = whole.processingSeconds, fragments = whole.fragments, characters = 0
        for (index, part) in plan.parts.enumerated() {
            try Task.checkCancellation()
            if let previous = translated[part], part.utf8.elementsEqual(plan.parts[previous].utf8) {
                results.append(results[previous])
            } else {
                let result = try await translate(text: part, source: source, target: target, progress: { _ in }, partial: { _ in })
                try Task.checkCancellation()
                guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PipelineError.inference }
                translated[part] = index
                results.append(result.text)
                elapsed += result.processingSeconds
                fragments += result.fragments
            }
            characters += part.count
            progress(.init(completedCharacters: index == plan.parts.count - 1 ? totalCharacters : totalCharacters / 2 + characters / 2,
                totalCharacters: totalCharacters, completedParts: index + 1, totalParts: plan.parts.count, revision: 0))
        }
        let restored = plan.align(whole.text, anchors: results) ?? plan.join(results)
        partial(restored)
        return .init(text: restored, firstTokenSeconds: whole.firstTokenSeconds, processingSeconds: elapsed, fragments: fragments)
    }
}
