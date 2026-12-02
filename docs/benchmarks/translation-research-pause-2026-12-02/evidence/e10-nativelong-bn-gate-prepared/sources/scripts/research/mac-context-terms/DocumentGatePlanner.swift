import Foundation
import Darwin

// Research-only synchronous RPC bridge. The actual production planners,
// preflight, work splitting and joiner are linked unchanged from OfflineCore.
enum PipelineError: Error { case tooLong }
enum GateError: Error { case invalidInput, protocolFailure, inference(Int), coverage }
@main struct DocumentGatePlanner {
    static func send(_ value: [String: Any]) throws {
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]))
        FileHandle.standardOutput.write(Data([10]))
    }
    static func rpc(_ value: [String: Any]) throws -> [String: Any] {
        try send(value)
        guard let line = readLine(), let data = line.data(using: .utf8),
              let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              reply["rpc_error"] == nil else { throw GateError.protocolFailure }
        return reply
    }
    static func main() {
        do { try run() }
        catch {
            try? send(["event": "failed", "error": String(describing: error)])
            exit(1)
        }
    }
    static func run() throws {
        guard CommandLine.arguments.count == 2,
              let object = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))) as? [String: Any],
              let blocks = object["blocks"] as? [String], !blocks.isEmpty,
              let prefix = object["prefix"] as? String, let suffix = object["suffix"] as? String,
              let layout = object["layout"] as? String, ["text", "ocr"].contains(layout) else { throw GateError.invalidInput }
        let inputs = layout == "text" ? [blocks.joined(separator: "\n\n")] : blocks
        let started = ProcessInfo.processInfo.systemUptime
        func count(_ p: String, _ text: String, _ s: String) -> Int {
            // A protocol failure is fatal, never substituted by an estimated count.
            do {
                guard let value = try rpc(["op": "count", "prefix": p, "text": text, "suffix": s])["count"] as? Int else { throw GateError.protocolFailure }
                return value
            } catch { fatalError("Token-count RPC failed: \(error)") }
        }
        var finalBlocks: [String] = [], allPieces: [[String]] = [], traces: [[String: Any]] = []
        var firstPart: Double?, firstBodyPart: Double?
        var totalFragments = 0
        for (blockIndex, block) in inputs.enumerated() {
            let planned = try TranslationChunks.plan(block, count: { count("", $0, "") })
            guard planned.joined() == block else { throw GateError.coverage }
            let pieces = try planned.flatMap { sourcePiece in
                try TextSegments.split(sourcePiece) { part in
                    let input = part.trimmingCharacters(in: .whitespacesAndNewlines)
                    let promptTokens = count(prefix, input, suffix)
                    let sourceTokens = count("", input, "")
                    return TranslationPreflight.fits(promptTokens: promptTokens, sourceTokens: sourceTokens)
                }
            }
            guard pieces.joined() == block else { throw GateError.coverage }
            allPieces.append(pieces)
            var work = TranslationWork(pieces: pieces), joiner = TranslationJoiner(), covered = ""
            var attempt = 0
            while let part = work.current {
                let input = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if input.isEmpty {
                    joiner.skip(part); covered += part; work.completeCurrent(); continue
                }
                let reply = try rpc(["op": "run", "block": blockIndex, "attempt": attempt,
                                     "source_piece": part, "prefix": prefix, "text": input, "suffix": suffix])
                attempt += 1
                guard let code = reply["code"] as? Int, let raw = reply["output"] as? String else { throw GateError.protocolFailure }
                traces.append(["block": blockIndex, "attempt": attempt-1, "source": part, "code": code,
                               "output": raw, "seconds": reply["seconds"] ?? NSNull(),
                               "prompt_tokens": reply["prompt_tokens"] ?? NSNull()])
                if code == 1 { try work.splitCurrent(); continue }
                guard code == 0 else { throw GateError.inference(code) }
                let translated = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !translated.isEmpty else { throw GateError.inference(-1) }
                joiner.append(translated, for: part); covered += part; work.completeCurrent(); totalFragments += 1
                let elapsed = ProcessInfo.processInfo.systemUptime-started
                if firstPart == nil { firstPart = elapsed }
                if firstBodyPart == nil && (layout == "text" ? work.progress.completedCharacters > blocks[0].count : blockIndex > 0) { firstBodyPart = elapsed }
                let p = work.progress
                try send(["event":"progress", "block":blockIndex, "completedParts":p.completedParts,
                          "totalParts":p.totalParts, "completedCharacters":p.completedCharacters,
                          "totalCharacters":p.totalCharacters, "revision":p.revision, "seconds":elapsed])
            }
            guard covered == block else { throw GateError.coverage }
            finalBlocks.append(joiner.text)
        }
        try send(["event":"result", "ok":true, "layout":layout, "output":finalBlocks.joined(separator:"\n\n"),
                  "block_outputs":finalBlocks, "planned_pieces":allPieces, "trace":traces,
                  "source_coverage":true, "fragments":totalFragments,
                  "seconds":ProcessInfo.processInfo.systemUptime-started,
                  "first_part_seconds":firstPart.map { $0 as Any } ?? NSNull(),
                  "first_body_part_seconds":firstBodyPart.map { $0 as Any } ?? NSNull()])
    }
}
