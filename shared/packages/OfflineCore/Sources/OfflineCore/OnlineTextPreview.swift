import Foundation

/// Best-effort presentation of a JSON prefix. Never used to accept a response,
/// resolve a language, restore history, copy, or synthesize speech.
public enum OnlineTextPreview {
    public static let byteLimit = 64 * 1024
    public static func translationPrefix(_ json: String) -> String? {
        guard json.utf8.count <= byteLimit else { return nil }
        var scanner = Scanner(bytes: Array(json.utf8))
        do { try scanner.value(.root, depth: 0); scanner.spaces(); guard scanner.end else { return nil } }
        catch ScanIssue.incomplete { }
        catch { return nil }
        let text = scanner.parts.joined(separator: "\n\n")
        return text.isEmpty ? nil : text
    }

    private enum ScanIssue: Error { case incomplete, invalid }
    private enum Role { case root, blocks, block, translation, other }
    private struct Scanner {
        let bytes: [UInt8]
        var position = 0
        var parts = [String]()
        var end: Bool { position == bytes.count }
        mutating func spaces() { while !end && [9,10,13,32].contains(bytes[position]) { position += 1 } }
        mutating func peek() throws -> UInt8 { spaces(); guard !end else { throw ScanIssue.incomplete }; return bytes[position] }
        mutating func take(_ byte: UInt8) throws {
            guard try peek() == byte else { throw ScanIssue.invalid }; position += 1
        }
        mutating func value(_ role: Role, depth: Int) throws {
            guard depth <= 32 else { throw ScanIssue.invalid }
            let byte = try peek()
            if role == .root || role == .block {
                guard byte == 123 else { throw ScanIssue.invalid }
            } else if role == .blocks {
                guard byte == 91 else { throw ScanIssue.invalid }
            } else if role == .translation {
                guard byte == 34 else { throw ScanIssue.invalid }
            }
            switch byte {
            case 123: try object(role, depth: depth)
            case 91: try array(role, depth: depth)
            case 34:
                let (text, closed) = try string()
                if role == .translation { parts.append(text) }
                if !closed { throw ScanIssue.incomplete }
            default:
                // Metadata primitives are ignored, but accept only JSON values.
                let start = position
                while !end && ![9,10,13,32,44,93,125].contains(bytes[position]) { position += 1 }
                guard position > start else { throw ScanIssue.invalid }
                if end { throw ScanIssue.incomplete }
                guard (try? JSONSerialization.jsonObject(with: Data(bytes[start..<position]), options: .fragmentsAllowed)) != nil else { throw ScanIssue.invalid }
            }
        }
        mutating func object(_ role: Role, depth: Int) throws {
            try take(123)
            if try peek() == 125 { position += 1; return }
            var seen = Set<String>()
            while true {
                guard try peek() == 34 else { throw ScanIssue.invalid }
                let (key, closed) = try string()
                guard closed else { throw ScanIssue.incomplete }
                guard seen.insert(key).inserted else { throw ScanIssue.invalid }
                try take(58)
                let child: Role = role == .root && key == "blocks" ? .blocks : role == .block && key == "translation" ? .translation : .other
                try value(child, depth: depth+1)
                let byte = try peek(); position += 1
                if byte == 125 { return }
                guard byte == 44 else { throw ScanIssue.invalid }
            }
        }
        mutating func array(_ role: Role, depth: Int) throws {
            try take(91)
            if try peek() == 93 { position += 1; return }
            var count = 0
            while true {
                count += 1
                guard role != .blocks || count <= 256 else { throw ScanIssue.invalid }
                try value(role == .blocks ? .block : .other, depth: depth+1)
                let byte = try peek(); position += 1
                if byte == 93 { return }
                guard byte == 44 else { throw ScanIssue.invalid }
            }
        }
        func hex(_ start: Int) throws -> UInt16 {
            guard start + 4 <= bytes.count else { throw ScanIssue.incomplete }
            var value: UInt16 = 0
            for b in bytes[start..<start+4] {
                let digit: UInt8
                switch b {
                case 48...57: digit = b-48
                case 65...70: digit = b-55
                case 97...102: digit = b-87
                default: throw ScanIssue.invalid
                }
                value = (value << 4) | UInt16(digit)
            }
            return value
        }
        mutating func string() throws -> (String, Bool) {
            let start = position
            try take(34)
            var safe = position
            do {
                while !end {
                    let byte = bytes[position]
                    if byte == 34 {
                        position += 1
                        guard let text = try? JSONDecoder().decode(String.self, from: Data(bytes[start..<position])) else { throw ScanIssue.invalid }
                        return (text, true)
                    }
                    guard byte >= 32 else { throw ScanIssue.invalid }
                    if byte == 92 {
                        guard position+1 < bytes.count else { throw ScanIssue.incomplete }
                        let escape = bytes[position+1]
                        if escape == 117 {
                            let code = try hex(position+2)
                            position += 6
                            if (0xD800...0xDBFF).contains(code) {
                                guard position+2 <= bytes.count else { throw ScanIssue.incomplete }
                                guard bytes[position] == 92, bytes[position+1] == 117 else { throw ScanIssue.invalid }
                                let low = try hex(position+2)
                                guard (0xDC00...0xDFFF).contains(low) else { throw ScanIssue.invalid }
                                position += 6
                            } else if (0xDC00...0xDFFF).contains(code) { throw ScanIssue.invalid }
                        } else {
                            guard [34,92,47,98,102,110,114,116].contains(escape) else { throw ScanIssue.invalid }
                            position += 2
                        }
                    } else { position += 1 }
                    safe = position
                }
            } catch ScanIssue.incomplete { }
            var prefix = Data(bytes[start..<safe]); prefix.append(34)
            guard let text = try? JSONDecoder().decode(String.self, from: prefix) else { throw ScanIssue.invalid }
            return (text, false)
        }
    }
}

