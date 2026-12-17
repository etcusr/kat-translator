import Foundation
import NaturalLanguage

/// The order shown in the picker never depends on which speaker went last.
public struct LanguagePair: Sendable, Equatable {
    public let first: SpeechLanguage
    public let second: SpeechLanguage
    public init?(_ first: SpeechLanguage?, _ second: SpeechLanguage?) {
        guard let first, let second, first != second, first.isEnabled, second.isEnabled else { return nil }
        self.first = first
        self.second = second
    }

    public func other(than language: SpeechLanguage) -> SpeechLanguage? {
        if language == first { return second }
        if language == second { return first }
        return nil
    }

    public var canDetectVoice: Bool {
        guard let a = first.whisperCode, let b = second.whisperCode else { return false }
        return a != b
    }

    public var hasTwoMicrophones: Bool {
        TinyASRPack.pack(for: first) != nil && TinyASRPack.pack(for: second) != nil
    }

    /// Keep a third language out of a two-way request, even with a fixed target.
    public func detect(_ input: String) -> SpeechLanguage? {
        let sample = String(input.prefix(4000)).trimmingCharacters(in: .whitespacesAndNewlines)
        let words = sample.split(whereSeparator: \.isWhitespace).filter {
            !$0.contains("://") && !$0.hasPrefix("www.") && !$0.contains("@")
        }
        let text = words.joined(separator: " ")
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard letters.count >= 2, letters.count > 3 || !text.contains(where: \.isNumber) else { return nil }
        let latin = letters.filter { $0.value < 0x0250 || (0x1e00...0x1eff).contains($0.value) }.count
        let cyrillic = letters.filter { (0x0400...0x052f).contains($0.value) }.count
        if latin > 0 && cyrillic > 0 && 10 * max(latin, cyrillic) < 7 * letters.count { return nil }
        if let source = TextLanguageDetection.detect(text) {
            return other(than: source) != nil ? source : nil
        }
        // Only use the single-word tie breaker for the tested script pairs.
        guard let partner = other(than: .russian), partner == .english || partner.rawValue == "vi" else { return nil }
        let hint = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue
        if cyrillic == letters.count && hint == "ru" { return .russian }
        if latin == letters.count && hint == partner.rawValue { return partner }
        return nil
    }
}

public enum SpeechProfile {
    /// One large-v3 encoder window contains roughly 1.9 trillion projection ops.
    /// The small matrix benchmark is a capacity filter, not an end-to-end latency.
    public static let minimumProjectionGFLOPS = 630.0
    public static func prefersWhisper(memory: UInt64, estimate: Double?, memorySaving: Bool,
                                       projectionGFLOPS: Double? = nil) -> Bool {
        guard !memorySaving, memory >= 5_500_000_000 else { return false }
        if let speed = projectionGFLOPS, speed.isFinite, speed >= 0 {
            return speed >= minimumProjectionGFLOPS
        }
        // Old installations and Metal-unavailable hosts retain the previous policy.
        return memory >= 7_500_000_000 || (estimate ?? 0) >= 6
    }
}
