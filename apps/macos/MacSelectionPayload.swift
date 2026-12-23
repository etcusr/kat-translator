import AppKit
import Foundation
import libxml2

/// Read only the pasteboard the source app gives Kat via Services. Never read or
/// change the general clipboard to acquire a selection.
@MainActor enum MacSelectionPayload {
    private static let maximumRichBytes = 2 * 1024 * 1024
    private static let indent = try? NSRegularExpression(pattern: #"(?<=[。！？])(?:[\u0020\u0009\u00a0]*[\u3000\u2003]+|[\u0020\u00a0]{2,})"#)

    static func nonblank(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }

    private static func layout(_ text: String) -> String {
        // Explicit web-page indentation is a structural signal even when a
        // provider omitted newlines. Never infer breaks from punctuation alone.
        guard let indent else { return text }
        return indent.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "\n\n")
    }

    private static func identity(_ text: String) -> String {
        String(text.filter { !$0.isWhitespace })
    }

    /// Offsets count non-whitespace characters, not UTF-16 offsets: rich text
    /// can carry the same selection with different spacing or CRLF separators.
    private static func breaks(_ value: String) -> [Int:Int] {
        var offset = 0, pending = 0, result: [Int:Int] = [:]
        for character in value {
            if character.isNewline { pending += 1 }
            else if !character.isWhitespace {
                if offset > 0 && pending > 0 { result[offset] = pending }
                pending = 0; offset += 1
            }
        }
        return result
    }

    /// Prefer trustworthy richer structure, retaining the original words and
    /// spacing from plain text. An HTML/RTF fragment with different content
    /// is not an eligible substitute for the selected text.
    static func best(plain: String?, candidates: [String]) -> String? {
        let eligible = candidates.compactMap(nonblank).map(layout)
        guard let base = nonblank(plain).map(layout) ?? eligible.first else { return nil }
        let content = identity(base)
        var boundaries = breaks(base)
        let baseScore = (boundaries.count, boundaries.values.reduce(0, +))
        let richest = eligible.filter { identity($0) == content }.map(breaks).max {
            ($0.count, $0.values.reduce(0,+)) < ($1.count, $1.values.reduce(0,+))
        }
        if let richest, (richest.count, richest.values.reduce(0,+)) > baseScore {
            for (offset, count) in richest { boundaries[offset] = max(count, boundaries[offset] ?? 0) }
        }
        guard !boundaries.isEmpty else { return base }
        var result = "", gap = "", offset = 0
        for character in base {
            if character.isWhitespace { gap.append(character); continue }
            if let count = boundaries[offset] { result += String(repeating: "\n", count: count) }
            else { result += gap }
            gap = ""; result.append(character); offset += 1
        }
        return result + gap
    }

    static func read(_ board: NSPasteboard) -> String? {
        let items = board.readObjects(forClasses: [NSString.self], options: nil) as? [String] ?? []
        let plain = items.count > 1 ? items.joined(separator: "\n\n") :
            board.string(forType: .string) ?? board.string(forType: .init("NSStringPboardType"))
        var candidates: [String] = []
        if let type = board.availableType(from: [.html, .init("NSHTMLPboardType")]),
           let data = board.data(forType: type), let text = htmlText(data) { candidates.append(text) }
        if let type = board.availableType(from: [.rtf, .init("NSRTFPboardType")]),
           let data = board.data(forType: type), data.count <= maximumRichBytes,
           let text = NSAttributedString(rtf: data, documentAttributes: nil)?.string { candidates.append(text) }
        return best(plain: plain, candidates: candidates)
    }

    /// Parse only text and block boundaries from HTML; libxml is used without
    /// network fetching, entity substitution, scripts, rendering or external CSS.
    static func htmlText(_ html: Data) -> String? {
        guard !html.isEmpty, html.count <= maximumRichBytes else { return nil }
        let options = Int32(HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue |
                            HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_COMPACT.rawValue)
        let document = html.withUnsafeBytes { bytes in
            htmlReadMemory(bytes.baseAddress?.assumingMemoryBound(to: CChar.self), Int32(html.count), nil, "UTF-8", options)
        }
        guard let document else { return nil }
        defer { xmlFreeDoc(document) }
        guard let root = xmlDocGetRootElement(document) else { return nil }
        let paragraphs: Set<String> = ["p", "div", "section", "article", "blockquote", "h1", "h2", "h3", "h4", "h5", "h6", "pre", "address"]
        let lines: Set<String> = ["li", "tr", "dt", "dd"]
        let ignored: Set<String> = ["head", "script", "style", "noscript", "template", "svg", "object", "iframe"]
        var result = "", visited = 0, valid = true
        func boundary(_ count: Int, repeatBreak: Bool = false) {
            while result.last == " " { result.removeLast() }
            guard !result.isEmpty else { return }
            let existing = result.reversed().prefix(while: \.isNewline).count
            let add = repeatBreak ? 1 : max(0, count - existing)
            result += String(repeating: "\n", count: add)
        }
        func append(_ text: String, preformatted: Bool) {
            if preformatted { result += text; return }
            for character in text {
                if character.isWhitespace {
                    if let last = result.last, !last.isWhitespace { result.append(" ") }
                } else { result.append(character) }
            }
        }
        func visit(_ first: xmlNodePtr?, depth: Int, preformatted: Bool = false) {
            guard depth <= 128 else { valid = false; return }
            var current = first
            while let node = current, valid {
                visited += 1
                guard visited <= 50_000, result.utf8.count <= maximumRichBytes else { valid = false; return }
                let value = node.pointee
                if value.type == XML_TEXT_NODE || value.type == XML_CDATA_SECTION_NODE {
                    if let content = value.content { append(String(cString: content), preformatted: preformatted) }
                } else if value.type == XML_ELEMENT_NODE, let name = value.name {
                    let tag = String(cString: name).lowercased()
                    if !ignored.contains(tag) {
                        if tag == "br" { boundary(1, repeatBreak: true) }
                        else {
                            let count = paragraphs.contains(tag) ? 2 : lines.contains(tag) ? 1 : 0
                            if count > 0 { boundary(count) }
                            visit(value.children, depth: depth+1, preformatted: preformatted || tag == "pre")
                            if count > 0 { boundary(count) }
                            else if ["td", "th"].contains(tag), result.last?.isWhitespace == false { result.append(" ") }
                        }
                    }
                }
                current = value.next
            }
        }
        visit(root, depth: 0)
        return valid ? nonblank(result.trimmingCharacters(in: .whitespacesAndNewlines)) : nil
    }
}
