import Foundation

/// A local consistency check for the original and the final text. Never edits either string.
/// Only checks facts with a concrete marker; this isn't a general translation quality score.
public enum VoxReview: String, Sendable, CaseIterable {
    case figures, address, negation

    public var message: String {
        switch self {
        case .figures: return L10n.text("Проверьте числа, время, валюту и единицы измерения.")
        case .address: return L10n.text("Проверьте адрес или номер в переводе.")
        case .negation: return L10n.text("Проверьте, сохранилось ли отрицание.")
        }
    }

    private static let digits = try! NSRegularExpression(
        pattern: #"(?<!\d)(?:(?<!\p{L})[+-])?\d+(?:[ \u00a0\u202f]\d{3}(?!\d))*(?:[.,:/]\d+)*"#)
    private static let identifier = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\d])(?:\p{L}{1,2}[- ]?\d+\p{L}?|\d+[-/]?\p{L})(?![\p{L}\d])"#)
    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+(?:'[\p{L}]+)?"#)

    private static let clock = try! NSRegularExpression(
        pattern: #"(?i)(?<![\d:])(0?[1-9]|1[0-2]):([0-5]\d)\s*([ap])\.?m\.?(?!\p{L})"#)
    private static let spacedCode = try! NSRegularExpression(
        pattern: #"(?i)\b(\#(RussianSpeechText.addressPrefixes.joined(separator: "|"))|gate|room|building|terminal|flight|phòng|cổng)\s+(\p{L})\s+(\d+)\b"#)
    private static let questionEnding = try! NSRegularExpression(
        pattern: #"(?<=\p{L})\s+(?:không|chưa)(?:\s+(?:ạ|nhỉ|vậy|thế))?\s*(?=[?？])"#)
    private static let currencyTokens = try! NSRegularExpression(
        pattern: #"[$€₽₫£¥]|[\p{L}\p{M}]+"#)
    private static let currencyNames: [String: String] = [
        "$": "$", "usd": "$", "dollar": "$", "dollars": "$",
        "€": "€", "eur": "€", "euro": "€", "euros": "€",
        "₽": "₽", "rub": "₽",
        "ruble": "₽", "rubles": "₽", "rouble": "₽", "roubles": "₽",
        "₫": "₫", "vnd": "₫", "đồng": "₫",
        "£": "£", "gbp": "£", "¥": "¥"
    ]
    private static let measurement = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\d])(\d+(?:[ \u00a0\u202f]\d{3}(?!\d))*(?:[.,]\d+)*)\s*(kg|g|km|m|ml|l|\#(RussianSpeechText.unitSymbols.keys.sorted().joined(separator: "|")))(?![\p{L}\d])"#)

    // Apply edits backwards so UTF-16 offsets also work with emoji or non-Latin text.
    private static func normalized(_ text: String) -> String {
        let value = NSMutableString(string: text.precomposedStringWithCanonicalMapping)
        for match in clock.matches(in: value as String, range: NSRange(location: 0, length: value.length)).reversed() {
            guard let hour = Int(value.substring(with: match.range(at: 1))) else { continue }
            let minutes = value.substring(with: match.range(at: 2))
            let pm = value.substring(with: match.range(at: 3)).lowercased() == "p"
            value.replaceCharacters(in: match.range, with: "\(hour % 12 + (pm ? 12 : 0)):\(minutes)")
        }
        let range = NSRange(location: 0, length: value.length)
        _ = spacedCode.replaceMatches(in: value, range: range, withTemplate: "$1 $2$3")
        return value as String
    }

    private static func currencies(_ text: String) -> [String] {
        // A shared currency can be repeated after each amount in the translation.
        Set(matches(currencyTokens, in: text.lowercased()).compactMap { currencyNames[$0] ?? RussianSpeechText.currencySymbols[$0] }).sorted()
    }

    private static func measurements(_ text: String) -> [String] {
        let value = text as NSString
        return measurement.matches(in: text, range: NSRange(location: 0, length: value.length)).map {
            let unit = value.substring(with: $0.range(at: 2)).lowercased()
            let number = figures(value.substring(with: $0.range(at: 1))).joined()
            return number + (RussianSpeechText.unitSymbols[unit] ?? unit)
        }.sorted()
    }

    // Worded amounts and missing units are ambiguous. Check explicit markers on both sides.
    private static func conflict(_ a: [String], _ b: [String]) -> Bool {
        !a.isEmpty && !b.isEmpty && a != b
    }

    private static func matches(_ pattern: NSRegularExpression, in text: String) -> [String] {
        let value = text as NSString
        return pattern.matches(in: text, range: NSRange(location: 0, length: value.length))
            .map { value.substring(with: $0.range) }
    }

    private static func figures(_ text: String) -> [String] {
        matches(digits, in: text).map { token in
            var number = token.filter { !$0.isWhitespace }.replacingOccurrences(of: ",", with: ".")
            if number.contains(":") {
                return number.split(separator: ":").map { Int($0).map(String.init) ?? String($0) }.joined(separator: ":")
            }
            // Accept locally formatted thousands and decimal fractions (1,200.50 / 1 200,50).
            let parts = number.split(separator: ".")
            if parts.count > 1, parts.dropFirst().allSatisfy({ $0.count == 3 }), parts[0] != "0" {
                number = parts.joined()
            } else if parts.count > 2, parts.dropFirst().dropLast().allSatisfy({ $0.count == 3 }) {
                number = parts.dropLast().joined() + "." + String(parts.last!)
            }
            if number.contains("."), !number.contains("/"), number.split(separator: ".").count == 2 {
                while number.hasSuffix("0") { number.removeLast() }
                if number.hasSuffix(".") { number.removeLast() }
            }
            return number
        }.sorted()
    }

    private static func codes(_ text: String) -> [String] {
        // Avoid treating prepositions ("at 5", "в 5") or ordinary unit names as addresses.
        matches(identifier, in: text).filter { token in
            !token.contains(" ") && token != token.lowercased()
        }.map { $0.uppercased().filter { $0 != "-" } }
    }

    private static func differentCodes(_ a: String, _ b: String) -> Bool {
        let left = codes(a), right = codes(b)
        let input = left.map(RussianSpeechText.normalizeAddressCode).sorted()
        let output = right.map(RussianSpeechText.normalizeAddressCode).sorted()
        if input == output { return false }
        // Accept a transliterated Б as Latin B, without accepting a change from Б to В.
        return left.map(RussianSpeechText.transliteratedAddressCode).sorted() !=
            right.map(RussianSpeechText.transliteratedAddressCode).sorted()
    }

    private static func negative(_ text: String, _ language: SpeechLanguage) -> Bool? {
        let normalized = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let tokens = matches(words, in: normalized.replacingOccurrences(of: #"\bno\.?\s*(?=\d)"#,
                                                                                     with: "", options: .regularExpression))
        switch language {
        case .russian:
            return tokens.contains(where: RussianSpeechText.isNegativeWord)
        case .english:
            return tokens.contains { ["not", "no", "never", "without", "cannot", "nobody", "nothing", "don't"].contains($0) || $0.hasSuffix("n't") }
        case .lang_vi:
            // A yes/no particle may precede a polite ending or another sentence.
            // Keep any other negations in the utterance.
            let statement = questionEnding.stringByReplacingMatches(in: normalized,
                range: NSRange(normalized.startIndex..., in: normalized), withTemplate: "")
            if matches(words, in: statement).contains(where: { ["không", "chưa", "đừng", "chẳng"].contains($0) }) {
                return true
            }
            return statement == normalized ? false : nil
        default: return nil
        }
    }

    public static func check(_ original: String, translation: String, source: SpeechLanguage,
                             target: SpeechLanguage) -> [Self] {
        guard source != target, !original.isEmpty, !translation.isEmpty else { return [] }
        var result: [Self] = []
        // Compare explicit spoken clock times as times, never as decimal durations.
        let thai = source == .russian && target == .thai
        let input = normalized(thai ? VoxThaiInput.clockText(original) : original)
        let output = normalized(translation)
        if figures(input) != figures(output) || conflict(currencies(input), currencies(output))
            || conflict(measurements(input), measurements(output)) {
            result.append(.figures)
        }
        if differentCodes(input, output) { result.append(.address) }
        if let before = negative(input, source), let after = negative(output, target), before != after {
            result.append(.negation)
        }
        return result
    }
}
