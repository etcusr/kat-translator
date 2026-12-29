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
        let separators = ".,:/-–٫٬'’\u{a0}\u{202f}\u{2009}"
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

/// Joins translated pieces with the boundary the source had between them: a paragraph, a line or a space.
/// Long texts are split for the model budget; joining every piece with a space lost all paragraphs.
public struct TranslationJoiner: Sendable {
    public private(set) var text = ""
    private var pendingWhitespace = ""
    private var sourceTail = ""
    public init() {}
    /// The separator that will precede the translation of `piece`.
    public func separator(before piece: String) -> String {
        guard !text.isEmpty else { return "" }
        let newlines = (pendingWhitespace + piece.prefix(while: \.isWhitespace)).filter(\.isNewline).count
        if newlines > 0 { return String(repeating: "\n", count: newlines) }
        // A numeric identifier longer than the entire budget must be split.
        // Never insert a new space into it, even in a streamed preview.
        if pendingWhitespace.isEmpty, piece.first?.isWhitespace == false,
           TranslationNumberBoundary.inside(sourceTail, piece) { return "" }
        return " "
    }
    public mutating func append(_ translation: String, for piece: String) {
        text += separator(before: piece) + translation
        sourceTail = String((sourceTail + piece.suffix(2)).suffix(2))
        pendingWhitespace = String(piece.reversed().prefix(while: \.isWhitespace).reversed())
    }
    /// A whitespace-only piece is not translated, but its line breaks still separate its neighbours.
    public mutating func skip(_ piece: String) { pendingWhitespace += piece }
}
