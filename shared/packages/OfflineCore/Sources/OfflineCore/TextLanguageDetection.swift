import Foundation
import NaturalLanguage
import LanguageIdentificationRuntime
public enum TextLanguageDetection {
    public static var attribution: String {
        guard let url = Bundle.module.url(forResource: "LanguageIdentification-NOTICE", withExtension: "txt") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }
    /// URLs and email addresses often contain many English words even
    /// when the sender wrote in a different language. Only the detector
    /// sees this bounded sample. Translation still receives the full input.
    static func sample(_ input: String) -> String {
        input.prefix(4_000).split(whereSeparator: \.isWhitespace).filter { word in
            if word.utf8.contains(UInt8(ascii: "@")) { return false }
            if word.utf8.contains(UInt8(ascii: ":")), word.contains("://") { return false }
            guard word.utf8.contains(UInt8(ascii: ".")) else { return true }
            let start = word.drop(while: { $0.isPunctuation || $0.isSymbol })
            return start.prefix(4).lowercased() != "www."
        }.joined(separator: " ")
    }
    /// Bundled, offline identification. Apple resolves close alternatives,
    /// but cannot override a confident fastText result (notably Belarusian versus Kazakh).
    public static func detect(_ text: String) -> SpeechLanguage? {
        detectSample(sample(text))
    }
    static func detectSample(_ collapsed: String) -> SpeechLanguage? {
        // A full-width comma alone can outweigh the letters in a short
        // non-CJK greeting. Normalize it before comparing the two predictions.
        let shortInput = collapsed.prefix(41).count <= 40
        let sample = shortInput && collapsed.contains("，")
            ? collapsed.replacingOccurrences(of: "，", with: ",") : collapsed
        guard sample.unicodeScalars.lazy.filter({ CharacterSet.letters.contains($0) }).prefix(2).count == 2,
              let url = Bundle.module.url(forResource: "lid.176", withExtension: "ftz") else { return nil }
        var prediction = KatLanguagePrediction()
        _ = kat_language_detect(url.path, sample, &prediction)
        let primary = withUnsafeBytes(of: prediction.language) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let alternative = withUnsafeBytes(of: prediction.alternative) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        func mapped(_ code: String) -> SpeechLanguage? {
            switch code {
            case "zh", "zh-Hans", "zh-Hant": return .chinese
            case "nb": return .lang_no
            default: return SpeechLanguage(rawValue: code)
            }
        }
        if prediction.confidence >= 0.6, prediction.confidence - prediction.alternativeConfidence >= 0.15 {
            return mapped(primary)
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample)
        let apple = recognizer.languageHypotheses(withMaximum: 2).sorted { $0.value > $1.value }
        // A short greeting may have low absolute scores across 176 languages.
        // Fold case and phrase separators for identification only. Keep internal
        // apostrophes, hyphens and diacritics, which can distinguish languages.
        if shortInput, sample.split(separator: " ").count <= 4 {
            let folded = sample.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols))
            let normalized = folded.split(whereSeparator: { " ,;:、،؛".contains($0) }).joined(separator: " ")
            var short = prediction
            if (normalized.utf8.elementsEqual(sample.utf8) || kat_language_detect(url.path, normalized, &short) != 0),
               short.confidence >= 0.35, short.confidence - short.alternativeConfidence >= 0.20 {
                let code = withUnsafeBytes(of: short.language) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                if let best = apple.first, let language = mapped(code), language == mapped(best.key.rawValue) { return language }
                // Apple can split its votes between unrelated languages for
                // short Cyrillic phrases. Both fastText passes must agree and
                // the normalized result must independently clear the strong bar.
                let strongNormalizedMatch = short.confidence >= 0.75 && normalized.prefix(4).count == 4
                if (folded != normalized || strongNormalizedMatch), code == primary, short.confidence >= 0.60,
                   (apple.first?.value ?? 0) < 0.8 { return mapped(code) }
            }
        }
        guard let best = apple.first, best.value >= 0.8,
              best.value - (apple.dropFirst().first?.value ?? 0) >= 0.2,
              let language = mapped(best.key.rawValue),
              language == mapped(primary) || language == mapped(alternative) else { return nil }
        return language
    }
}
