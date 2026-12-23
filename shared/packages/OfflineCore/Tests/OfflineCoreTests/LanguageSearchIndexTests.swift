import XCTest
@testable import OfflineCore

final class LanguageSearchIndexTests: XCTestCase {
    func testPrecomputedCatalogMatchesLocalizedReferenceAndFavoriteOrdering() {
        for interface in ["ru", "en", "es", "tr"] {
            let locale = Locale(identifier: interface)
            for languages in [TranslationLanguage.online, TranslationLanguage.selectable(for: .index9B, automatic: true),
                              TranslationLanguage.supported(by: .voxNexus)] {
                func label(_ l: TranslationLanguage) -> String {
                    switch interface {
                    case "ru": return l.name
                    case "en": return l.englishName
                    default: return locale.localizedString(forLanguageCode: l.id) ?? l.englishName
                    }
                }
                let index = LanguageSearchIndex(languages: languages, interfaceLanguage: interface)
                let favorite: Set<String> = ["ru", "en", "vi"]
                for query in ["", "  ", "Russian", "рус", "vie", "tiếng", "espanol", "zh", "not-a-language"] {
                    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    let expected = languages.filter { l in
                        term.isEmpty || [label(l), l.name, l.englishName, l.nativeName, l.id].contains {
                            $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
                        }
                    }.sorted { label($0).compare(label($1), options: [.caseInsensitive], locale: locale) == .orderedAscending }
                    let groups = index.groups(query: query, favoriteIDs: favorite)
                    XCTAssertEqual(groups.favorites.map(\.id), expected.filter { favorite.contains($0.id) }.map(\.id))
                    XCTAssertEqual(groups.others.map(\.id), expected.filter { !favorite.contains($0.id) }.map(\.id))
                    XCTAssertEqual(groups.isEmpty, expected.isEmpty)
                }
                XCTAssertEqual(index.rows.map(\.title), index.rows.map { label($0.language) })
            }
        }
    }

    func testVoiceMetadataMatchesOriginalOrderingAndSearch() {
        let languages = SpeechLanguage.allCases.filter(\.hasVoice).map(TranslationLanguage.details)
        let queries = ["", "  ", "South Azerbaijani", "Deutsch", "aleman", "Almanca", "Русский", "tieng", "azb", "not-a-language"]
        for interface in ["ru", "en", "es", "tr"] {
            let locale = Locale(identifier: interface)
            func title(_ item: TranslationLanguage) -> String {
                switch interface {
                case "ru": return item.name
                case "en": return item.englishName
                default: return locale.localizedString(forLanguageCode: item.id) ?? item.englishName
                }
            }
            func reference(_ query: String) -> [String] {
                let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
                return languages.filter { item in
                    term.isEmpty || [title(item), item.name, item.englishName, item.nativeName, item.id].contains {
                        $0.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: locale) != nil
                    }
                }.sorted { title($0).compare(title($1), locale: locale) == .orderedAscending }.map(\.id)
            }
            let start = ProcessInfo.processInfo.systemUptime
            let index = LanguageSearchIndex(languages: languages, interfaceLanguage: interface, order: .localizedExact)
            let setup = ProcessInfo.processInfo.systemUptime - start
            for query in queries { XCTAssertEqual(index.matchingRows(query: query).map(\.id), reference(query), "\(interface): \(query)") }
            XCTAssertEqual(index.rows.map(\.title), index.rows.map { title($0.language) })
            // Report the repeated CPU work only; no flaky performance threshold.
            var oldCount = 0, newCount = 0
            let before = ProcessInfo.processInfo.systemUptime
            for _ in 0..<20 { for q in queries { oldCount += reference(q).count } }
            let old = ProcessInfo.processInfo.systemUptime - before
            let after = ProcessInfo.processInfo.systemUptime
            for _ in 0..<20 { for q in queries { newCount += index.matchingRows(query: q).count } }
            let new = ProcessInfo.processInfo.systemUptime - after
            XCTAssertEqual(oldCount, newCount)
            print("VOICE_INDEX_CPU", interface, "rows", languages.count, "setup_ms", setup*1000, "reference_ms", old*1000, "cached_ms", new*1000)
        }
    }

    func testSetupPreservesCatalogOrderAndExactReturnMatching() {
        let languages = TranslationLanguage.selectable(for: .index9B, automatic: true)
        let index = LanguageSearchIndex(languages: languages, interfaceLanguage: "en", order: .catalog)
        XCTAssertEqual(index.rows.map(\.id), languages.map(\.id))
        XCTAssertEqual(index.matchingRows(query: "  ").map(\.id), index.rows.map(\.id))
        let found = index.matchingRows(query: "tieng")
        XCTAssertTrue(found.contains { $0.id == "vi" })
        let vietnamese = index.rows.first { $0.id == "vi" }!
        XCTAssertTrue(index.exactMatch(vietnamese, query: "Vietnamese"))
        XCTAssertTrue(index.exactMatch(vietnamese, query: "TIENG VIET"))
        XCTAssertFalse(index.exactMatch(vietnamese, query: "viet"))
        XCTAssertEqual(vietnamese.nativeName, vietnamese.language.nativeName)
        XCTAssertFalse(index.exactMatch(vietnamese, query: ""))
    }

    func testChangingFavoritesDoesNotChangeTheCatalogOrSearchState() {
        let index = LanguageSearchIndex(languages: TranslationLanguage.online, interfaceLanguage: "en")
        let first = index.groups(query: "English", favoriteIDs: [])
        let second = index.groups(query: "English", favoriteIDs: ["en"])
        XCTAssertTrue(first.favorites.isEmpty)
        XCTAssertEqual(second.favorites.map(\.id), ["en"])
        XCTAssertEqual(Set((first.favorites+first.others).map(\.id)), Set((second.favorites+second.others).map(\.id)))
    }
}
