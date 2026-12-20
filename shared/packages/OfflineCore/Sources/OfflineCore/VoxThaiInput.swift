import Foundation

/// Prepare only the input to VoxNexus. The text shown as the original stays intact.
enum VoxThaiInput {
    private static let number = #"(?:[0-9]{1,2}|[а-яё]+(?:\h+[а-яё]+)?)"#
    private static let clock = try! NSRegularExpression(
        pattern: #"(?i)\b(в|во|к|до|после|с)\h+(\#(number))\h+час(?:а|ов)?\h+(\#(number))\h+минут(?:а|ы|у)?\b(?:\h+(утра|вечера|ночи|дня)\b)?"#)
    private static let numbers: [String: Int] = {
        let small = ["ноль", "один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять",
                     "десять", "одиннадцать", "двенадцать", "тринадцать", "четырнадцать", "пятнадцать",
                     "шестнадцать", "семнадцать", "восемнадцать", "девятнадцать"]
        var result = Dictionary(uniqueKeysWithValues: zip(small, small.indices))
        result["одна"] = 1
        result["одну"] = 1
        result["две"] = 2
        let units = result.filter { (1...9).contains($0.value) }
        for (index, tens) in ["двадцать", "тридцать", "сорок", "пятьдесят"].enumerated() {
            let base = (index + 2) * 10
            result[tens] = base
            for (word, unit) in units { result[tens + " " + word] = base + unit }
        }
        return result
    }()

    // Without a clock cue the same numbers can be a duration. Do not combine them.
    static func clockText(_ text: String) -> String {
        let result = NSMutableString(string: text)
        for match in clock.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            func value(_ index: Int) -> Int? {
                let raw = result.substring(with: match.range(at: index))
                return Int(raw) ?? numbers[raw.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")]
            }
            guard var hour = value(2), hour < 24, let minute = value(3), minute < 60 else { continue }
            if match.range(at: 4).location != NSNotFound {
                guard (1...12).contains(hour) else { continue }
                switch result.substring(with: match.range(at: 4)).lowercased() {
                case "вечера" where hour == 12: continue
                case "дня", "вечера": hour = hour % 12 + 12
                case "утра" where hour == 12: continue
                case "утра", "ночи": hour %= 12
                default: continue
                }
            }
            let cue = result.substring(with: match.range(at: 1))
            result.replaceCharacters(in: match.range, with: "\(cue) \(hour):\(minute < 10 ? "0" : "")\(minute)")
        }
        return result as String
    }

    // ASR may extend a hotel name's closing quote over the next clause.
    // Avoid passing the whole Russian arrival instruction to MT as a name.
    private static let overquoted = try! NSRegularExpression(
        pattern: #"((?i:\b(?:отель|гостиница)\h+называется\h+))«([А-ЯЁA-Z][а-яёА-ЯЁa-zA-Z -]{1,60})(,\h+(?:я|мы)\h+[^«»\n]{1,140})»"#)

    private static let hotel = try! NSRegularExpression(
        pattern: #"(?i:\b(?:отел(?:ь|е|я|ю|ем)|гостиниц(?:а|у|е|ы|ей))\h+(?:называется\h+)?)(?:[«“"]([А-ЯЁ][а-яёА-ЯЁ -]{1,60})[»”"]|([А-ЯЁ][а-яё-]+(?:\h+[А-ЯЁ][а-яё-]+){0,3})\b)"#)
    private static let latin = Dictionary(uniqueKeysWithValues: zip(
        "абвгдеёжзийклмнопрстуфхцчшщъыьэюя",
        ["a","b","v","g","d","e","yo","zh","z","i","y","k","l","m","n","o","p","r","s","t","u","f",
         "kh","ts","ch","sh","shch","","y","","e","yu","ya"]))

    // Use one stable romanization for explicit hotel names instead of asking the
    // translator to invent a spelling. Leave existing Latin spellings alone.
    static func prepare(_ original: String, source: SpeechLanguage, target: SpeechLanguage) -> String {
        guard source == .russian && target == .thai else { return original }
        let timed = clockText(original)
        let text = overquoted.stringByReplacingMatches(in: timed, range: NSRange(timed.startIndex..., in: timed),
            withTemplate: "$1«$2»$3")
        let result = NSMutableString(string: text)
        for match in hotel.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            let range = match.range(at: match.range(at: 1).location == NSNotFound ? 2 : 1)
            let name = result.substring(with: range)
            let spelling = name.map { letter -> String in
                guard let part = latin[Character(letter.lowercased())] else { return String(letter) }
                return letter.isUppercase ? part.capitalized : part
            }.joined()
            if !spelling.isEmpty { result.replaceCharacters(in: range, with: spelling) }
        }
        return result as String
    }
}
