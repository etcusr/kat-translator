import Foundation

/// Reconstruct paragraphs for still images. Coordinates alone cannot identify arbitrary
/// document structure; use conservative line adjacency and keep lists/columns separate.
public enum ImageTextLayout {
    /// Case-sensitive identification can miss headlines among mixed-case UI labels.
    /// Normalize only the bounded detector input. Translation and export retain the OCR text.
    public static func language(in blocks: [ImageTextBlock], pair: LanguagePair?) -> SpeechLanguage? {
        let sample = TextLanguageDetection.sample(blocks.map(\.text).joined(separator: "\n"))
        var capitals = 0, letters = 0
        for c in sample where c.isLetter {
            letters += 1
            if c.isUppercase { capitals += 1 }
        }
        let text = capitals >= 6 && capitals * 3 >= letters * 2 ? sample.lowercased() : sample
        if let pair { return pair.detectSample(text) }
        return TextLanguageDetection.detectSample(text)
    }

    /// Centred captions can wrap with different left margins. Reject columns,
    /// body copy, separate headings and lines of different sizes.
    private static func continuesCaption(_ top: ImageTextBlock, _ bottom: ImageTextBlock) -> Bool {
        let a = top.box, b = bottom.box
        let height = min(a.height, b.height), gap = b.y - a.y - a.height
        let center = a.x + a.width / 2
        guard max(a.height, b.height) <= 1.25 * height,
              gap >= -0.1 * height, gap <= 0.35 * height,
              min(a.width, b.width) >= 0.32, abs(center - 0.5) <= 0.06,
              abs(center - (b.x + b.width / 2)) <= 0.015,
              top.text.last?.isLetter == true, bottom.text.first?.isLetter == true else { return false }
        return [top.text, bottom.text].allSatisfy {
            $0.contains(" ") && $0.contains(where: \.isUppercase) && !$0.contains(where: \.isLowercase)
        }
    }

