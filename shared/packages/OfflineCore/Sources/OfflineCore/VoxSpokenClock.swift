import Foundation

/// Narrow, clause-ending half-hour clock expressions. This is not a general
/// number parser: don't rewrite fractions of objects, durations or daypart ambiguity.
enum VoxSpokenClock {
    private static let ordinals = [
        "первого": 12, "второго": 1, "третьего": 2, "четвёртого": 3, "четвертого": 3,
        "пятого": 4, "шестого": 5, "седьмого": 6, "восьмого": 7, "девятого": 8,
        "десятого": 9, "одиннадцатого": 10, "двенадцатого": 11
    ]
    private static let ordinal = ordinals.keys.sorted().joined(separator: "|")
    private static let russian = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\d])(?:(в|к|до|после|с|около|не\h+(?:позднее|позже|ранее|раньше)|позднее|позже|ранее|раньше)\h+половин(?:а|ы|е|у|ой|ою)\h+(\#(ordinal))|(?:(в|к|до|после|с|около|не\h+(?:позднее|позже|ранее|раньше)|позднее|позже|ранее|раньше)\h+)?пол(\#(ordinal)))(?:\h+(утра|дня|вечера|ночи))?(?=\h*(?:[.,!?;]|$))"#)
    private static let englishHours = ["one","two","three","four","five","six","seven","eight","nine","ten","eleven","twelve"]
    private static let english = try! NSRegularExpression(
        pattern: #"(?i)\bhalf\h+past\h+([1-9]|1[012]|\#(englishHours.joined(separator: "|")))(?:\h*([ap])\.?m\.?|\h+in the\h+(morning|afternoon|evening))?(?=\h*(?:[.,!?;]|$))"#)

    static func russianText(_ text: String, allowUnpunctuatedEnd: Bool = true) -> String {
        let value = NSMutableString(string: text)
        for match in russian.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            // Work may have bisected a longer sentence immediately before a
            // noun (e.g. "до половины третьего этажа"). Don't infer a true
            // sentence end from an unfinished fragment.
            if !allowUnpunctuatedEnd && (text as NSString).substring(from: NSMaxRange(match.range))
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let full = match.range(at: 2).location != NSNotFound
            let key = value.substring(with: match.range(at: full ? 2 : 4)).lowercased()
            guard var hour = ordinals[key] else { continue }
            if match.range(at: 5).location != NSNotFound {
                let part = value.substring(with: match.range(at: 5)).lowercased()
                switch part {
                case "утра": guard hour != 12 else { continue }
                case "дня": hour = hour % 12 + 12
                case "вечера": guard hour != 12 else { continue }; hour += 12
                case "ночи": guard hour <= 5 || hour == 12 else { continue }; hour %= 12
                default: continue
                }
            }
            let cue = full ? value.substring(with: match.range(at: 1)) :
                (match.range(at: 3).location != NSNotFound ? value.substring(with: match.range(at: 3)) : "в")
            // Bare comparative cues are allowed only with an explicit daypart.
            if ["позднее","позже","ранее","раньше"].contains(cue.lowercased()) &&
                match.range(at: 5).location == NSNotFound { continue }
            value.replaceCharacters(in: match.range, with: "\(cue) \(hour):30")
        }
        return value as String
    }

    private static func englishText(_ text: String, requiresDaypart: Bool = false,
                                    allowUnpunctuatedEnd: Bool = true) -> String {
        let value = NSMutableString(string: text)
        for match in english.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            if requiresDaypart && match.range(at: 2).location == NSNotFound && match.range(at: 3).location == NSNotFound { continue }
            if !allowUnpunctuatedEnd && (text as NSString).substring(from: NSMaxRange(match.range))
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            let word = value.substring(with: match.range(at: 1)).lowercased()
            guard var hour = Int(word) ?? englishHours.firstIndex(of: word).map({ $0 + 1 }) else { continue }
            if match.range(at: 2).location != NSNotFound {
                let pm = value.substring(with: match.range(at: 2)).lowercased() == "p"
                hour = hour % 12 + (pm ? 12 : 0)
            } else if match.range(at: 3).location != NSNotFound {
                let part = value.substring(with: match.range(at: 3)).lowercased()
                guard hour != 12 || part == "afternoon" else { continue }
                hour = hour % 12 + (part == "morning" ? 0 : 12)
            }
            value.replaceCharacters(in: match.range, with: "\(hour):30")
        }
        return value as String
    }

    // Review-only explicit whole-hour markers: preserve daypart information.
    // Bare numbers and durations like "five hours" are intentionally unchanged.
    private static let englishWhole = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\d:])(0?[1-9]|1[012]|\#(englishHours.joined(separator: "|")))(?:\h*([ap])\.?m\.?|\h+(?:o['’]clock\h+)?in the\h+(morning|afternoon|evening)|\h+(noon|midnight))(?![\p{L}\d:])"#)
    private static let russianHours: [String: Int] = [
        "один":1,"одного":1,"два":2,"двух":2,"три":3,"трёх":3,"трех":3,"четыре":4,"четырёх":4,"четырех":4,
        "пять":5,"пяти":5,"шесть":6,"шести":6,"семь":7,"семи":7,"восемь":8,"восьми":8,
        "девять":9,"девяти":9,"десять":10,"десяти":10,"одиннадцать":11,"одиннадцати":11,"двенадцать":12,"двенадцати":12
    ]
    private static let russianWhole = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\d:])(0?[1-9]|1[012]|\#(russianHours.keys.sorted().joined(separator: "|")))(?:\h+час(?:а|ов)?)?\h+(утра|дня|вечера|ночи)(?![\p{L}\d:])"#)

    private static func wholeHours(_ text: String, language: SpeechLanguage) -> String {
        let value = NSMutableString(string: text)
        let pattern = language == .english ? englishWhole : russianWhole
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            let word = value.substring(with: match.range(at: 1)).lowercased()
            let spelled = language == .english ? englishHours.firstIndex(of: word).map { $0 + 1 } : russianHours[word]
            guard let hour = Int(word) ?? spelled else { continue }
            var result: Int
            if language == .english {
                if match.range(at: 2).location != NSNotFound {
                    result = hour % 12 + (value.substring(with: match.range(at: 2)).lowercased() == "p" ? 12 : 0)
                } else if match.range(at: 3).location != NSNotFound {
                    let part = value.substring(with: match.range(at: 3)).lowercased()
                    guard hour != 12 || part != "morning" else { continue }
                    result = hour % 12 + (part == "morning" ? 0 : 12)
                } else {
                    guard hour == 12 else { continue }
                    result = value.substring(with: match.range(at: 4)).lowercased() == "noon" ? 12 : 0
                }
            } else {
                let part = value.substring(with: match.range(at: 2)).lowercased()
                switch part {
                case "утра": guard hour != 12 else { continue }; result = hour
                case "дня", "вечера": result = hour % 12 + 12
                case "ночи": guard hour <= 5 || hour == 12 else { continue }; result = hour % 12
                default: continue
                }
            }
            value.replaceCharacters(in: match.range, with: "\(result):00")
        }
        return value as String
    }

    static func prepare(_ original: String, source: SpeechLanguage, target: SpeechLanguage, allowUnpunctuatedEnd: Bool = true) -> String {
        if source == .russian && target == .english { return russianText(original, allowUnpunctuatedEnd: allowUnpunctuatedEnd) }
        // Only explicit AM/PM or daypart, not a bare half-hour with ambiguous time.
        if source == .english && target == .russian { return englishText(original, requiresDaypart: true, allowUnpunctuatedEnd: allowUnpunctuatedEnd) }
        return original
    }

    static func review(_ text: String, language: SpeechLanguage, partner: SpeechLanguage) -> String {
        if language == .russian && partner == .english { return wholeHours(russianText(text), language: language) }
        if language == .english && partner == .russian { return wholeHours(englishText(text), language: language) }
        return text
    }
}
