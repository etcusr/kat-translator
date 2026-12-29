import SwiftUI
import OfflineCore
struct HistoryView: View {
    @ObservedObject var history: HistoryModel
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif
    @State private var share: SharedAudio?
    @State private var openedImage: (id: UUID, url: URL)?
    @State private var deleting: HistoryEntry?
    @State private var expanded = Set<UUID>()
    #if os(macOS)
    @State private var query = ""
    @State private var results: HistorySearch.Results?
    #endif

    var body: some View {
        #if os(macOS)
        let search = HistorySearch(query: query, entries: history.entries)
        let current = results?.request == search ? results : nil
        let visible = search.query.isEmpty ? history.entries : (current?.visible ?? [])
        #else
        let visible = history.entries
        #endif
        NavigationStack {
            List {
                if let error = history.error { Text(error).foregroundStyle(.orange) }
                #if os(macOS)
                if history.entries.isEmpty && history.error != nil { emptyHistory }
                #else
                if history.entries.isEmpty { emptyHistory }
                #endif
                ForEach(visible) { entry in
                    #if os(macOS)
                    Section { desktopEntry(entry, match: current?.matches[entry.id]) }
                    #else
                    Section {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline) {
                                entryHeading(entry).fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 12)
                                entryDate(entry).fixedSize(horizontal: true, vertical: false)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                entryHeading(entry)
                                entryDate(entry)
                            }
                        }
                        if entry.hasImage { imageActions(entry) }
                        if let text = entry.text {
                            mobileText(text, entry: entry)
                        } else { Text(L10n.text("Текст не сохранён или удалён по настройкам хранения")).font(.caption).foregroundStyle(.secondary) }
                        if entry.hasAudio {
                            PlaybackControls(active: history.playingID == entry.id, paused: history.isPaused,
                                disabled: false, speed: history.playbackSpeed, startLabel: L10n.text("Послушать"),
                                identifier: "history.playback." + entry.id.uuidString,
                                start: { Task { await history.play(entry) } }, stop: history.stopPlayback,
                                pauseResume: history.togglePause, selectSpeed: history.setPlaybackSpeed)
                                .buttonStyle(.borderless)
                            Button { Task { if let url = await history.shareURL(entry.id) { share = SharedAudio(url: url) } } } label: {
                                Label(entry.kind == .originalRecording ? L10n.text("Поделиться записью оригинала") : L10n.text("Поделиться озвучкой"), systemImage: "square.and.arrow.up")
                            }.accessibilityIdentifier("history.shareAudio." + entry.id.uuidString)
                        }
                        Button(L10n.text("Удалить запись"), role: .destructive) { deleting = entry }
                            .accessibilityIdentifier("history.delete." + entry.id.uuidString)
                    }
                    #endif
                }
            }
                #if os(macOS)
                .task(id: search) {
                    guard !search.query.isEmpty else { results = nil; return }
                    do {
                        try await Task.sleep(for: .milliseconds(130))
                        let hits = try await search.find()
                        try Task.checkCancellation()
                        results = hits
                    } catch is CancellationError { }
                    catch { history.error = error.localizedDescription }
                }
                .overlay {
                    if history.entries.isEmpty && history.error == nil {
                        emptyHistory
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    } else if current?.visible.isEmpty == true && history.error == nil && !search.query.isEmpty {
                        ContentUnavailableView.search
                            .accessibilityIdentifier("history.noMatches")
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if !history.entries.isEmpty { searchBar(filtering: !search.query.isEmpty, current: current) }
                }
                #endif
                .katScreenSurface().katPanelTypography().navigationTitle(L10n.text("История переводов"))
                #if os(iOS)
                .navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic)
                #endif
                .katDoneToolbar { dismiss() }
                .task { await history.refresh() }
                .onDisappear { history.stopPlayback() }
                .sheet(item: Binding(get: { share }, set: { value in if let value { share = value } else { clearShare() } })) { item in AudioShareSheet(item: item, done: clearShare) }
                .confirmationDialog(L10n.text("Удалить эту запись и сохранённые файлы?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                    Button(L10n.text("Удалить"), role: .destructive) { if let entry = deleting { Task { await history.remove(entry) } }; deleting = nil }
                }
        }.katSheetClose(identifier: "history.close") { dismiss() }
            .katTextReader(isPresented: Binding(get: { openedImage != nil }, set: { if !$0 { closeImage() } })) {
                if let openedImage {
                    HistoryImageReader(url: openedImage.url, close: closeImage)
                }
            }


    }
    private var emptyHistory: some View {
        ContentUnavailableView(L10n.text("История пока пуста"), systemImage: "clock",
            description: Text(L10n.text("Сохранение текста, аудио и изображений можно включить в настройках.")))
            .accessibilityIdentifier("history.empty")
    }
    #if os(iOS)
    private func entryHeading(_ entry: HistoryEntry) -> some View {
        Text(entryTitle(entry)).font(.subheadline.weight(.semibold))
    }

    private func entryDate(_ entry: HistoryEntry) -> some View {
        Text(entry.createdAt, format: .dateTime.day().month().hour().minute())
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private func mobileText(_ text: HistoryText, entry: HistoryEntry) -> some View {
        let key = entry.id.uuidString
        let full = expanded.contains(entry.id)
        if HistoryPreview.isLong(text.original) || (!entry.isOriginalAudio && HistoryPreview.isLong(text.translation)) {
            Button {
                if full { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
            } label: {
                Label(full ? L10n.text("Свернуть") : L10n.text("Показать полностью"),
                      systemImage: full ? "chevron.up" : "chevron.down")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("history.expand." + key)
            .accessibilityValue(full ? L10n.text("Развёрнуто") : L10n.text("Свёрнуто"))
        }
        mobileField(text.original, full: full)
            .foregroundStyle(entry.isOriginalAudio ? .primary : .secondary)
            .accessibilityIdentifier("history.original." + key)
        if !entry.isOriginalAudio {
            mobileField(text.translation, full: full)
                .accessibilityIdentifier("history.translation." + key)
            CopyTextButton(text: text.translation, title: L10n.text("Скопировать перевод"), showsTitle: true)
                .accessibilityIdentifier("history.copyTranslation." + key)
        }
        CopyTextButton(text: text.original, title: L10n.text("Скопировать оригинал"), showsTitle: true)
            .accessibilityIdentifier("history.copyOriginal." + key)
    }

    @ViewBuilder private func mobileField(_ value: String, full: Bool) -> some View {
        if full || !HistoryPreview.isLong(value) {
            Text(verbatim: value).textSelection(.enabled)
        } else {
            // Selection is enabled only for complete text. Copy buttons always use the full strings.
            Text(verbatim: HistoryPreview.text(value)).lineLimit(4)
        }
    }
    #endif
    #if os(macOS)
    private func searchBar(filtering: Bool, current: HistorySearch.Results?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(L10n.text("Оригинал") + " / " + L10n.text("Перевод"), text: $query)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("history.search")
            if !query.isEmpty {
                if let current {
                    Text(verbatim: "\(current.visible.count) / \(history.entries.count)")
                        .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                } else if filtering {
                    ProgressView().controlSize(.small)
                }
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(L10n.text("Отмена"))
                    .accessibilityIdentifier("history.clearSearch")
            }
            if filtering, let id = history.playingID, current?.matches[id] == nil {
                // Keep pause and stop reachable when a filter hides the playing row.
                PlaybackControls(active: true, paused: history.isPaused, disabled: false,
                    speed: history.playbackSpeed, startLabel: L10n.text("Послушать"),
                    identifier: "history.playback." + id.uuidString,
                    start: {}, stop: history.stopPlayback, pauseResume: history.togglePause,
                    selectSpeed: history.setPlaybackSpeed)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .padding(.leading, 16).padding(.trailing, 54).padding(.vertical, 8)
    }
    private func desktopEntry(_ entry: HistoryEntry, match: HistorySearch.Match?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(entryTitle(entry))
                    .font(AppPlatform.panelHeading)
                Spacer(minLength: 16)
                Text(entry.createdAt, format: .dateTime.day().month().hour().minute())
                    .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            }
            if entry.hasImage { imageActions(entry) }
            if let text = entry.text {
                let full = expanded.contains(entry.id)
                if HistoryPreview.isLong(text.original) || HistoryPreview.isLong(text.translation) {
                    Button {
                        if full { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
                    } label: {
                        Label(full ? L10n.text("Свернуть") : L10n.text("Показать полностью"), systemImage: full ? "chevron.up" : "chevron.down")
                    }.buttonStyle(.borderless)
                        .accessibilityIdentifier("history.expand." + entry.id.uuidString)
                        .accessibilityValue(full ? "expanded" : "collapsed")
                }
                Text(verbatim: full ? text.original : (match?.original ?? HistoryPreview.text(text.original)))
                    .font(.system(size: 16)).lineSpacing(3)
                    .foregroundStyle(entry.isOriginalAudio ? .primary : .secondary).textSelection(.enabled)
                    .accessibilityIdentifier("history.original." + entry.id.uuidString)
                if !entry.isOriginalAudio {
                    Text(verbatim: full ? text.translation : (match?.translation ?? HistoryPreview.text(text.translation)))
                        .font(.system(size: 16)).lineSpacing(3)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("history.translation." + entry.id.uuidString)
                }
            } else {
                Text(L10n.text("Текст не сохранён или удалён по настройкам хранения"))
                    .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        if let text = entry.text { copyButtons(text, translation: !entry.isOriginalAudio) }
                        mediaButtons(entry)
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) {
                        if let text = entry.text { HStack(spacing: 12) { copyButtons(text, translation: !entry.isOriginalAudio) } }
                        HStack(spacing: 12) { mediaButtons(entry) }
                    }
                }
                Spacer(minLength: 0)
                deleteButton(entry)
            }.accessibilityIdentifier("history.actions." + entry.id.uuidString)
        }.padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder private func mediaButtons(_ entry: HistoryEntry) -> some View {
        if entry.hasAudio {
            PlaybackControls(active: history.playingID == entry.id, paused: history.isPaused,
                disabled: false, speed: history.playbackSpeed, startLabel: L10n.text("Послушать"),
                identifier: "history.playback." + entry.id.uuidString,
                start: { Task { await history.play(entry) } }, stop: history.stopPlayback,
                pauseResume: history.togglePause, selectSpeed: history.setPlaybackSpeed)
                .buttonStyle(.borderless)
            Button { Task { if let url = await history.shareURL(entry.id) { share = SharedAudio(url: url) } } } label: {
                Label(entry.kind == .originalRecording ? L10n.text("Поделиться записью оригинала") : L10n.text("Поделиться озвучкой"), systemImage: "square.and.arrow.up")
            }.accessibilityIdentifier("history.shareAudio." + entry.id.uuidString)
        }
        if entry.hasImage { imageShareButton(entry.id) }
    }
    private func deleteButton(_ entry: HistoryEntry) -> some View {
        Button(role: .destructive) { deleting = entry } label: { Image(systemName: "trash") }
            .buttonStyle(.borderless).help(L10n.text("Удалить запись"))
            .accessibilityLabel(L10n.text("Удалить запись"))
            .accessibilityIdentifier("history.delete." + entry.id.uuidString)
    }
    @ViewBuilder private func copyButtons(_ text: HistoryText, translation: Bool) -> some View {
        if translation { CopyTextButton(text: text.translation, title: L10n.text("Скопировать перевод"), showsTitle: true) }
        CopyTextButton(text: text.original, title: L10n.text("Скопировать оригинал"), showsTitle: true)
    }
    #endif
    private func entryTitle(_ entry: HistoryEntry) -> String {
        if entry.kind == .originalRecording { return L10n.text("Запись оригинала") + " · " + TranslationLanguage.name(entry.source.rawValue) }
        if entry.kind == .originalSpeech { return L10n.text("Озвучка оригинала") + " · " + TranslationLanguage.name(entry.source.rawValue) }
        let prefix = entry.kind == .imageTranslation ? L10n.text("Изображение") + " · " : ""
        return prefix + TranslationLanguage.name(entry.source.rawValue) + " → " + TranslationLanguage.name(entry.target.rawValue)
    }
    private func imageActions(_ entry: HistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                Task { if let url = await history.imageURL(entry.id) { openedImage = (entry.id, url) } }
            } label: {
                HistoryImageThumbnail(id: entry.id, store: history.store)
            }.buttonStyle(.plain).accessibilityLabel(L10n.text("Открыть изображение"))
                .accessibilityIdentifier("history.image." + entry.id.uuidString)
            #if os(iOS)
            imageShareButton(entry.id)
            #endif
        }
    }
    private func imageShareButton(_ id: UUID) -> some View {
        Button { shareImage(id) } label: {
            Label(L10n.text("Поделиться изображением"), systemImage: "square.and.arrow.up")
        }.accessibilityIdentifier("history.shareImage." + id.uuidString)
    }
    private func shareImage(_ id: UUID) {
        Task { if let url = await history.imageURL(id) { share = SharedAudio(url: url) } }
    }
    private func closeImage() {
        if let openedImage { try? FileManager.default.removeItem(at: openedImage.url) }
        openedImage = nil
    }
    private func clearShare() { if let share { try? FileManager.default.removeItem(at: share.url) }; share = nil }
}

