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
        pattern: #"(?<!\d)(?:(?<!\p{L})[+-])?\d+(?:[ \u00a0\u202f]\d{3}(?!\d))*(?:[.,:/\u066b\u066c]\d+)*"#)
    // U+066B is explicitly decimal, U+066C explicitly thousands. Do not apply
    // the ambiguous ASCII comma/period grouping heuristic to these tokens.
    private static let nativeNumber = try! NSRegularExpression(
        pattern: #"^[+-]?(?:[0-9]{1,3}(?:\u066c[0-9]{3})+|[0-9]+)(?:\u066b[0-9]+)?$"#)
    private static let identifier = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\d])(?:\p{L}{1,2}[- ]?\d+\p{L}?|\d+[-/]?\p{L})(?![\p{L}\d])"#)
    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+(?:'[\p{L}]+)?"#)

    private static let englishPoliteRequest = try! NSRegularExpression(
        pattern: #"(?i)^\h*could\h+you\b"#)

    private static func singleQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.last == "?" && !trimmed.dropLast().contains("?") &&
            !trimmed.contains("!") && trimmed.rangeOfCharacter(from: .newlines) == nil
    }

    /// The negative particle in a matching conventional modal request is
    /// politeness rather than an instruction to negate its action. Restrict
    /// this to one unambiguous English/Russian question on both sides.
    private static func negationComparison(_ input: String, _ output: String,
                                           source: SpeechLanguage, target: SpeechLanguage) -> (String, String) {
        let forward = source == .russian && target == .english
        guard forward || (source == .english && target == .russian) else { return (input, output) }
        let russian = forward ? input : output
        let english = forward ? output : input
        guard singleQuestion(russian), singleQuestion(english),
              englishPoliteRequest.firstMatch(in: english, range: NSRange(english.startIndex..., in: english)) != nil,
              let withoutParticle = RussianSpeechText.withoutPoliteRequestParticle(russian) else { return (input, output) }
        return forward ? (withoutParticle, english) : (english, withoutParticle)
    }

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
        "₫": "₫", "vnd": "₫", "đồng": "₫", "dong": "₫", "dongs": "₫",
        "£": "£", "gbp": "£", "¥": "¥"
    ]
    private static let measurement = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\d])(\d+(?:[ \u00a0\u202f]\d{3}(?!\d))*(?:[.,\u066b\u066c]\d+)*)\s*(kg|g|km|m|ml|l|\#(RussianSpeechText.unitSymbols.keys.sorted().joined(separator: "|")))(?![\p{L}\d])"#)

    // Canonicalize only the two decimal numeral sets observed in Arabic and
    // Persian. This is review-only text, never inference input or visible output.
    private static func nativeDigits(_ text: String) -> String {
        let scalars = text.unicodeScalars
        func base(_ value: UInt32) -> UInt32? {
            if (0x0660...0x0669).contains(value) { return 0x0660 }
            if (0x06f0...0x06f9).contains(value) { return 0x06f0 }
            return nil
        }
        guard scalars.contains(where: { base($0.value) != nil }) else { return text }
        return String(String.UnicodeScalarView(scalars.map { scalar in
            guard let start = base(scalar.value) else { return scalar }
            return UnicodeScalar(0x30 + scalar.value - start)!
        }))
    }

    // Apply edits backwards so UTF-16 offsets also work with emoji or non-Latin text.
    private static func normalized(_ text: String) -> String {
        let value = NSMutableString(string: nativeDigits(text.precomposedStringWithCanonicalMapping))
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
        let lower = text.lowercased()
        // The English/Vietnamese currency name can also be an unrelated word.
        // Recognize English "dong" only following an explicit amount.
        let hasEnglishDongAmount = lower.range(of: #"\d\h+dongs?\b"#, options: .regularExpression) != nil
        return Set(matches(currencyTokens, in: lower).compactMap { token -> String? in
            if (token == "dong" || token == "dongs") && !hasEnglishDongAmount { return nil }
            return currencyNames[token] ?? RussianSpeechText.currencySymbols[token]
        }).sorted()
    }

    /// Compare a currency with its own amount, not independent sorted sets.
    /// Require >=2 different denominations and a unique adjacent numeric token
    /// for every currency. Ambiguous forms are left to the existing review.
    // ISO codes are only considered exact denominations when both sides
    // retain uppercase codes and every numeric token has a unique code.
    // Symbols such as $ and ¥ and ranges deliberately do not identify a currency.
    private static let explicitISO: Set<String> = [
        "USD","EUR","GBP","RUB","VND","THB","CAD","AUD","NZD","SGD","HKD","JPY","CNY","CHF",
        "PLN","CZK","AED","SAR","MYR","INR","PHP","SEK","NOK","KRW"
    ]
    private static func explicitCurrencyAmounts(_ text: String, isoOnly: Bool = false) -> [String]? {
        let value = text as NSString
        let range = NSRange(location: 0, length: value.length)
        let numeric = digits.matches(in: text, range: range)
        let currencies = currencyTokens.matches(in: text, range: range).compactMap { match -> (NSRange, String)? in
            let raw = value.substring(with: match.range)
            if isoOnly {
                return explicitISO.contains(raw) ? (match.range, raw) : nil
            }
            let token = raw.lowercased()
            guard let symbol = currencyNames[token] ?? RussianSpeechText.currencySymbols[token] else { return nil }
            return (match.range, symbol)
        }
        if isoOnly {
            // Do not infer denominations in mixed symbol/name/code strings.
            let hasOtherCurrency = currencyTokens.matches(in: text, range: range).contains { match in
                let raw = value.substring(with: match.range)
                if explicitISO.contains(raw) { return false }
                let token = raw.lowercased()
                return currencyNames[token] != nil || RussianSpeechText.currencySymbols[token] != nil
            }
            guard !hasOtherCurrency, numeric.count == currencies.count else { return nil }
        }
        guard numeric.count <= 256, currencies.count <= 64,
              Set(currencies.map { $0.1 }).count >= 2 else { return nil }
        var used = Set<Int>()
        var pairs: [String] = []
        for (marker, symbol) in currencies {
            let adjacent = numeric.enumerated().filter { _, amount in
                let n = amount.range
                let gap: NSRange
                if NSMaxRange(n) <= marker.location {
                    gap = NSRange(location: NSMaxRange(n), length: marker.location - NSMaxRange(n))
                } else if NSMaxRange(marker) <= n.location {
                    gap = NSRange(location: NSMaxRange(marker), length: n.location - NSMaxRange(marker))
                } else { return false }
                guard gap.length <= 8 else { return false }
                return value.substring(with: gap).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard adjacent.count == 1, let (index, amount) = adjacent.first,
                  used.insert(index).inserted,
                  let number = figures(value.substring(with: amount.range)).first,
                  number.range(of: #"^[+-]?\d+(?:\.\d+)?$"#, options: .regularExpression) != nil
            else { return nil }
            pairs.append(symbol + ":" + number)
        }
        return pairs.sorted()
    }

    private static func currencyAmountsConflict(_ a: String, _ b: String) -> Bool {
        if let left = explicitCurrencyAmounts(a, isoOnly:true), let right = explicitCurrencyAmounts(b, isoOnly:true),
           left != right { return true }
        guard let left = explicitCurrencyAmounts(a), let right = explicitCurrencyAmounts(b) else { return false }
        return left != right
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
            if token.contains("\u{066b}") || token.contains("\u{066c}") {
                // Only well-formed explicit separators are converted. Malformed
                // or mixed-format strings remain distinct rather than guessed.
                guard nativeNumber.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)) != nil else { return token }
                number = token.replacingOccurrences(of: "\u{066c}", with: "")
                    .replacingOccurrences(of: "\u{066b}", with: ".")
                if number.contains(".") {
                    while number.hasSuffix("0") { number.removeLast() }
                    if number.hasSuffix(".") { number.removeLast() }
                }
                return number
            }
            if number.contains(":") {
                return number.split(separator: ":").map { Int($0).map(String.init) ?? String($0) }.joined(separator: ":")
            }
            // Accept locally formatted thousands and decimal fractions (1,200.50 / 1 200,50).
            let parts = number.split(separator: ".")
            let leadingDigits = parts.first?.drop(while: { $0 == "+" || $0 == "-" }) ?? ""
            let separators = Set(token.filter { $0 == "." || $0 == "," })
            // A thousands group must start with 1–3 nonzero-leading digits
            // and use one separator consistently. Otherwise e.g. 1234.567,
            // 1,234.567, or -0.125 must not become an integer.
            if parts.count > 1, separators.count == 1,
               (1...3).contains(leadingDigits.count), leadingDigits.first != "0",
               parts.dropFirst().allSatisfy({ $0.count == 3 }) {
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

    /// Keep a full local review for long documents, without occupying the UI
    /// actor during regex/token analysis. Short utterances avoid task overhead.
    @MainActor public static func checkResponsive(_ original: String, translation: String,
                                                  source: SpeechLanguage, target: SpeechLanguage) async throws -> [Self] {
        try Task.checkCancellation()
        guard original.utf16.count + translation.utf16.count >= 4096 else {
            return check(original, translation: translation, source: source, target: target)
        }
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let findings = check(original, translation: translation, source: source, target: target)
            try Task.checkCancellation()
            return findings
        }
        return try await withTaskCancellationHandler(operation: {
            let findings = try await worker.value
            try Task.checkCancellation()
            return findings
        }, onCancel: { worker.cancel() })
    }

    public static func check(_ original: String, translation: String, source: SpeechLanguage,
                             target: SpeechLanguage) -> [Self] {
        guard source != target, !original.isEmpty, !translation.isEmpty else { return [] }
        var result: [Self] = []
        // Compare explicit spoken clock times as times, never as decimal durations.
        let thai = source == .russian && target == .thai
        let clockInput = thai ? VoxThaiInput.clockText(original) : VoxSpokenClock.review(original, language: source, partner: target)
        let clockOutput = VoxSpokenClock.review(translation, language: target, partner: source)
        let wordInput = normalized(VoxSpokenAmount.review(clockInput, language: source, partner: target))
        let wordOutput = normalized(VoxSpokenAmount.review(clockOutput, language: target, partner: source))
        // A canonical worded number may be unsupported on only one side (e.g.
        // an inflected Russian numeral or "a hundred"). Don't introduce a
        // new warning just because the parser found more tokens on one side.
        let comparableWords = figures(wordInput).count == figures(wordOutput).count
        let input = comparableWords ? wordInput : normalized(clockInput)
        let output = comparableWords ? wordOutput : normalized(clockOutput)
        let chineseScaleMismatch = source == .chinese && target == .russian
            ? VoxChineseScale.expected(original).flatMap { VoxChineseScale.mismatch($0, translation: translation) } : nil
        let exactCountMismatch = VoxExactCount.mismatch(original, translation: translation, source: source, target: target)
        if (chineseScaleMismatch ?? exactCountMismatch ?? (figures(input) != figures(output))) || conflict(currencies(input), currencies(output))
            || conflict(measurements(input), measurements(output)) || currencyAmountsConflict(input, output) {
            result.append(.figures)
        }
        if differentCodes(input, output) { result.append(.address) }
        let lexical = VoxLexicalReview.compare(input, output, source: source, target: target, negative: negative)
        let (negationInput, negationOutput) = negationComparison(lexical.0, lexical.1, source: source, target: target)
        let negativeChanged: Bool
        if let before = negative(negationInput, source), let after = negative(negationOutput, target) {
            negativeChanged = before != after
        } else { negativeChanged = false }
        if lexical.2 || negativeChanged { result.append(.negation) }
        return result
    }
}
