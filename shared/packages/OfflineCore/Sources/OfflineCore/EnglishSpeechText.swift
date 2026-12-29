import Foundation

/// Narrow preparation for an English synthesis-only working copy.
/// nil requires the existing speech backend with the original input.
/// This is not a general inverse text normalization system.
public enum EnglishSpeechText {
    public static func prepareForPocket(_ original: String) -> String? {
        guard !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              original.utf16.count <= 4096,
              !original.unicodeScalars.contains(where: { $0.value < 32 && $0.value != 9 }),
              excludes(literalText, in: original),
              excludes(otherCurrency, in: original),
              !original.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) && $0.value > 0x024F })
        else { return nil }

        // Physical Pocket 2M testing lost a standalone valve label. Never
        // ask the small voice to pronounce isolated technical letters. The
        // broad uppercase check also conservatively excludes initial "A".
        guard excludes(technicalLabels, in: original)
        else { return nil }

        let text: String
        if original.utf8.contains(where: { (48...57).contains($0) }) {
            // Do not split a spaced amount into independent currency values.
            guard excludes(groupedDigits, in: original),
                  let expanded = expandNumbers(original) else { return nil }
            text = expanded
        } else {
            text = original
        }

        // Never send a partially normalized identifier/number to the small
        // model. Preserve the entire original fragment for fallback.
        guard !text.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }),
              excludes(unexpandedSymbols, in: text),
              text.utf16.count <= 8192 else { return nil }
        return text
    }

    private static func excludes(_ pattern: NSRegularExpression?, in text: String) -> Bool {
        guard let pattern else { return false }
        return pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
    }

    private static let literalText = try? NSRegularExpression(pattern: #"[\"“”«»\x60\\@#]|://|(?i:\bwww\.)|(?:^|\s)['‘]"#)
    private static let otherCurrency = try? NSRegularExpression(pattern: #"(?i)\b(?:CAD|AUD|NZD|HKD|SGD|EUR|GBP|JPY|CHF)\s+\$"#)
    private static let technicalLabels = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_])[A-HJ-Z](?![\p{L}\p{N}_])|(?i:\b(?:valve|pump|part|room|unit|model|port|section|type|terminal|channel|group|phase|label)\s+[a-z]\b)"#)
    private static let unexpandedSymbols = try? NSRegularExpression(pattern: #"[$+\u2212\u00b1%]|(?<![\p{L}])-(?![\p{L}])|(?i:\b(?:CAD|AUD|NZD|HKD|SGD|EUR|GBP|JPY|CHF)\b)"#)
    private static let datesPattern = try? NSRegularExpression(pattern: #"(?i)(?<![\p{L}\p{N}_:/.-])(January|February|March|April|May|June|July|August|September|October|November|December) ([1-9]|[12][0-9]|3[01]), (20[0-9]{2})(?![\p{L}\p{N}_:/-]|\.[0-9])"#)
    private static let groupedDigits = try? NSRegularExpression(pattern: #"[0-9][ \u00a0\u202f]+[0-9]{3}\b"#)
    private static let currencyPattern = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_.,:/+\-\$])(\$|USD[ \u00a0\u202f]+\$?)(0|[1-9][0-9]{0,5})(?:\.([0-9]{2}))?(?:[ \u00a0\u202f]+(USD(?!\s+[0-9$])|(?:US )?(?i:dollars?))\b)?(?![\p{L}\p{N}_:/+\-$]|[.,][0-9])"#)
    private static let quantitiesPattern = try? NSRegularExpression(pattern: #"(?i)(?<![\p{L}\p{N}_.,:/+\-$])(0|[1-9][0-9]{0,5}) (dollars?|cents?)(?![\p{L}\p{N}_/-])"#)
    private static let clocksPattern = try? NSRegularExpression(pattern: #"(?i)(?<![\p{L}\p{N}_])at ([0-9]{1,2}):([0-9]{2})(?: (am|pm))?(?![\p{L}\p{N}_:/+\-]|\.[0-9]|\s+[ap]\.m\.)"#)

    private static func expandNumbers(_ original: String) -> String? {
        var text = original
        // Explicit named-month dates only; do not guess slash dates or years.
        guard let dates = replacing(text, pattern: datesPattern, transform: { g in
            guard let month = months.firstIndex(where: { $0.lowercased() == g[1].lowercased() }),
                  let day = Int(g[2]), let year = Int(g[3]), valid(day: day, month: month + 1, year: year)
            else { return nil }
            return months[month] + " " + ordinal(day) + ", " + yearWords(year)
        }) else { return nil }
        text = dates

        // Consume redundant currency labels together. Saying "dollars"
        // twice or after the cents can change the perceived amount.
        guard let currency = replacing(text, pattern: currencyPattern, transform: { g in
            guard let whole = Int(g[2]), let cents = Int(g[3].isEmpty ? "0" : g[3]) else { return nil }
            let unit = g[1].hasPrefix("USD") || g[4].hasPrefix("US") ? " US dollar" : " dollar"
            return cardinal(whole) + unit + (whole == 1 ? "" : "s") +
                (cents == 0 ? "" : " and " + cardinal(cents) + (cents == 1 ? " cent" : " cents"))
        }) else { return nil }
        text = currency

        // Explicit currency units, not arbitrary integer identifiers.
        guard let quantities = replacing(text, pattern: quantitiesPattern, transform: { g in
            guard let value = Int(g[1]) else { return nil }
            return cardinal(value) + " " + g[2]
        }) else { return nil }
        text = quantities

        // Clock only in explicit "at HH:MM" context. Never invent AM/PM.
        // Seconds, ranges and numeric timezone offsets are unsupported.
        guard let clocks = replacing(text, pattern: clocksPattern, transform: { g in
            guard let hour = Int(g[1]), let minute = Int(g[2]), (1...23).contains(hour), minute <= 59 else { return nil }
            let meridiem = g[3].lowercased()
            // The Pocket 2M audible proxy did not preserve AM/PM reliably.
            // Keep the original fragment on the existing voice until validated.
            guard meridiem.isEmpty else { return nil }
            let minuteText = minute == 0 ? (hour >= 13 ? " hundred" : " o'clock")
                : minute < 10 ? " oh " + cardinal(minute) : " " + cardinal(minute)
            return String(g[0].prefix(3)) + cardinal(hour) + minuteText
        }) else { return nil }
        return clocks
    }

    private static let months = ["January","February","March","April","May","June","July","August","September","October","November","December"]
    private static let small = ["zero","one","two","three","four","five","six","seven","eight","nine","ten","eleven","twelve","thirteen","fourteen","fifteen","sixteen","seventeen","eighteen","nineteen"]
    private static let tens = ["","","twenty","thirty","forty","fifty","sixty","seventy","eighty","ninety"]
    private static let ordinals = ["","first","second","third","fourth","fifth","sixth","seventh","eighth","ninth","tenth","eleventh","twelfth","thirteenth","fourteenth","fifteenth","sixteenth","seventeenth","eighteenth","nineteenth","twentieth"]

    private static func cardinal(_ n: Int) -> String {
        if n < 20 { return small[n] }
        if n < 100 { return tens[n / 10] + (n % 10 == 0 ? "" : "-" + small[n % 10]) }
        if n < 1000 { return cardinal(n / 100) + " hundred" + (n % 100 == 0 ? "" : " " + cardinal(n % 100)) }
        return cardinal(n / 1000) + " thousand" + (n % 1000 == 0 ? "" : " " + cardinal(n % 1000))
    }
    private static func ordinal(_ day: Int) -> String {
        if day <= 20 { return ordinals[day] }
        if day == 30 { return "thirtieth" }
        return tens[day / 10] + "-" + ordinals[day % 10]
    }
    private static func yearWords(_ year: Int) -> String {
        let rest = year - 2000
        if rest == 0 { return "two thousand" }
        if rest < 10 { return "two thousand " + cardinal(rest) }
        return "twenty " + cardinal(rest)
    }
    private static func valid(day: Int, month: Int, year: Int) -> Bool {
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return (1...days[month - 1]).contains(day)
    }
    private static func replacing(_ text: String, pattern: NSRegularExpression?, transform: ([String]) -> String?) -> String? {
        guard let regex = pattern else { return nil }
        let source = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return text }
        let result = NSMutableString(string: text)
        for match in matches.reversed() {
            let groups = (0..<match.numberOfRanges).map { i in
                let range = match.range(at: i)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            guard let value = transform(groups) else { return nil }
            result.replaceCharacters(in: match.range, with: value)
        }
        return result as String
    }
}