/// Presentation only. Stored text, clipboard and audio sharing always use the full entry.
enum HistoryPreview {
    static let limit = 240
    static func isLong(_ value: String) -> Bool {
        var lines = 1
        for (index, character) in value.enumerated() {
            if index >= limit { return true }
            if character.isNewline {
                lines += 1
                if lines > 3 { return true }
            }
        }
        return false
    }
    static func text(_ value: String) -> String {
        guard isLong(value) else { return value }
        // A pasted document may contain thousands of lines. Stop at the
        // first omitted character, preserving grapheme clusters and full copy.
        var preview = "", count = 0, pendingSpace = false
        for character in value {
            if character.isWhitespace {
                pendingSpace = count > 0
                continue
            }
            if count == limit { return preview + "…" }
            if pendingSpace {
                preview.append(" ")
                count += 1
                pendingSpace = false
                if count == limit { return preview + "…" }
            }
            preview.append(character)
            count += 1
        }
        return preview
    }
}

#if os(macOS)
/// Search the full text off the main actor. A result refers to its source
/// snapshot so removals and retention changes invalidate old snippets.
struct HistorySearch: Equatable, Sendable {
    struct Match: Sendable {
        let original: String?
        let translation: String?
    }
    struct Results: Sendable {
        let request: HistorySearch
        var visible: [HistoryEntry] = []
        var matches: [UUID: Match] = [:]
    }
    let query: String
    let entries: [HistoryEntry]

    init(query: String, entries: [HistoryEntry]) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.entries = self.query.isEmpty ? [] : entries
    }

    nonisolated func find() async throws -> Results {
        var result = Results(request: self)
        for entry in entries {
            try Task.checkCancellation()
            guard let text = entry.text else { continue }
            let original = snippet(text.original)
            let translation = entry.isOriginalAudio ? nil : snippet(text.translation)
            if original != nil || translation != nil {
                result.visible.append(entry)
                result.matches[entry.id] = Match(original: original, translation: translation)
            }
        }
        return result
    }

    private func snippet(_ text: String) -> String? {
        guard let range = text.localizedStandardRange(of: query) else { return nil }
        let firstEnd = text.index(text.startIndex, offsetBy: HistoryPreview.limit, limitedBy: text.endIndex) ?? text.endIndex
        if range.upperBound <= firstEnd { return HistoryPreview.text(text) }
        let start = text.index(range.lowerBound, offsetBy: -48, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(start, offsetBy: HistoryPreview.limit, limitedBy: text.endIndex) ?? text.endIndex
        let fragment = text[start..<end].split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return (start == text.startIndex ? "" : "…") + fragment + (end == text.endIndex ? "" : "…")
    }
}
#endif
