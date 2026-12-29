import Foundation

// Shared by token planning, split/retry and streaming. Inspect the neighbours
// of one grapheme boundary without scanning the remaining document.
enum TranslationNumberBoundary {
    static func inside<L: BidirectionalCollection, R: Collection>(_ before: L, _ after: R) -> Bool
        where L.Element == Character, R.Element == Character {
        func digit(_ c: Character?) -> Bool {
            guard let c, c.unicodeScalars.count == 1, let scalar = c.unicodeScalars.first else { return false }
            return CharacterSet.decimalDigits.contains(scalar)
        }
        guard let left = before.last, let right = after.first else { return false }
        let separators = ".,:/-‑–٫٬'’\u{a0}\u{202f}\u{2009}"
        if digit(left) {
            return digit(right) || (separators.contains(right) && digit(after.dropFirst().first))
        }
        guard digit(right) else { return false }
        // Keep a unary sign or currency marker with the amount. This also
        // covers the mathematical minus, which differs from an ASCII hyphen.
        if "+-−＋－".contains(left) || left.unicodeScalars.first?.properties.generalCategory == .currencySymbol {
            return true
        }
        return separators.contains(left) && digit(before.dropLast().last)
    }
}

/// Opt-in small source chunks. Context is not carried across boundaries.
public enum TranslationChunks {
    // Compile lazily when a split is actually needed. Short phrases never
    // use these expressions, and all longer requests share the same patterns.
    private static let patterns = Result {
        let sentence = try NSRegularExpression(pattern: #"\n\s*\n|\n|[.!?][\"”’\)]?\s+|[。！？]+[\"”’\)」』）】]?\s*"#)
        let whitespace = try NSRegularExpression(pattern: #"\s+"#)
        return (sentence, whitespace)
    }

    /// Splits `text` into pieces of at most `limit` tokens, preferring sentence, then whitespace boundaries.
    /// Each chunk is located by an exponential then binary search over its own prefix, so tokenizer work
    /// grows with the chunk rather than with the remaining text. `cancelled` is checked between probes.
    public static func plan(_ text: String, limit: Int = 128, count: (String) -> Int,
                            cancelled: () -> Bool = { false }) throws -> [String] {
        guard limit > 0 else { throw PipelineError.tooLong }
        var rest = text[...], parts: [String] = []
        func check() throws { if cancelled() { throw CancellationError() } }
        func fits(_ length: Int) -> Bool { count(String(rest.prefix(length))) <= limit }
        try check()
        // String.count scans graphemes. Counting the whole suffix for every
        // small chunk made planning quadratic for long non-ASCII inputs.
        var total = rest.count
        while !rest.isEmpty {
            try check()
            // Largest prefix length known to fit (`low`) and smallest known not to fit (`high + 1`).
            var low = 0, high = total, probe = limit > total / 4 ? total : limit * 4
            while true {
                try check()
                if fits(probe) {
                    low = probe
                    if probe == total { break }
                    probe = probe > total / 2 ? total : probe * 2
                } else { high = probe - 1; break }
            }
            if low == total { parts.append(String(rest)); break }
            while low < high {
                try check()
                let middle = (low + high + 1) / 2
                if fits(middle) { low = middle } else { high = middle - 1 }
            }
            guard low > 0 else { throw PipelineError.tooLong }
            let window = rest.prefix(low)
            let bounded = String(window)
            let range = NSRange(bounded.startIndex..., in: bounded)
            var end = window.endIndex
            let (sentence, whitespace) = try patterns.get()
            if let match = sentence.matches(in: bounded, range: range).last ?? whitespace.matches(in: bounded, range: range).last,
               let boundary = Range(NSRange(location: 0, length: match.range.upperBound), in: bounded) {
                let preferred = rest.index(rest.startIndex, offsetBy: bounded[boundary].count)
                // A narrow nonbreaking space in 12 345 is not a word break.
                if !TranslationNumberBoundary.inside(rest[..<preferred], rest[preferred...]) { end = preferred }
            }
            // The token limit can land inside a number in text without word
            // spaces. Move before it unless that would leave an empty chunk.
            var piece = bounded
            while end > rest.startIndex {
                try check()
                var cut = end
                while cut > rest.startIndex, TranslationNumberBoundary.inside(rest[..<cut], rest[cut...]) {
                    rest.formIndex(before: &cut)
                }
                if cut > rest.startIndex { end = cut }
                if end != window.endIndex { piece = String(rest[..<end]) }
                // Tokenizers are not strictly monotonic at prefix boundaries.
                if count(piece) <= limit { break }
                rest.formIndex(before: &end)
            }
            guard end > rest.startIndex else { throw PipelineError.tooLong }
            parts.append(piece)
            total -= piece.count
            rest = rest[end...]
        }
        return parts
    }
}

/// Shared by translation and dictation. Inspect the *output* characters,
/// since languages on opposite sides of a translation use different spacing.
enum SegmentSpacing {
    static func attaches(_ last: Character, _ first: Character) -> Bool {
        if ".,!?…:;،؛؟。，、！？：；»›".contains(first) || "«‹¿¡".contains(last) ||
            first.unicodeScalars.first?.properties.generalCategory == .closePunctuation ||
            last.unicodeScalars.first?.properties.generalCategory == .openPunctuation {
            return true
        }
        // Keep Chinese and Japanese words, dates and counters intact without
        // joining ordinary Korean words or isolated Latin identifiers.
        if isHanOrKana(first) || first.isNumber || "「『【（〈《".contains(first) {
            return isHanOrKana(last) || "。，、！？：；」』】）〉》".contains(last) ||
                (last.isNumber && isHanOrKana(first))
        }
        return false
    }

    private static func isHanOrKana(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return scalar.properties.isIdeographic || (0x3040...0x30FF).contains(scalar.value) ||
            (0xFF66...0xFF9F).contains(scalar.value)
    }
}

/// Retain source line breaks and numeric boundaries. Choose word spacing
/// once the first character of the next translated piece is available.
public struct TranslationJoiner: Sendable {
    public private(set) var text = ""
    private var pendingWhitespace = ""
    private var sourceTail = ""
    public init() {}
    /// The source separator, before seeing any generated text for this piece.
    public func separator(before piece: String) -> String {
        guard !text.isEmpty else { return "" }
        let newlines = (pendingWhitespace + piece.prefix(while: \.isWhitespace)).filter(\.isNewline).count
        if newlines > 0 { return String(repeating: "\n", count: newlines) }
        // A numeric identifier longer than the entire budget must be split.
        // Never insert a new space into it, even in a streamed preview.
        if pendingWhitespace.isEmpty, piece.first?.isWhitespace == false,
           TranslationNumberBoundary.inside(sourceTail, piece) { return "" }
        // A very small retry can isolate a single separator. Preserve
        // adjacency to the digit on the left until the next piece arrives.
        if pendingWhitespace.isEmpty, sourceTail.last?.isNumber == true,
           let first = piece.first, "/٫٬".contains(first), piece.dropFirst().isEmpty { return "" }
        return " "
    }
    private static func resolved(_ separator: String, after completed: String, before translation: String) -> String {
        guard separator == " ", let last = completed.last, let first = translation.first else { return separator }
        return SegmentSpacing.attaches(last, first) ? "" : separator
    }

    /// The stream and final result must agree even if the model revises its prefix.
    public static func preview(_ translation: String, after completed: String, separator: String) -> String {
        guard !completed.isEmpty else { return translation }
        return completed + resolved(separator, after: completed, before: translation) + translation
    }

    public mutating func append(_ translation: String, for piece: String) {
        let boundary = Self.resolved(separator(before: piece), after: text, before: translation)
        text += boundary + translation
        sourceTail = String((sourceTail + piece.suffix(2)).suffix(2))
        pendingWhitespace = String(piece.reversed().prefix(while: \.isWhitespace).reversed())
    }
    /// A whitespace-only piece is not translated, but its line breaks still separate its neighbours.
    public mutating func skip(_ piece: String) { pendingWhitespace += piece }
}
