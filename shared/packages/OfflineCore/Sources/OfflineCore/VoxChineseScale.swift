import Foundation

/// Compare clearly written Chinese 万/亿 amounts with Russian scale words.
/// Only restore a uniquely matched fractional coefficient and noun when the
/// model used the wrong scale. No inference input changes; ambiguous forms opt out.
enum VoxChineseScale {
    private static let chinese = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z\p{Nd}.,:/+\-−－负負])([0-9]{1,9}(?:\.[0-9]{1,4})?)([万萬亿億])(?=[元人件条條])"#)
    private static let russian = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{Nd}.,:/+\-−])([0-9]{1,9}(?:,[0-9]{1,4})?)\h+(тысяч(?:а|и)?|тыс\.?|миллион(?:а|ов)?|млн\.?|миллиард(?:а|ов)?|млрд\.?)(?![\p{L}\p{Nd}])"#)
    private static let number = try! NSRegularExpression(
        pattern: #"[+\-−]?\p{Nd}+(?:[ \u00a0\u202f]\p{Nd}{3}(?!\p{Nd}))*(?:[.,:/]\p{Nd}+)*"#)
    private static let integer = try! NSRegularExpression(
        pattern: #"^[0-9]+(?:[ \u00a0\u202f][0-9]{3})*$"#)
    private static let scaleCharacters = CharacterSet(charactersIn: "万萬亿億")

    private static let restoreChinese = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z\p{Nd}.,:/+\-−－负負])(0\.[0-9]{1,4})([万萬亿億])([元件条條]|人(?!民))"#)
    private static let restoreRussian = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{Nd}.,:/+\-−])(0,[0-9]{1,4})\h+(тысяч(?:а|и)?|тыс\.?|миллион(?:а|ов)?|млн\.?|миллиард(?:а|ов)?|млрд\.?)\h+(юаней|человек|единиц|штук|записей|сообщений|строк)(?![\p{L}\p{Nd}])"#)
    private static let otherChineseNumbers = CharacterSet(charactersIn: "一二三四五六七八九十百千万萬亿億零〇两兩负負")
    private static let sentenceSeparators = CharacterSet(charactersIn: "，,；;！？!?。.")
    private static let negativeRussian = try! NSRegularExpression(pattern: #"(?i)(?<!\p{L})(?:минус|отрицательн\p{L}*)(?!\p{L})"#)
    private static let compatibleNouns: [String: Set<String>] = [
        "元": ["юаней"], "人": ["человек"], "件": ["единиц", "штук"],
        "条": ["записей", "сообщений", "строк"], "條": ["записей", "сообщений", "строк"]
    ]

    private static func canonicalFraction(_ value: String) -> String {
        var normalized = value.replacingOccurrences(of: ",", with: ".")
        while normalized.hasSuffix("0") { normalized.removeLast() }
        return normalized
    }

    /// The output must already contain the very same coefficient and explicit compatible
    /// noun, differing only in its scale word. A short complete single-clause original,
    /// one digit token and exact integer ending zero avoid guessing and inflection changes.
    static func restore(_ answer: String, original: String, source: SpeechLanguage,
                        target: SpeechLanguage, completeInput: Bool = true) -> String {
        guard source == .chinese, target == .russian, completeInput,
              original.utf16.count <= 400, answer.utf16.count <= 1000,
              original.contains("0."), answer.contains("0,"),
              original.rangeOfCharacter(from: .newlines) == nil,
              answer.rangeOfCharacter(from: .newlines) == nil else { return answer }
        let sourceText = original as NSString, targetText = answer as NSString
        let sr = NSRange(location: 0, length: sourceText.length)
        let tr = NSRange(location: 0, length: targetText.length)
        let a = restoreChinese.matches(in: original, range: sr)
        let b = restoreRussian.matches(in: answer, range: tr)
        let an = number.matches(in: original, range: sr)
        let bn = number.matches(in: answer, range: tr)
        guard a.count == 1, b.count == 1, an.count == 1, bn.count == 1,
              an[0].range == a[0].range(at: 1), bn[0].range == b[0].range(at: 1),
              negativeRussian.firstMatch(in: answer, range: tr) == nil else { return answer }
        let before = sourceText.substring(to: a[0].range.location)
        var after = sourceText.substring(from: NSMaxRange(a[0].range)).trimmingCharacters(in: .whitespaces)
        if after.last == "。" || after.last == "." { after.removeLast() }
        let outside = before + after
        guard outside.rangeOfCharacter(from: otherChineseNumbers) == nil,
              outside.rangeOfCharacter(from: sentenceSeparators) == nil,
              outside.rangeOfCharacter(from: CharacterSet(charactersIn: "+-−－")) == nil else { return answer }
        let coefficient = sourceText.substring(with: a[0].range(at: 1))
        let targetCoefficient = targetText.substring(with: b[0].range(at: 1))
        let unit = sourceText.substring(with: a[0].range(at: 3))
        let noun = targetText.substring(with: b[0].range(at: 3)).lowercased()
        guard compatibleNouns[unit]?.contains(noun) == true,
              canonicalFraction(coefficient) == canonicalFraction(targetCoefficient) else { return answer }
        let sourceScale = sourceText.substring(with: a[0].range(at: 2))
        let targetScale = targetText.substring(with: b[0].range(at: 2)).lowercased()
        let sourceZeros = sourceScale == "万" || sourceScale == "萬" ? 4 : 8
        let targetZeros = targetScale.hasPrefix("тыс") ? 3 :
            (targetScale.hasPrefix("миллиард") || targetScale.hasPrefix("млрд") ? 9 : 6)
        guard sourceZeros != targetZeros,
              let amount = expanded(coefficient, zeros: sourceZeros),
              let value = Int(amount), value >= 100, value % 10 == 0 else { return answer }
        // Every accepted target scale differs from the exact Chinese power of ten.
        // Confirm the reviewer sees the same mismatch before rewriting this number.
        guard let values = expected(original), values == [amount],
              mismatch(values, translation: answer) == true else { return answer }
        var grouped = Array(amount)
        if grouped.count > 3 {
            for i in stride(from: grouped.count - 3, to: 0, by: -3) { grouped.insert(" ", at: i) }
        }
        let changed = NSMutableString(string: answer)
        changed.replaceCharacters(in: NSUnionRange(b[0].range(at: 1), b[0].range(at: 2)),
                                  with: String(grouped))
        let result = changed as String
        guard mismatch(values, translation: result) == false else { return answer }
        return result
    }


    private static func expanded(_ coefficient: String, zeros: Int) -> String? {
        let parts = coefficient.replacingOccurrences(of: ",", with: ".").split(separator: ".")
        guard let whole = parts.first, parts.count <= 2 else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard fraction.count <= zeros else { return nil }
        let digits = (String(whole) + fraction + String(repeating: "0", count: zeros - fraction.count)).drop(while: { $0 == "0" })
        return digits.isEmpty ? "0" : String(digits)
    }

    private static func replace(_ text: String, chineseSide: Bool) -> (String, Int)? {
        let ns = text as NSString
        let regex = chineseSide ? chinese : russian
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count <= 64 else { return nil }
        let changed = NSMutableString(string: text)
        for match in matches.reversed() {
            let coefficient = ns.substring(with: match.range(at: 1))
            let marker = ns.substring(with: match.range(at: 2)).lowercased()
            let zeros = chineseSide ? (marker == "万" || marker == "萬" ? 4 : 8) :
                (marker.hasPrefix("тыс") ? 3 : marker.hasPrefix("миллиард") || marker.hasPrefix("млрд") ? 9 : 6)
            guard let amount = expanded(coefficient, zeros: zeros) else { return nil }
            changed.replaceCharacters(in: match.range, with: amount)
        }
        return (changed as String, matches.count)
    }

    private static func figures(_ text: String) -> [String]? {
        let ns = text as NSString
        let matches = number.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty, matches.count <= 256 else { return nil }
        var values: [String] = []
        for match in matches {
            let raw = ns.substring(with: match.range)
            guard integer.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) != nil else { return nil }
            let digits = raw.filter { !$0.isWhitespace }.drop(while: { $0 == "0" })
            values.append(digits.isEmpty ? "0" : String(digits))
        }
        return values.sorted()
    }

    static func expected(_ text: String) -> [String]? {
        guard text.utf16.count <= 65_536, text.rangeOfCharacter(from: scaleCharacters) != nil,
              let (normalized, count) = replace(text, chineseSide: true), count > 0,
              normalized.rangeOfCharacter(from: scaleCharacters) == nil else { return nil }
        return figures(normalized)
    }

    static func mismatch(_ expected: [String], translation: String) -> Bool? {
        guard translation.utf16.count <= 65_536,
              let (normalized, _) = replace(translation, chineseSide: false),
              let actual = figures(normalized), actual.count == expected.count else { return nil }
        return actual != expected
    }
}
