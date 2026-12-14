import Foundation

/// A narrow experiment for long EN → RU file transcripts. Only admit complete,
/// highly repetitive, number-rich records. Only reuse byte-identical inputs within one file.
enum FileRecordPlan {
    private static let stops = Set(".!?")
    private static let quotes = Set("\"“”«»‘")

    static func split(_ text: String) -> [String]? {
        // Bound the scan on the pipeline actor and leave larger inputs to the backend.
        guard (800...65_536).contains(text.utf8.count),
              let first = text.first, first.isLetter,
              let last = text.last, stops.contains(last),
              !text.contains(where: quotes.contains) else { return nil }

        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count >= 140 else { return nil }
        let opening = words.prefix(4)
        var starts = [0]
        for i in words.indices.dropFirst() {
            guard let end = words[i - 1].last, stops.contains(end),
                  words[i...].starts(with: opening) else { continue }
            guard starts.count < 32 else { return nil }
            starts.append(i)
        }
        guard starts.count >= 4 else { return nil }

        var pieces: [String] = []
        var reference: Set<String>?
        let ending = words.suffix(4)
        for (start, end) in zip(starts, starts.dropFirst() + [words.count]) {
            let slice = words[start..<end]
            guard (30...160).contains(slice.count),
                  slice.suffix(4).elementsEqual(ending), hasNumberedFields(slice) else { return nil }
            let upper = end == words.count ? text.endIndex : words[end].startIndex
            let piece = text[words[start].startIndex..<upper]
            // Matching boilerplate at the edges alone also occurs in connected prose.
            // Compare adjacent words inside each record, ignoring variable numbers.
            let lower = piece.lowercased()
            guard !lower.contains("the previous "), !lower.contains("the prior "),
                  !lower.contains("as mentioned "), !lower.contains("as before") else { return nil }
            let body = lower.split { !$0.isLetter }.dropFirst(4).dropLast(6)
            let pairs = Set(zip(body, body.dropFirst()).map { String($0) + " " + $1 })
            guard pairs.count >= 15 else { return nil }
            if let reference {
                let shared = pairs.intersection(reference).count
                guard shared * 5 >= 3 * max(pairs.count, reference.count),
                      shared * 3 >= 2 * min(pairs.count, reference.count) else { return nil }
            } else {
                reference = pairs
            }
            // Keep the original separator for character progress and TranslationJoiner.
            pieces.append(String(piece))
        }
        return pieces
    }

    /// Prefer complete records. Only split a recurring form when exact repeats
    /// remove at least a quarter of the unique input and bound extra dispatches.
    static func translationUnits(for records: [String]) -> [[String]] {
        let whole = records.map { [$0] }
        let fields = records.map(numberedFields)
        guard fields.allSatisfy({ (3...12).contains($0.count) }),
              fields.filter({ $0.count >= 4 }).count * 2 > records.count else { return whole }

        let originals = Set(records.map(key))
        let distinct = Set(fields.joined().map(key))
        guard distinct.count <= 3 * originals.count,
              distinct.reduce(0, { $0 + $1.count }) * 4 <= originals.reduce(0, { $0 + $1.count }) * 3 else {
            return whole
        }
        return fields
    }

    /// Data equality deliberately keeps case, punctuation, digit order and
    /// Unicode encodings distinct. Ignore only the separator outside the input.
    static func key(_ part: String) -> Data {
        Data(part.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
    }

    private static let abbreviations: Set<String> = [
        "mr", "mrs", "dr", "ms", "prof", "st", "jr", "nr", "no", "vs", "etc"
    ]
    private static let continuations: Set<String> = [
        "it", "but", "and", "so", "however", "or", "they", "she", "he", "this", "therefore",
        "his", "her", "its", "their", "then", "these", "those", "we", "instead", "if", "because", "that"
    ]

    private static func numberedFields(_ record: String) -> [String] {
        let words = record.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return [record] }
        var starts = [record.startIndex]
        var start = 0
        for i in words.indices.dropFirst() {
            let previous = words[i - 1]
            guard i - start >= 4, let last = previous.last, stops.contains(last),
                  previous.count > 2, !abbreviations.contains(previous.dropLast().lowercased()),
                  let next = words[i].first, next.isASCII, next.isUppercase,
                  !continuations.contains(words[i].lowercased()) else { continue }
            starts.append(words[i].startIndex)
            start = i
        }
        var fields: [String] = []
        for (lower, upper) in zip(starts, starts.dropFirst() + [record.endIndex]) {
            let sentence = record[lower..<upper]
            // Keep trailing instructions with the field that gives them context.
            if !fields.isEmpty && !sentence.contains(where: \.isNumber) {
                fields[fields.count - 1].append(contentsOf: sentence)
            } else {
                fields.append(String(sentence))
            }
        }
        return fields
    }

    // One introductory timestamp or address in a recurring narrative is insufficient.
    private static func hasNumberedFields(_ words: ArraySlice<Substring>) -> Bool {
        var sentences = 0, withNumbers = 0, numericWords = 0
        var numbered = false
        for word in words {
            if word.contains(where: \.isNumber) {
                numericWords += 1
                numbered = true
            }
            if word.last.map(stops.contains) == true {
                sentences += 1
                if numbered { withNumbers += 1 }
                numbered = false
            }
        }
        return sentences >= 3 && withNumbers >= 2 && numericWords >= 3
    }
}


/// Text-free diagnostics for review. A mismatch is not proof of an error:
/// the model can legitimately spell out a number or reformat a date.
struct FileRecordReview {
    private static let months: [String: String] = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        let english = calendar.monthSymbols.map { $0.lowercased() }
        calendar.locale = Locale(identifier: "ru_RU")
        return Dictionary(uniqueKeysWithValues: zip(english, calendar.monthSymbols))
    }()

    private(set) var numberWarnings = 0
    private(set) var dateWarnings = 0

    // Preserve the order of digits within amounts and clock times, but allow
    // punctuation changes and reordering of whole numbers in the translation.
    private static func numbers(_ text: String) -> [String] {
        text.matches(of: #/[0-9]+(?:[.,:][0-9]+)*/#).map { match in
            String(match.output).replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: ":", with: ".")
        }.sorted()
    }

    mutating func inspect(source: String, translation: String) {
        if Self.numbers(source) != Self.numbers(translation) { numberWarnings += 1 }

        // Check a conservative subset of EN month-day-year forms. Flag written
        // years for review rather than guessing a year or rewriting the output.
        let words = source.lowercased().split { !$0.isLetter && !$0.isNumber }
        let target = translation.lowercased().split { !$0.isLetter && !$0.isNumber }
        for i in words.indices where i + 2 < words.count {
            guard let month = Self.months[String(words[i])] else { continue }
            let day = words[i + 1].prefix(while: \.isNumber)
            let year = words[i + 2]
            let writtenDay = words[i + 1].hasSuffix("th") || ["first", "second", "third"].contains(words[i + 1])
            guard (1...31).contains(Int(day) ?? 0) || writtenDay,
                  year == "twenty" || (year.count == 4 && year.allSatisfy(\.isNumber)) else { continue }
            guard !day.isEmpty, year.count == 4, year.allSatisfy(\.isNumber),
                  target.indices.contains(where: { j in
                      j > 0 && j + 1 < target.count && target[j] == month &&
                      target[j - 1] == day && target[j + 1] == year
                  }) else {
                dateWarnings += 1
                break
            }
        }
    }
}
