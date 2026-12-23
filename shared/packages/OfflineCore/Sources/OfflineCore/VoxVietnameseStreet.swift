import Foundation

/// Preserve a single explicitly spelled Vietnamese street name, not infer a
/// transliteration. Require an unambiguous bounded name on both sides.
enum VoxVietnameseStreet {
    private static let word = #"(?=\p{Lu})\p{Latin}[\p{Latin}\p{M}]{1,39}"#
    private static let name = #"("# + word + #"(?:\h+"# + word + #"){1,3})"#
    private static let russianCue = #"(?i:улиц[аеуы]|улицей|ул\.)"#
    private static let vietnameseCue = #"(?i:đường)"#
    private static let sourcePattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{M}])"# + russianCue + #"\h+"# + name + #"(?=\h*(?:[,.;!?]|$))"#)
    private static let targetPattern = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{M}])"# + vietnameseCue + #"\h+"# + name + #"(?=\h*(?:[,.;!?]|$))"#)
    private static let sourceCues = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{M}])"# + russianCue + #"(?![\p{L}\p{M}])"#)
    private static let targetCues = try! NSRegularExpression(pattern: #"(?<![\p{L}\p{M}])"# + vietnameseCue + #"(?![\p{L}\p{M}])"#)
    private static let vietnameseMark = try! NSRegularExpression(pattern: #"[\u1EA0-\u1EF9ĂăĐđƠơƯư]"#)
    private static let latin = try! NSRegularExpression(pattern: #"\p{Latin}"#)

    private static func matches(_ pattern: NSRegularExpression, in text: String) -> [NSTextCheckingResult] {
        pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
    }
    private static func folded(_ word: Substring) -> String {
        String(word.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars.filter {
            !CharacterSet.nonBaseCharacters.contains($0)
        }.map(String.init).joined()).replacingOccurrences(of: "đ", with: "d")
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let lhs = Array(a), rhs = Array(b)
        var row = Array(0...rhs.count)
        for (i, c) in lhs.enumerated() {
            var next = [i + 1]
            for (j, d) in rhs.enumerated() {
                next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (c == d ? 0 : 1)))
            }
            row = next
        }
        return row.last ?? 0
    }

    static func restore(_ answer: String, original: String, source: SpeechLanguage, target: SpeechLanguage,
                        completeInput: Bool = true) -> String {
        guard source == .russian, target == .lang_vi, completeInput,
              matches(sourceCues, in: original).count == 1, matches(targetCues, in: answer).count == 1,
              let sourceMatch = matches(sourcePattern, in: original).only,
              let targetMatch = matches(targetPattern, in: answer).only,
              let sourceRange = Range(sourceMatch.range(at: 1), in: original),
              let targetRange = Range(targetMatch.range(at: 1), in: answer) else { return answer }
        let given = String(original[sourceRange])
        let generated = String(answer[targetRange])
        guard given != generated, !matches(vietnameseMark, in: given.precomposedStringWithCanonicalMapping).isEmpty,
              matches(latin, in: String(original[..<sourceRange.lowerBound]) + String(original[sourceRange.upperBound...])).isEmpty else {
            return answer
        }
        let a = given.split(whereSeparator: \.isWhitespace).map(folded)
        let b = generated.split(whereSeparator: \.isWhitespace).map(folded)
        // The leading name tokens must already agree. Do not invent a street
        // from an unrelated output or change numeric/address metadata.
        guard a.count == b.count, a.dropLast().elementsEqual(b.dropLast()),
              let lastA = a.last, let lastB = b.last,
              lastA.prefix(2) == lastB.prefix(2), distance(lastA, lastB) <= 3 else { return answer }
        var result = answer
        result.replaceSubrange(targetRange, with: given)
        return result
    }
}
private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
