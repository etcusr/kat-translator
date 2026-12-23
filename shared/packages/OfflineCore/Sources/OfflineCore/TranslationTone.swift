import Foundation

/// A trusted option, kept outside the user text. Fixed translation engines
/// (including VoxNexus) must never be given an instruction as source text.
public enum TranslationTone: String, CaseIterable, Sendable {
    case natural, conversational, polite, business, friendly, literal
    public static let preferenceKey = "translationTone"

    public static func saved(in defaults: UserDefaults) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .natural
    }

    public static func selected(for access: TranslationAccess, in defaults: UserDefaults = .standard) -> Self {
        access == .online ? saved(in: defaults) : .natural
    }

    var instruction: String? {
        switch self {
        case .natural: return nil
        case .conversational: return "Use idiomatic everyday speech and short, informal phrasing."
        case .polite: return "Use courteous wording and culturally appropriate respectful forms of address."
        case .business: return "Use concise, professional business language. Avoid slang."
        case .friendly: return "Use warm, friendly language. Do not invent greetings or emoji."
        case .literal: return "Translate as literally as grammatical usage permits. Keep the original phrasing and order where possible."
        }
    }
}
