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
        let radius = max(1, characters.count / 4)
        let lower = max(1, middle - radius)
        let upper = min(characters.count - 1, middle + radius)
        func digit(_ i: Int) -> Bool {
            guard characters.indices.contains(i), characters[i].unicodeScalars.count == 1,
                  let scalar = characters[i].unicodeScalars.first else { return false }
            return CharacterSet.decimalDigits.contains(scalar)
        }
        // Keep decimal, price, date and time separators between their digits.
        func numericInterior(_ i: Int) -> Bool {
            let separators = ".,:/-‑–٫٬'’\u{2009}\u{a0}\u{202f}"
            let left = characters[i - 1], right = characters[i]
            if digit(i - 1) {
                return digit(i) || (separators.contains(right) && digit(i + 1))
            }
            guard digit(i) else { return false }
            return "+-−＋－".contains(left)
                || left.unicodeScalars.first?.properties.generalCategory == .currencySymbol
                || (separators.contains(left) && digit(i - 2))
        }
        // Search outwards, keeping the original left tie-break without
        // allocating an array of candidates for each kind of boundary.
        func nearest(_ predicate: (Int) -> Bool, includingEdges: Bool = false) -> Int? {
            for delta in 0...(includingEdges ? middle : radius) {
                if middle - delta > 0, predicate(middle - delta) { return middle - delta }
                if delta > 0, middle + delta < characters.count, predicate(middle + delta) { return middle + delta }
            }
            return nil
        }
        func boundary() -> Int {
            if preferSentences {
                if let sentence = nearest({ i in
                    let previous = characters[i - 1]
                    if previous.isNewline || "。！？".contains(previous) { return true }
                    // Internal punctuation in URLs, email addresses and
                    // identifiers must not outrank a complete nearby word.
                    return ".!?".contains(previous) && characters[i].isWhitespace
                }) { return sentence }
                if let point = nearest({ characters[$0 - 1] == "." && numericInterior($0) }),
                   let clause = (max(lower, point - 64)...min(upper, point + 64))
                    .filter({ ";；".contains(characters[$0 - 1]) })
                    .min(by: { abs($0 - point) < abs($1 - point) }) { return clause }
            }
            func word(_ i: Int) -> Bool {
                characters[i - 1].isWhitespace && !numericInterior(i)
            }
            if let cut = nearest(word) { return cut }
            // An address or number may occupy the entire middle window.
            // Prefer a boundary just outside it to breaking the token.
            if numericInterior(middle) || characters[(lower - 1)...upper].contains(where: { ".@:/?".contains($0) }) {
                let left = (1..<lower).last(where: word)
                let right = (upper + 1..<characters.count).first(where: word)
                if let cut = [left, right].compactMap({ $0 }).min(by: { abs($0 - middle) < abs($1 - middle) }) {
                    return cut
                }
            }
            // Even a short token can fill the middle window (X123.45Y).
            // Leave a number intact if either outer edge is reachable.
            return nearest({ !numericInterior($0) }, includingEdges: true) ?? middle
        }
        let cut = boundary()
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
