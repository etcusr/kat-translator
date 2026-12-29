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
        detectSample(TextLanguageDetection.sample(input))
    }

    /// The image path has already removed timestamps and URLs before folding case.
    func detectSample(_ text: String) -> SpeechLanguage? {
        var count = 0, latin = 0, cyrillic = 0
        for scalar in text.unicodeScalars where CharacterSet.letters.contains(scalar) {
            count += 1
            if scalar.value < 0x0250 || (0x1e00...0x1eff).contains(scalar.value) { latin += 1 }
            else if (0x0400...0x052f).contains(scalar.value) { cyrillic += 1 }
        }
        guard count >= 2, count > 3 || !text.contains(where: \.isNumber) else { return nil }
        if latin > 0 && cyrillic > 0 && 10 * max(latin, cyrillic) < 7 * count { return nil }
        if let source = TextLanguageDetection.detectSample(text) {
            return other(than: source) != nil ? source : nil
        }
        // Only use the single-word tie breaker for the tested script pairs.
        guard let partner = other(than: .russian), partner == .english || partner.rawValue == "vi" else { return nil }
        let hint = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue
        if cyrillic == count && hint == "ru" { return .russian }
        if latin == count && hint == partner.rawValue { return partner }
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
