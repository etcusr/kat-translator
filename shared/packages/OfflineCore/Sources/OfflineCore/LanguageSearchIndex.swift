import Foundation

/// Snapshot only immutable catalog metadata; installed model/voice readiness
/// and the selected/favorite IDs remain live UI state.
public struct LanguageSearchIndex: Sendable {
    public enum Order: Sendable { case localized, localizedExact, catalog }
    public struct Row: Identifiable, Sendable {
        public let language: TranslationLanguage
        public let title: String
        public let subtitle: String
        public let nativeName: String
        fileprivate let searchNames: [String]
        public var id: String { language.id }
    }
    public struct Groups: Sendable {
        public let favorites: [Row]
        public let others: [Row]
        public var isEmpty: Bool { favorites.isEmpty && others.isEmpty }
    }
    public let rows: [Row]
    public let locale: Locale

    public init(languages: [TranslationLanguage], interfaceLanguage: String, order: Order = .localized) {
        let locale = Locale(identifier: interfaceLanguage)
        self.locale = locale
        let items = languages.map { language in
            let title: String
            switch interfaceLanguage {
            case "ru": title = language.name
            case "en": title = language.englishName
            default: title = locale.localizedString(forLanguageCode: language.id) ?? language.englishName
            }
            let native = language.nativeName
            return Row(language: language, title: title,
                       subtitle: interfaceLanguage == "ru" ? language.englishName : native,
                       nativeName: native, searchNames: [title, language.name, language.englishName, native, language.id])
        }
        switch order {
        case .catalog: rows = items
        case .localized:
            rows = items.sorted { $0.title.compare($1.title, options: [.caseInsensitive], locale: locale) == .orderedAscending }
        case .localizedExact:
            // Preserve the established voice-settings sort order exactly.
            rows = items.sorted { $0.title.compare($1.title, locale: locale) == .orderedAscending }
        }
    }

    /// The setup wizard retains its original catalog order, while model and
    /// translation lists use their original localized ordering.
    public func matchingRows(query: String) -> [Row] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return rows }
        return rows.filter { contains($0, search: term) }
    }
    public func exactMatch(_ row: Row, query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return !term.isEmpty && row.searchNames.contains {
            $0.compare(term, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) == .orderedSame
        }
    }
    private func contains(_ row: Row, search: String) -> Bool {
        row.searchNames.contains {
            $0.range(of: search, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
        }
    }

    /// No locale lookups or sorting on scroll or a search keystroke.
    public func groups(query: String, favoriteIDs: Set<String>) -> Groups {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var favorite: [Row] = [], other: [Row] = []
        for row in rows where search.isEmpty || contains(row, search: search) {
            if favoriteIDs.contains(row.id) { favorite.append(row) } else { other.append(row) }
        }
        return Groups(favorites: favorite, others: other)
    }
}
