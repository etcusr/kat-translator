import Foundation

public enum OpusTextSegments {
    /// Sentence boundaries use source text only. Preserve separators, including paragraph breaks,
    /// so splitting for Marian's bounded input cannot silently drop or reorder source characters.
    public static func split(_ text: String, fits: (String) -> Bool) throws -> [String] {
        guard !text.isEmpty else { return [] }
        let boundary = try NSRegularExpression(pattern: #"[.!?]["”»]?(\s+)(?=[A-ZА-ЯЁІЇЄҐЎ"“«])|(\n\s*\n)"#)
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var starts = [text.startIndex]
        for match in boundary.matches(in: text, range: range) {
            let separator = match.range(at: match.range(at: 1).location != NSNotFound ? 1 : 2)
            if let part = Range(separator, in: text), part.lowerBound > starts.last! { starts.append(part.lowerBound) }
        }
        starts.append(text.endIndex)
        return try zip(starts, starts.dropFirst()).flatMap { lower, upper in
            try TextSegments.split(String(text[lower..<upper]), fits: fits)
        }
    }
}


/// A batch row is either complete or must be split; cancellation/errors abort the whole call.
public enum OpusBatchResult: Sendable {
    case translated(String)
    case limit
}

public extension OpusTextSegments {
    /// Batches ready source pieces only. Successful neighbours survive an individual retry.
    /// The caller serializes native access and supplies its request-owned cancellation check.
    static func translateReady(
        texts: [String], batchLimit: Int,
        count: (String) throws -> Int,
        run: ([String]) throws -> [OpusBatchResult],
        checkCancellation: () throws -> Void,
        progress: (Int, TranslationProgress) -> Void,
        completed: (Int, TranslationReadyItem) -> Void
    ) throws -> [TranslationReadyItem] {
        guard (1...8).contains(batchLimit) else { throw PipelineError.inference }
        var counts: [String: Int] = [:]
        func tokenCount(_ text: String) throws -> Int {
            try checkCancellation()
            if let cached = counts[text] { return cached }
            let value = try count(text)
            guard value > 0 else { throw PipelineError.inference }
            counts[text] = value
            return value
        }
        var work: [TranslationWork] = [], pending: [OpusReadyPiece] = []
        for (item, text) in texts.enumerated() {
            try checkCancellation()
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PipelineError.noSpeech }
            var preflightError: Error?
            let pieces = try split(text) { part in
                if preflightError != nil { return true }
                do { return try tokenCount(part) <= 480 }
                catch { preflightError = error; return true }
            }
            if let preflightError { throw preflightError }
            work.append(TranslationWork(pieces: pieces))
            pending.append(contentsOf: pieces.map { OpusReadyPiece(item: item, text: $0) })
            progress(item, work[item].progress)
        }
        var output = Array(repeating: "", count: texts.count)
        var fragments = Array(repeating: 0, count: texts.count)
        var results: [TranslationReadyItem] = []
        var cursor = 0
        while cursor < pending.count {
            try checkCancellation()
            let piece = pending[cursor], item = piece.item
            switch piece.state {
            case .limit:
                // This is the first uncommitted piece of its item; later successes stay buffered.
                try work[item].splitCurrent()
                let children = work[item].upcoming(limit: 2)
                guard children.count == 2, children.joined() == piece.text else { throw PipelineError.inference }
                pending.replaceSubrange(cursor...cursor, with: children.map { OpusReadyPiece(item: item, text: $0) })
                progress(item, work[item].progress)
                continue
            case .translated(let translated):
                if !output[item].isEmpty {
                    output[item] += piece.text.prefix(while: \.isWhitespace).contains("\n") ? "\n\n" : " "
                }
                output[item] += translated; fragments[item] += 1
            case .empty:
                break
            case .pending:
                var indices: [Int] = [], inputs: [String] = [], tokens = 0
                // A fixed lookahead bounds the batch and avoids collecting across later requests.
                for index in cursor..<min(pending.count, cursor + batchLimit) {
                    guard case .pending = pending[index].state else { continue }
                    let input = pending[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if input.isEmpty {
                        pending[index].state = .empty
                        if index == cursor { break }
                        continue
                    }
                    let size = try tokenCount(input)
                    if size > 480 {
                        pending[index].state = .limit
                        if index == cursor { break }
                        continue
                    }
                    if tokens + size > 960 { break }
                    indices.append(index); inputs.append(input); tokens += size
                }
                if inputs.isEmpty { continue }
                try checkCancellation()
                let answer = try run(inputs)
                try checkCancellation()
                guard answer.count == indices.count else { throw PipelineError.inference }
                for (offset, row) in answer.enumerated() {
                    switch row {
                    case .translated(let text):
                        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { throw PipelineError.inference }
                        pending[indices[offset]].state = .translated(text)
                    case .limit:
                        pending[indices[offset]].state = .limit
                    }
                }
                continue
            }
            guard work[item].current == piece.text else { throw PipelineError.inference }
            work[item].completeCurrent(); progress(item, work[item].progress); cursor += 1
            if work[item].current == nil {
                guard !output[item].isEmpty, results.count == item else { throw PipelineError.inference }
                let result = TranslationReadyItem(text: output[item], fragments: fragments[item])
                results.append(result); completed(item, result)
            }
        }
        try checkCancellation()
        guard results.count == texts.count else { throw PipelineError.inference }
        return results
    }
}

private struct OpusReadyPiece {
    enum State { case pending, translated(String), limit, empty }
    let item: Int
    let text: String
    var state: State = .pending
}
