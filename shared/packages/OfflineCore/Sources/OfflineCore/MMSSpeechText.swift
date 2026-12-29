import Foundation

/// The vocabulary belongs to the loaded voice, not to an individual fragment.
public struct MMSSpeechText: Sendable {
    private let supported: Set<String>
    private static let numberPattern = try? NSRegularExpression(pattern: "[0-9]+(?:[.,][0-9]+)?")
    private static let numberLanguages: Set<String> = ["ta", "kn", "gu", "km", "my", "ky", "pa", "lo", "fo", "bn", "he", "mr"]

    public enum InputError: LocalizedError {
        case unsupportedCharacters, numbers
        public var errorDescription: String? {
            switch self {
            case .unsupportedCharacters: return L10n.text("Этот голос не поддерживает некоторые символы текста. Выберите другой голос или измените текст для озвучки.")
            case .numbers: return L10n.text("Этот голос пока не умеет читать эти числа. Напишите их словами для озвучки.")
            }
        }
    }
    public static func prepare(_ text: String, tokens: String, language: String) throws -> String {
        try MMSSpeechText(tokens: tokens).prepare(text, language: language)
    }

    public init(tokens: String) {
        supported = Set(tokens.split(separator: "\n").compactMap { line -> String? in
            guard let space = line.lastIndex(of: " ") else { return nil }
            return String(line[..<space])
        })
    }

    public func prepare(_ text: String, language: String) throws -> String {
        var result = text.precomposedStringWithCanonicalMapping.lowercased()
        // ICU silently falls back to English for many small languages. Only these
        // language formatters were verified; never read that fallback as native speech.
        guard let pattern = Self.numberPattern else { throw InputError.numbers }
        lazy var formatter: NumberFormatter = {
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: language)
            formatter.numberStyle = .spellOut
            return formatter
        }()
        for match in pattern.matches(in: result, range: NSRange(result.startIndex..., in: result)).reversed() {
            guard Self.numberLanguages.contains(language), let range = Range(match.range, in: result) else { throw InputError.numbers }
            let value = NSDecimalNumber(string: String(result[range]).replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
            guard value != .notANumber, let words = formatter.string(from: value),
                  !words.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }) else { throw InputError.numbers }
            result.replaceSubrange(range, with: words.lowercased())
        }
        for scalar in result.unicodeScalars {
            if CharacterSet.decimalDigits.contains(scalar), !supported.contains(String(scalar)) { throw InputError.numbers }
            if CharacterSet.letters.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar) {
                guard supported.contains(String(scalar)) else { throw InputError.unsupportedCharacters }
            }
        }
        return result
    }
}
