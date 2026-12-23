import Foundation

/// Preserve unambiguous three-place decimals for Vox Russian -> English.
/// Only change a complete inference input with one explicit grouped amount.
/// The UI, history, and review continue to receive the original text.
enum VoxDecimalInput {
    private static let grouped = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{N}.,:/+\-])([+-]?[1-9][0-9]{0,2}(?:[ \u00A0\u202F][0-9]{3})+,[0-9]{3})(?=[ \u00A0\u202F]+(?:кг|км|л|м|EUR)(?![\p{L}\p{N}/]))"#)
    private static let identifierCue = try! NSRegularExpression(
        pattern: #"(?i)(?:[#№]|\b(?:номер|код|артикул)\h*[:#№]?)\h*$"#)

    static func prepare(_ text: String, source: SpeechLanguage, target: SpeechLanguage,
                        completeInput: Bool = true) -> String {
        guard completeInput, source == .russian, target == .english, text.contains(",") else { return text }
        let ns = text as NSString
        let matches = grouped.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count == 1, let match = matches.first else { return text }
        let prefix = ns.substring(to: match.range.location)
        let suffix = ns.substring(from: NSMaxRange(match.range))
        // Do not infer the meaning of number lists, identifiers, or a suffix of
        // a malformed grouping. Leave every other numeric field alone.
        guard (prefix + suffix).range(of: #"[0-9]"#, options: .regularExpression) == nil,
              identifierCue.firstMatch(in: prefix, range: NSRange(prefix.startIndex..., in: prefix)) == nil
        else { return text }
        let amount = ns.substring(with: match.range).filter { $0 != " " && $0 != "\u{00A0}" && $0 != "\u{202F}" }
        return ns.replacingCharacters(in: match.range, with: amount)
    }
}
