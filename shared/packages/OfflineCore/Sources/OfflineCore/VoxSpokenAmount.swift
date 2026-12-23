import Foundation

/// Review-only normalization of canonical spelled cardinal amounts followed by
/// explicit supported units. ICU's parser is deliberately verified by spelling
/// its result back: some ambiguous inputs ("one two") are otherwise accepted.
enum VoxSpokenAmount {
    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+"#)
    private static let units: [SpeechLanguage: NSRegularExpression] = [
        .english: try! NSRegularExpression(pattern: #"(?i)(?<!\p{L})(?:dollars?|euros?|rubles?|roubles?|dongs?|kilograms?|kilos?|tickets?|bottles?|box(?:es)?|applications?|points?)(?!\p{L})"#),
        .russian: try! NSRegularExpression(pattern: #"(?i)(?<!\p{L})(?:доллар(?:а|ов)?|евро|рубл(?:ь|я|ей)|донг(?:а|ов)?|килограмм(?:а|ов)?|билет(?:а|ов)?|бутыл(?:ка|ки|ок)|короб(?:ка|ки|ок)|заяв(?:ка|ки|ок)|балл(?:а|ов)?)(?!\p{L})"#)
    ]

    private static func formatter(_ language: SpeechLanguage) -> NumberFormatter {
        let f = NumberFormatter()
        f.locale = Locale(identifier: language == .english ? "en_US" : "ru_RU")
        f.numberStyle = .spellOut
        f.isLenient = false
        return f
    }

    private static func vocabulary(_ language: SpeechLanguage) -> Set<String> {
        let f = formatter(language)
        let seeds = Array(0...19) + Array(stride(from: 20, through: 90, by: 10)) +
            Array(stride(from: 100, through: 900, by: 100)) + [1000, 2000, 5000, 1000000]
        var result = Set<String>()
        for n in seeds {
            guard let word = f.string(from: NSNumber(value: n)) else { continue }
            let ns = word as NSString
            for match in words.matches(in: word, range: NSRange(word.startIndex..., in: word)) {
                result.insert(ns.substring(with: match.range).lowercased())
            }
        }
        // Keep connectors and negatives in the maximal run so a smaller positive
        // suffix of an ambiguous/negative expression cannot be accepted.
        result.formUnion(language == .english ? ["and", "negative", "minus"] : ["минус"])
        return result
    }

    private static let englishWords = vocabulary(.english)
    private static let russianWords = vocabulary(.russian)

    private static func canonical(_ text: String, language: SpeechLanguage) -> String {
        let ns = text.lowercased() as NSString
        return words.matches(in: ns as String, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
            .filter { language != .english || $0 != "and" }.joined(separator: " ")
    }

    static func review(_ text: String, language: SpeechLanguage, partner: SpeechLanguage) -> String {
        guard (language == .english && partner == .russian) || (language == .russian && partner == .english),
              let units = units[language] else { return text }
        let ns = text as NSString
        let matches = units.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty, matches.count <= 64 else { return text }
        let vocab = language == .english ? englishWords : russianWords
        let f = formatter(language)
        let changed = NSMutableString(string: text)
        for unit in matches.reversed() {
            let from = max(0, unit.range.location - 160)
            let prefix = NSRange(location: from, length: unit.range.location - from)
            let tokens = words.matches(in: text, range: prefix)
            var cursor = unit.range.location, start = cursor, count = 0, invalid = false
            for token in tokens.reversed() {
                let end = NSMaxRange(token.range)
                let gap = ns.substring(with: NSRange(location: end, length: cursor - end))
                let word = ns.substring(with: token.range).lowercased()
                guard vocab.contains(word), gap.unicodeScalars.allSatisfy({
                    CharacterSet.whitespaces.contains($0) || "-‐‑".unicodeScalars.contains($0)
                }) else { break }
                cursor = token.range.location
                start = cursor
                count += 1
                if count > 10 { invalid = true; break }
            }
            guard count > 0, !invalid, start > from || from == 0 else { continue }
            // A conjunction after a previous explicit unit joins amounts, not
            // the next cardinal ("twelve dollars and twenty euros").
            if language == .english, let first = tokens.first(where: { $0.range.location == start }),
               ns.substring(with: first.range).lowercased() == "and",
               let previous = tokens.last(where: { NSMaxRange($0.range) <= start }),
               units.firstMatch(in: ns.substring(with: previous.range), range: NSRange(location: 0, length: previous.range.length)) != nil,
               let next = tokens.first(where: { $0.range.location > start }) {
                start = next.range.location
            }
            let amountRange = NSRange(location: start, length: unit.range.location - start)
            let original = ns.substring(with: amountRange).trimmingCharacters(in: .whitespaces)
            // In Russian a leading singular "тысяча" can omit "одна".
            // Normalize only this exact leading word, then require the same
            // complete canonical roundtrip as every other cardinal.
            let initial = original.lowercased()
            let parseText = language == .russian && (initial == "тысяча" || initial.hasPrefix("тысяча "))
                ? "одна " + original : original
            guard let number = f.number(from: parseText), number.intValue >= 1, number.intValue <= 9_999_999,
                  Double(number.intValue) == number.doubleValue, let spoken = f.string(from: number),
                  canonical(parseText, language: language) == canonical(spoken, language: language)
            else { continue }
            changed.replaceCharacters(in: amountRange, with: "\(number.intValue) ")
        }
        return changed as String
    }
}
