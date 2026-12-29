import Foundation
public enum TextSegments {
    public static func split(_ text: String, fits: (String) -> Bool) throws -> [String] {
        try split(text, preferSentences: true, fits: fits)
    }
    // A speech backend may have already identified complete sentences. Inside one,
    // a period can be a decimal point or an abbreviation, not a preferred cut.
    static func split(_ text: String, preferSentences: Bool, fits: (String) -> Bool) throws -> [String] {
        guard !text.isEmpty else { return [] }
        if fits(text) { return [text] }
        let parts = try bisect(text, preferSentences: preferSentences)
        return try split(parts.0, preferSentences: preferSentences, fits: fits)
            + split(parts.1, preferSentences: preferSentences, fits: fits)
    }
    public static func bisect(_ text: String) throws -> (String, String) {
        try bisect(text, preferSentences: true)
    }
    static func bisect(_ text: String, preferSentences: Bool) throws -> (String, String) {
        let characters = Array(text)
        guard characters.count > 1 else { throw PipelineError.tooLong }
        let middle = characters.count / 2
        let candidates = (1..<characters.count).filter { abs($0 - middle) <= max(1, characters.count / 4) }
        func numericInterior(_ i: Int) -> Bool {
            TranslationNumberBoundary.inside(characters[..<i], characters[i...])
        }
        let sentences = candidates.filter { preferSentences && ".!?\n。！？".contains(characters[$0 - 1]) && !numericInterior($0) }
        let words = candidates.filter { characters[$0 - 1].isWhitespace && !numericInterior($0) }
        // If a decimal point was the only apparent sentence boundary, keep
        // close to that original context boundary, preferably at a complete
        // clause after the amount/unit. Ordinary sentence cuts are unchanged.
        let blockedPoint = preferSentences && sentences.isEmpty
            ? candidates.filter { characters[$0 - 1] == "." && numericInterior($0) }
                .min { abs($0 - middle) < abs($1 - middle) } : nil
        let nearbyClause = blockedPoint.flatMap { anchor in
            candidates.filter { abs($0 - anchor) <= 64 && ";；".contains(characters[$0 - 1]) }
                .min { abs($0 - anchor) < abs($1 - anchor) }
        }
        let preferred = sentences.isEmpty ? (words.isEmpty ? candidates.filter { !numericInterior($0) } : words) : sentences
        // A single number may span the entire central search window.
        // Fall back to its outside edge if that still leaves two pieces.
        let cut = nearbyClause ?? preferred.min { abs($0 - middle) < abs($1 - middle) }
            ?? (1..<characters.count).filter { !numericInterior($0) }
                .min { abs($0 - middle) < abs($1 - middle) } ?? middle
        let index = text.index(text.startIndex, offsetBy: cut)
        return (String(text[..<index]), String(text[index...]))
    }
}
public struct SilenceMonitor {
    #if os(iOS)
    public static let defaultTimeout = 3.0
    #else
    public static let defaultTimeout = 4.0
    #endif
    public private(set) var heardSpeech = false
    private var quietSeconds = 0.0
    private var stopped = false
    private let timeout: Double
    public init(timeout: Double = SilenceMonitor.defaultTimeout) {
        self.timeout = timeout.isFinite ? min(30, max(1, timeout)) : Self.defaultTimeout
    }
    public mutating func observe(speech: Bool, seconds: Double) -> Bool {
        guard !stopped, seconds.isFinite, seconds >= 0 else { return false }
        if speech { heardSpeech = true; quietSeconds = 0 } else { quietSeconds += seconds }
        if quietSeconds >= timeout - 0.000001 { stopped = true; return true }
        return false
    }
}
