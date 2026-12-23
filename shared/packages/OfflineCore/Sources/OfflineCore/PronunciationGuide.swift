import Foundation

/// Display hints only. These strings are never used as translator or speech input.
public struct PronunciationGuide: Equatable, Sendable {
    public let latin: String
    public let cyrillic: String?
    public let hasThaiTones: Bool
    public let hasUntranscribedWords: Bool

    public init(_ original: String, language: SpeechLanguage, thaiPhonemes: String? = nil) {
        if language == .english {
            let reading = EnglishPronunciation.reading(original.trimmingCharacters(in: .whitespacesAndNewlines))
            latin = reading.ipa
            cyrillic = reading.known ? reading.cyrillic : nil
            hasThaiTones = false
            hasUntranscribedWords = reading.unknown
            return
        }
        hasUntranscribedWords = false
        let phonetic = language == .thai ? thaiPhonemes : nil
        let reading: String
        if let phonetic, !phonetic.isEmpty {
            reading = Self.thai(phonetic)
            hasThaiTones = true
        } else {
            hasThaiTones = false
            switch language {
            case .japanese: reading = Self.japanese(original)
            case .lang_vi: reading = original
            default: reading = original.applyingTransform(.toLatin, reverse: false) ?? original
            }
        }
        latin = reading.trimmingCharacters(in: .whitespacesAndNewlines)
        let approx = Self.approximate(latin, language: language)
        cyrillic = language == .russian || approx == latin || approx.isEmpty ? nil : approx
    }

    private static func japanese(_ text: String) -> String {
        // A generic Han-Latin transform would read Japanese kanji in Mandarin.
        let input = text as NSString
        guard let tokenizer = CFStringTokenizerCreate(nil, text as CFString, CFRangeMake(0, input.length),
            kCFStringTokenizerUnitWordBoundary, Locale(identifier: "ja_JP") as CFLocale) else { return text }
        var result = ""
        while CFStringTokenizerAdvanceToNextToken(tokenizer).rawValue != 0 {
            let span = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let token = input.substring(with: NSRange(location: span.location, length: span.length))
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(tokenizer, kCFStringTokenizerAttributeLatinTranscription) as? String,
               token.contains(where: \.isLetter) {
                if result.last?.isLetter == true { result += " " }
                result += latin
            } else { result += token }
        }
        return result
    }

    private static func thai(_ value: String) -> String {
        // Kokoro token 4 is high and 5 is rising. Map the vocabulary to
        // human contours before inserting syllable boundaries.
        let tones: [Character: String] = ["→":"→", "˩":"˩", "↘":"↘", "↗":"˥", "↓":"↗"]
        let symbols: [Character: String] = ["ʰ":"h","t":"t","ɕ":"ch","ɛ":"ae","ɔ":"o","ɯ":"ue","ɤ":"oe","ŋ":"ng","ʔ":"’","ɡ":"g","j":"y","ː":":"]
        var result = ""
        var boundary = false
        for c in value.replacingOccurrences(of: "tɕʰ", with: "ch").replacingOccurrences(of: "tɕ", with: "ch") {
            if boundary && c.isLetter { result.append(" ") }
            result += tones[c] ?? symbols[c] ?? String(c)
            boundary = tones[c] != nil
        }
        return result
    }

    private static func approximate(_ input: String, language: SpeechLanguage) -> String {
        var letters = input.lowercased()
        if language == .lang_vi {
            // Remove tone accents only. Vowels such as ơ and ư still affect pronunciation.
            let plain = letters.decomposedStringWithCanonicalMapping.unicodeScalars.filter {
                ![0x300,0x301,0x303,0x309,0x323].contains($0.value)
            }
            letters = String(plain).precomposedStringWithCanonicalMapping
        } else {
            letters = letters.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en"))
        }
        let groups: [(String,String)]
        switch language {
        case .lang_vi:
            groups = [("ngh","нг"),("ng","нг"),("nh","нь"),("ch","ч"),("tr","ч"),("ph","ф"),("th","т"),("kh","х"),("gh","г"),("gi","з"),("qu","ку"),("đ","д"),("d","з"),("x","с"),("c","к"),("ơ","о"),("ư","ы"),("ê","э"),("ô","о"),("ă","а"),("â","а"),("y","и")]
        case .chinese:
            groups = [("zh","чж"),("ch","ч"),("sh","ш"),("ng","н"),("jie","цзе"),("xie","се"),("q","ц"),("x","с"),("j","цз"),("c","ц"),("z","цз"),("r","ж")]
        case .thai:
            groups = [("ph","пх"),("kh","кх"),("th","тх"),("ch","ч"),("ng","нг"),("ae","э"),("ue","ы"),("oe","ё"),("y","й")]
        case .japanese:
            groups = [("shi","си"),("chi","ти"),("tsu","цу"),("sh","с"),("ch","т"),("j","дз")]
        default:
            groups = [("sch","ш"),("sh","ш"),("ch","ч"),("zh","ж"),("kh","х"),("ph","ф"),("th","т"),("ya","я"),("yu","ю"),("yo","ё"),("oo","у"),("ee","и")]
        }
        for (from,to) in groups { letters = letters.replacingOccurrences(of: from, with: to) }
        let table: [Character:String] = ["a":"а","b":"б","c":"к","d":"д","e":"е","f":"ф","g":"г","h":"х","i":"и","j":"дж","k":"к","l":"л","m":"м","n":"н","o":"о","p":"п","q":"к","r":"р","s":"с","t":"т","u":"у","v":"в","w":"у","x":"кс","y":"й","z":"з","æ":"э","œ":"ё","ø":"ё","ŋ":"нг","ə":"э","ß":"с","ł":"л"]
        return letters.map { table[$0] ?? String($0) }.joined()
    }
}
