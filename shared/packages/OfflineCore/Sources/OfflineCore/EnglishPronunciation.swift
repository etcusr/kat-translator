import Foundation

/// A display-only American English pronunciation lexicon. No speech engine state,
/// model load, network, or spelling-based guesses. The lexicon is lazy and mapped.
enum EnglishPronunciation {
    struct Reading {
        var ipa = ""
        var cyrillic = ""
        var known = false
        var unknown = false
    }

    private struct Lexicon: Sendable {
        let data: Data
        let offsets: [Int]

        init?(url: URL?) {
            guard let url, let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
                  !data.isEmpty, data.last == 10 else { return nil }
            self.data = data
            self.offsets = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var starts = [0]
                starts.reserveCapacity(126_000)
                for i in 0..<(bytes.count - 1) where bytes[i] == 10 {
                    starts.append(i + 1)
                }
                return starts
            }
        }

        func lookup(_ word: String) -> [String]? {
            let key = Array(word.lowercased().replacingOccurrences(of: "’", with: "'").utf8)
            guard !key.isEmpty, key.allSatisfy({ (97...122).contains($0) || $0 == 39 }) else { return nil }
            return data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var lo = 0, hi = offsets.count
                while lo < hi {
                    let mid = lo + (hi - lo) / 2
                    let start = offsets[mid]
                    let end = mid + 1 < offsets.count ? offsets[mid + 1] - 1 : bytes.count - 1
                    var split = start
                    while split < end && bytes[split] != 9 { split += 1 }
                    guard split < end else { return nil }
                    let actual = bytes[start..<split]
                    if actual.elementsEqual(key) {
                        let phones = String(decoding: bytes[(split+1)..<end], as: UTF8.self)
                        return phones.split(separator: " ").map(String.init)
                    }
                    if actual.lexicographicallyPrecedes(key) { lo = mid + 1 } else { hi = mid }
                }
                return nil
            }
        }
    }

    private static let lexicon = Lexicon(url: Bundle.module.url(forResource: "EnglishPronunciation", withExtension: "tsv"))

    // Broad IPA and Russian approximations of the CMU ARPABET sound inventory.
    private static let phones: [String: (ipa: String, ru: String)] = [
        "AA":("ɑ","а"), "AE":("æ","э"), "AH":("ʌ","а"), "AO":("ɔ","о"),
        "AW":("aʊ","ау"), "AY":("aɪ","ай"), "B":("b","б"), "CH":("tʃ","ч"),
        "D":("d","д"), "DH":("ð","з"), "EH":("ɛ","э"), "ER":("ɝ","эр"),
        "EY":("eɪ","эй"), "F":("f","ф"), "G":("ɡ","г"), "HH":("h","х"),
        "IH":("ɪ","и"), "IY":("i","и"), "JH":("dʒ","дж"), "K":("k","к"),
        "L":("l","л"), "M":("m","м"), "N":("n","н"), "NG":("ŋ","нг"),
        "OW":("oʊ","оу"), "OY":("ɔɪ","ой"), "P":("p","п"), "R":("ɹ","р"),
        "S":("s","с"), "SH":("ʃ","ш"), "T":("t","т"), "TH":("θ","т"),
        "UH":("ʊ","у"), "UW":("u","у"), "V":("v","в"), "W":("w","у"),
        "Y":("j","й"), "Z":("z","з"), "ZH":("ʒ","ж"),
    ]

    private static func sounds(_ sequence: [String]) -> (String, String)? {
        let vowels = sequence.filter { $0.last?.isNumber == true }.count
        var ipa = "", ru = "", preceding = ""
        for phone in sequence {
            let stress = phone.last?.wholeNumberValue
            let key = stress == nil ? phone : String(phone.dropLast())
            guard var mapped = phones[key] else { return nil }
            if key == "AH", stress == 0 { mapped = ("ə","э") }
            if key == "ER", stress == 0 { mapped = ("ɚ","эр") }
            if key == "EH", ["CH", "JH", "Y"].contains(preceding) { mapped.ru = "е" }
            ipa += mapped.ipa
            if stress == 1, vowels > 1, let vowel = mapped.ru.firstIndex(where: { "аеёиоуыэюя".contains($0) }) {
                mapped.ru.insert("\u{0301}", at: mapped.ru.index(after: vowel))
            }
            ru += mapped.ru
            preceding = key
        }
        return (ipa, ru)
    }

    static func reading(_ text: String) -> Reading {
        // Whole Unicode words ensure unknown names aren't mistakenly half converted.
        // Punctuation, spaces, and digits are kept verbatim, not guessed.
        let regex = try! NSRegularExpression(pattern: #"\p{L}+(?:['’]\p{L}+)*"#)
        var result = Reading()
        var cursor = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let span = Range(match.range, in: text) else { continue }
            let preceding = text[cursor..<span.lowerBound]
            result.ipa += preceding
            result.cyrillic += preceding
            let word = String(text[span])
            if let sequence = lexicon?.lookup(word), let (ipa, ru) = sounds(sequence) {
                result.ipa += ipa
                result.cyrillic += ru
                result.known = true
            } else {
                result.ipa += word
                result.cyrillic += word
                result.unknown = true
            }
            cursor = span.upperBound
        }
        result.ipa += text[cursor...]
        result.cyrillic += text[cursor...]
        return result
    }
}