/// Bounded, throttled presentation of a single output-text delta sequence.
/// A nil update clears the preview; an absent update leaves the UI unchanged.
public struct OnlineTextPreviewStream: Sendable {
    public enum Update: Sendable, Equatable { case unchanged, show(String?) }
    private struct Identity: Equatable, Sendable {
        let item: String?
        let output: Int?
        let content: Int?
    }
    private var identity: Identity?
    private var buffer = ""
    private var byteCount = 0
    private var lastCheck = -Double.infinity
    private var shown: String?
    private var stopped = false
    public init() {}

    public mutating func receive(_ line: String, elapsed: Double) -> Update {
        guard !stopped, line.hasPrefix("data:"), line.contains("response.output_text.delta"),
              let object = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String:Any],
              object["type"] as? String == "response.output_text.delta",
              let delta = object["delta"] as? String, !delta.isEmpty else { return .unchanged }
        let item = object["item_id"] as? String
        let output = object["output_index"] as? Int
        let content = object["content_index"] as? Int
        if (object["item_id"] != nil && item == nil) ||
            (object["output_index"] != nil && (output == nil || output! < 0)) ||
            (object["content_index"] != nil && (content == nil || content! < 0)) {
            return stopAndClear()
        }
        let next = Identity(item: item, output: output, content: content)
        if let identity, identity != next { return stopAndClear() }
        identity = next
        let bytes = delta.utf8.count
        guard bytes <= OnlineTextPreview.byteLimit-byteCount else {
            // Freeze the bounded preview, but never stop the real response.
            stopped = true; buffer = ""; return .unchanged
        }
        byteCount += bytes; buffer += delta
        guard (shown == nil && byteCount <= 2048) || elapsed-lastCheck >= 0.1 else { return .unchanged }
        return publish(elapsed: elapsed)
    }

    /// The completion data line is not final validation. It merely flushes the
    /// last accumulated delta preview before the connection finishes.
    public mutating func flush(elapsed: Double) -> Update {
        guard !stopped else { return .unchanged }
        return publish(elapsed: elapsed)
    }

    private mutating func publish(elapsed: Double) -> Update {
        lastCheck = elapsed
        let next = OnlineTextPreview.translationPrefix(buffer)
        guard next != shown else { return .unchanged }
        shown = next
        return .show(next)
    }
    private mutating func stopAndClear() -> Update {
        stopped = true; buffer = ""; shown = nil
        return .show(nil)
    }
}