    public static func paragraphs(_ input: [ImageTextBlock]) -> [ImageTextBlock] {
        let lines = input.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.box.width > 0 && $0.box.height > 0 }
            .sorted { $0.box.y == $1.box.y ? $0.box.x < $1.box.x : $0.box.y < $1.box.y }
        var output: [ImageTextBlock] = []
        var previous: ImageTextBlock?
        for line in lines {
            let text = compact(line.text)
            defer { previous = line }
            if let previous, let paragraph = output.last {
                let a = previous.box, b = line.box
                let gap = b.y - a.y - a.height
                // Compare adjacent lines, not the height of the accumulated paragraph.
                // A crop must not impose a maximum paragraph height or character count.
                // Ink bounds vary with glyphs; a lowercase-only final word can be
                // nearly half as tall without representing a different font size.
                let similarHeight = max(a.height, b.height) <= min(a.height, b.height) * 2
                let shortLineBeforeWiderLine = a.width < b.width * 0.6
                if abs(a.x - b.x) < 0.0125 || continuesCaption(previous, line),
                   gap >= -min(a.height, b.height) * 0.3,
                   gap < min(a.height, b.height) * 0.65, similarHeight,
                   !shortLineBeforeWiderLine, !startsListItem(text) {
                    let p = paragraph.box
                    let x = min(p.x, b.x), y = min(p.y, b.y)
                    output[output.count - 1] = ImageTextBlock(
                        text: join(paragraph.text, text),
                        box: ImageTextBox(x: x, y: y, width: max(p.x+p.width, b.x+b.width)-x,
                                          height: max(p.y+p.height, b.y+b.height)-y))
                    continue
                }
            }
            output.append(ImageTextBlock(text: text, box: line.box))
        }
        return output
    }

    /// OCR/model line wrapping is not a paragraph break. Only reconstructed blocks
    /// introduce paragraph spacing in the editable/copyable translation pane.
    public static func plainText(_ blocks: [TranslatedImageBlock]) -> String {
        blocks.map { compact($0.translation) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// One editable paragraph corresponds to one nonempty translated region.
    /// If paragraphs were joined or split, leave the editor intact and let the
    /// caller identify the original translation as the overlay.
    public static func applyingEdits(_ text: String?, to blocks: [TranslatedImageBlock]) -> [TranslatedImageBlock]? {
        guard let text, text != plainText(blocks) else { return blocks }
        let visible = blocks.indices.filter { !compact(blocks[$0].translation).isEmpty }
        let paragraphs = text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n").map(compact)
        guard paragraphs.count == visible.count, !paragraphs.contains("") else { return nil }
        var result = blocks
        for (index, paragraph) in zip(visible, paragraphs) {
            let block = blocks[index]
            result[index] = TranslatedImageBlock(original: block.original, translation: paragraph, box: block.box)
        }
        return result
    }

    private static func compact(_ text: String) -> String {
        // A whole page can be one region. Append tokens into one buffer
        // instead of copying the accumulated string for every word.
        var result = ""
        for word in text.split(whereSeparator: \.isWhitespace) {
            if needsSpace(result, word) { result.append(" ") }
            result.append(contentsOf: word)
        }
        return result
    }
    private static func needsSpace(_ left: String, _ right: Substring) -> Bool {
        guard let last = left.unicodeScalars.last, let first = right.unicodeScalars.first else { return false }
        return !isCJK(last) || !isCJK(first)
    }
    private static func join(_ left: String, _ right: String) -> String {
        left + (needsSpace(left, right[...]) ? " " : "") + right
    }
    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        (0x3040...0x30FF).contains(scalar.value) || (0x3400...0x9FFF).contains(scalar.value) || (0x20000...0x3134F).contains(scalar.value)
    }
    // OCR often drops the space after a bullet or a closing parenthesis.
    // A minus sign or decimal point inside an amount is not a list marker.
    private static let listMarker = try? NSRegularExpression(
        pattern: #"^(?:[•●▪◦‣]|[*–—-]\s|(?:\d+|[A-Za-z\u0410-\u044F\u0401\u0451])(?:\.\s|\)(?=\s|\p{L})))"#)
    private static func startsListItem(_ text: String) -> Bool {
        listMarker?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}

/// A short attribution and two or more centred headings can disambiguate each
/// other. Keep counters, grids, dense pages and ordinary paragraphs out.
struct ImageCaptionGroup {
    let originals: [String]
    let input: String

    init?(_ blocks: [ImageTextBlock]) {
        guard (3...12).contains(blocks.count) else { return nil }
        let rows = blocks.filter { $0.text.lazy.filter(\.isLetter).prefix(4).count == 4 }
        guard (3...5).contains(rows.count), let label = rows.first,
              label.text.contains(where: \.isLowercase), label.text.contains(where: \.isUppercase),
              rows.allSatisfy({ !$0.text.contains(where: \.isNewline) && $0.text.count <= 100 }),
              Set(rows.map(\.text)).count == rows.count else { return nil }
        var previous = label.box
        var lines = [label.text]
        for row in rows.dropFirst() {
            let b = row.box
            guard b.y >= previous.y + previous.height, b.width >= 0.32,
                  abs(b.x + b.width / 2 - 0.5) <= 0.06, b.height >= label.box.height,
                  row.text.split(separator: " ").count >= 3, row.text.contains(where: \.isUppercase),
                  !row.text.contains(where: \.isLowercase) else { return nil }
            lines.append(row.text.prefix(1) + row.text.dropFirst().lowercased())
            previous = b
        }
        originals = rows.map(\.text)
        input = lines.joined(separator: "\n")
    }

    /// Reject missing or duplicate lines and digits moved between lines. Neither the originals nor the
    /// overlay rectangles change. Fall back to independent blocks on rejection.
    func aligned(_ output: String) -> [String]? {
        let lines = output.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.count == originals.count, Set(lines.map { $0.lowercased() }).count == lines.count else { return nil }
        for (original, line) in zip(originals, lines) {
            guard line.contains(where: \.isLetter),
                  original.filter(\.isNumber) == line.filter(\.isNumber) else { return nil }
        }
        return [lines[0]] + lines.dropFirst().map { $0.uppercased() }
    }
}

public enum ImageReadingOrder: String, CaseIterable, Sendable {
    case standard, table, columns

    public var title: String {
        switch self {
        case .standard: L10n.text("Обычный порядок")
        case .table: L10n.text("Таблица по строкам")
        case .columns: L10n.text("Две колонки")
        }
    }
}

public extension ImageTextLayout {
    /// Explicit LTR still-image modes. A recognized layout is only a
    /// permutation of the original blocks. nil means the caller must keep
    /// its existing ordinary grouping, not a partially reordered document.
    static func structuredBlocks(_ input: [ImageTextBlock], order: ImageReadingOrder) -> [ImageTextBlock]? {
        guard order != .standard, (6...256).contains(input.count),
              input.allSatisfy({ block in
                  let b = block.box
                  return b.x.isFinite && b.y.isFinite && b.width.isFinite && b.height.isFinite &&
                      b.width > 0 && b.height > 0 &&
                      !block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                      !block.text.unicodeScalars.contains(where: unsupportedReadingDirection)
              }) else { return nil }

        switch order {
        case .standard: return nil
        case .table: return shortGridRows(input) ?? tableOrder(input)
        case .columns: return columnOrder(input)
        }
    }

    /// Small, complete two-cell rows can have differently sized glyph bounds.
    /// Keep a strict geometry and script gate: do not infer tables from prose,
    /// numbers alone, separate columns, or scripts whose direction is uncertain.
    static func shortGridRows(_ input: [ImageTextBlock]) -> [ImageTextBlock]? {
        guard (6...256).contains(input.count), input.count.isMultiple(of: 2) else { return nil }
        var hasLetter = false
        for block in input {
            let b = block.box, text = block.text
            guard !text.isEmpty, text.utf16.count <= 32, !text.contains(where: \.isWhitespace),
                  b.x.isFinite, b.y.isFinite, b.width.isFinite, b.height.isFinite,
                  b.width > 0, b.height > 0 else { return nil }
            for scalar in text.unicodeScalars {
                if unsupportedReadingDirection(scalar) { return nil }
                if scalar.properties.isAlphabetic {
                    switch scalar.value {
                    case 0x0041...0x024F, 0x0370...0x052F, 0x1E00...0x1FFF, 0xA640...0xA69F:
                        hasLetter = true
                    default: return nil
                    }
                }
            }
        }
        guard hasLetter else { return nil }
        let sorted = input.sorted { $0.box.y == $1.box.y ? byX($0, $1) : $0.box.y < $1.box.y }
        var left: [ImageTextBlock] = [], right: [ImageTextBlock] = []
        var previousBottom = 0.0
        for i in stride(from: 0, to: sorted.count, by: 2) {
            let a = sorted[i], b = sorted[i+1]
            let top = min(a.box.y, b.box.y)
            let bottom = max(a.box.y+a.box.height, b.box.y+b.box.height)
            let overlap = min(a.box.y+a.box.height, b.box.y+b.box.height) - max(a.box.y,b.box.y)
            guard top >= previousBottom, overlap >= max(a.box.height,b.box.height)*0.5 else { return nil }
            previousBottom = bottom
            if a.box.x < b.box.x { left.append(a); right.append(b) }
            else { left.append(b); right.append(a) }
        }
        func aligned(_ column: [ImageTextBlock]) -> Bool {
            let starts = column.map { $0.box.x }, ends = column.map { $0.box.x+$0.box.width }
            return min(starts.max()!-starts.min()!, ends.max()!-ends.min()!) < 0.025
        }
        guard left.map({ $0.box.x+$0.box.width }).max()! < right.map({ $0.box.x }).min()!,
              aligned(left), aligned(right) else { return nil }
        return zip(left, right).flatMap { [$0.0, $0.1] }
    }

    private static func centerY(_ b: ImageTextBlock) -> Double { b.box.y + b.box.height / 2 }

    private static func byY(_ a: ImageTextBlock, _ b: ImageTextBlock) -> Bool {
        let ay = centerY(a), by = centerY(b)
        if ay != by { return ay < by }
        return byX(a, b)
    }

    private static func byX(_ a: ImageTextBlock, _ b: ImageTextBlock) -> Bool {
        if a.box.x != b.box.x { return a.box.x < b.box.x }
        if a.box.y != b.box.y { return a.box.y < b.box.y }
        if a.box.width != b.box.width { return a.box.width < b.box.width }
        if a.box.height != b.box.height { return a.box.height < b.box.height }
        return a.text < b.text
    }

    private static func median(_ values: [Double]) -> Double {
        let v = values.sorted()
        return v.count.isMultiple(of: 2) ? (v[v.count / 2 - 1] + v[v.count / 2]) / 2 : v[v.count / 2]
    }

    private static func nonoverlappingVertically(_ lines: [ImageTextBlock]) -> Bool {
        zip(lines, lines.dropFirst()).allSatisfy { a, b in
            a.box.y + a.box.height <= b.box.y
        }
    }

    /// Receipts may have multiword names and right-aligned amounts. Only
    /// the explicit table mode accepts this wider class of two-column rows.
    /// The first complete row can contain headings instead of prices.
    private static func priceRows(_ grid: ArraySlice<[ImageTextBlock]>) -> Bool {
        guard let first = grid.first else { return false }
        let start = first[0].box.x
        let ends = grid.map { $0[1].box.x + $0[1].box.width }
        let starts = grid.map { $0[1].box.x }
        guard starts.min()! - start >= 0.08,
              grid.allSatisfy({ abs($0[0].box.x - start) <= 0.035 }),
              min(starts.max()! - starts.min()!, ends.max()! - ends.min()!) < 0.025,
              grid.map({ $0[0].box.x + $0[0].box.width }).max()! < starts.min()! else { return false }
        for row in grid.dropFirst() {
            let value = row[1].text.unicodeScalars.drop(while: {
                $0.properties.isWhitespace || $0.properties.generalCategory == .currencySymbol || "+-−".unicodeScalars.contains($0)
            })
            guard row[0].text.contains(where: \.isLetter), value.first?.properties.generalCategory == .decimalNumber else { return false }
        }
        return true
    }

    private static func tableOrder(_ input: [ImageTextBlock]) -> [ImageTextBlock]? {
        var rows: [[ImageTextBlock]] = []
        for block in input.sorted(by: byY) {
            if let row = rows.last,
               abs(centerY(block) - median(row.map(centerY))) <= 0.45 * min(block.box.height, median(row.map { $0.box.height })) {
                guard row.count < 8 else { return nil }
                rows[rows.count - 1].append(block)
            } else {
                rows.append([block])
            }
        }
        rows = rows.map { $0.sorted(by: byX) }
        let multi = rows.indices.filter { rows[$0].count > 1 }
        guard multi.count >= 3, let first = multi.first, let last = multi.last,
              multi.count == last - first + 1,
              first <= 1, rows.count - last - 1 <= 1 else { return nil }
        let anchors = rows[first].map { $0.box.x }
        let grid = rows[first...last]
        guard grid.allSatisfy({ $0.count == anchors.count }) else { return nil }
        if anchors.count == 2 {
            guard priceRows(grid) else { return nil }
        } else {
            guard zip(anchors, anchors.dropFirst()).allSatisfy({ $1 - $0 >= 0.08 }) else { return nil }
            for row in grid {
                guard zip(row, anchors).allSatisfy({ abs($0.box.x - $1) <= 0.035 }),
                      zip(row, row.dropFirst()).allSatisfy({ $0.box.x + $0.box.width <= $1.box.x }) else { return nil }
            }
        }
        // Reject vertically overlapping bands and any incomplete middle row.
        for (a, b) in zip(rows, rows.dropFirst()) {
            guard let bottom = a.map({ $0.box.y + $0.box.height }).max(),
                  let top = b.map({ $0.box.y }).min(), bottom <= top else { return nil }
        }
        return rows.flatMap { $0 }
    }

    private static func columnOrder(_ input: [ImageTextBlock]) -> [ImageTextBlock]? {
        let ordered = input.sorted(by: byX)
        var right = ordered[0].box.x + ordered[0].box.width
        var gaps: [Int] = []
        for i in 1..<ordered.count {
            let b = ordered[i].box
            if b.x - right >= 0.08, i >= 3, ordered.count - i >= 3 { gaps.append(i) }
            right = max(right, b.x + b.width)
        }
        guard gaps.count == 1, let split = gaps.first else { return nil }
        let left = ordered[..<split].sorted(by: byY)
        let other = ordered[split...].sorted(by: byY)
        guard nonoverlappingVertically(left), nonoverlappingVertically(other),
              let a = left.first, let b = left.last, let c = other.first, let d = other.last else { return nil }
        let overlap = min(b.box.y + b.box.height, d.box.y + d.box.height) - max(a.box.y, c.box.y)
        guard overlap >= 2 * median(input.map { $0.box.height }) else { return nil }
        return left + other
    }

    private static func unsupportedReadingDirection(_ scalar: Unicode.Scalar) -> Bool {
        // Conservative rejection of RTL scripts and explicit bidi controls.
        // This is not a general Unicode direction classifier.
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF,
             0x10800...0x10FFF, 0x1E800...0x1EEFF,
             0x200E...0x200F, 0x202A...0x202E, 0x2066...0x2069: true
        default: false
        }
    }
}
