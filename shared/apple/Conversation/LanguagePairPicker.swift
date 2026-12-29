import SwiftUI
import OfflineCore
#if os(macOS)
import AppKit
#endif

struct LanguagePairPicker: View {
    @Binding var selection: LanguageSelection
    let mode: TranslationInput
    let model: TranslationModel
    let app: AppModel
    @ObservedObject var packages: PackageDownloadCoordinator
    @State private var side: LanguageSide?
    #if os(macOS)
    @Environment(\.katLanguageOverlay) private var overlay
    #endif
    var compact = false
    var showsDetails = true
    var showsCaptions = true
    var singleLine = false
    var detectedSource: SpeechLanguage? = nil
    var showsTwoWayToggle = true
    private var offersTwoWay: Bool { app.offersTwoWay(selection, mode: mode) }
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif
    private var stacked: Bool {
        #if os(iOS)
        typeSize.isAccessibilitySize && !singleLine
        #else
        false
        #endif
    }
    private var swapButton: some View {
        Button {
            var value = selection
            #if os(iOS)
            if mode == .text || mode == .camera {
                value.reverseTextDirection(detectedSource: detectedSource)
            } else {
                value.reverse()
            }
            #else
            value.reverse()
            #endif
            if offersTwoWay { value.twoWay = false }
            selection = value
        } label: {
            Image(systemName: stacked ? "arrow.up.arrow.down" : "arrow.left.arrow.right")
                .font(stacked ? .system(size: 24) : .title3).padding(stacked ? 10 : 8)
        }.accessibilityLabel(L10n.text("Поменять языки местами"))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                if stacked {
                    VStack(spacing: 8) {
                        languageMenu(source: true)
                        languageMenu(source: false)
                    }
                    swapButton
                } else {
                    languageMenu(source: true)
                    swapButton
                    languageMenu(source: false)
                }
            }
            if showsTwoWayToggle && offersTwoWay {
                Toggle(L10n.text("Перевод в обе стороны"), isOn: $selection.twoWay)
                    .font(AppPlatform.settingsRowFont)
                    .accessibilityIdentifier("language.twoWay")
            }
        }
        .sheet(item: $side) { side in
            LanguageSearchSheet(selection: $selection, side: side, mode: mode, model: model, app: app, packages: packages)
        }
    }
    private func openPicker(_ side: LanguageSide) {
        #if os(macOS)
        if let overlay {
            overlay.present(AnyView(LanguageSearchSheet(selection: $selection, side: side, mode: mode,
                model: model, app: app, packages: packages, dismissOverride: { [weak overlay] in overlay?.dismiss() })))
            return
        }
        #endif
        self.side = side
    }
    private func languageMenu(source: Bool) -> some View {
        let automatic = source && selection.automaticActive(in: mode)
        let detected = automatic ? detectedSource : nil
        return Button { openPicker(source ? .source : .target) } label: {
            VStack(alignment: .leading, spacing: 4) {
                if !singleLine {
                    Text(selection.twoWay && offersTwoWay ? L10n.text("Язык") : (source ? L10n.text("С языка") : L10n.text("На язык")))
                        .font(.caption).foregroundStyle(.secondary)
                        // Keep the label's space so scrolling never changes row height.
                        .opacity(showsCaptions ? 1 : 0)
                        .accessibilityHidden(!showsCaptions)
                }
                let title = detected.map { TranslationLanguage.name($0.rawValue) + " · " + L10n.text("Авто") }
                    ?? (automatic ? L10n.text("Авто") : TranslationLanguage.name(source ? selection.sourceID : selection.targetID))
                HStack(spacing: 4) {
                    // Long names may wrap or scale. Keep the flag at every width.
                    if let detected { LanguageFlagBadge(languageID: detected.rawValue, compact: true) }
                    else if automatic { Image(systemName: "globe").fixedSize() }
                    else { LanguageFlagBadge(languageID: source ? selection.sourceID : selection.targetID, compact: true) }
                    Text(title).font(AppPlatform.languageFont)
                        .lineLimit(stacked ? nil : (singleLine || !title.contains(" ") && title.count <= 10 ? 1 : 2))
                        .allowsTightening(true).minimumScaleFactor(0.65)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.down")
                        .font(stacked ? .system(size: 18) : .caption2).fixedSize()
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, singleLine ? 8 : 12)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
        }.accessibilityLabel(source ? L10n.text("Выбрать исходный язык") : L10n.text("Выбрать язык перевода"))
            .accessibilityIdentifier(source ? "language.source" : "language.target")
            .accessibilityValue(detected.map { "auto:" + $0.rawValue } ?? (automatic ? "auto" : source ? selection.sourceID : selection.targetID))
    }
}

enum LanguageSide: String, Identifiable {
    case source, target
    var id: String { rawValue }
}

/// The catalog and labels are immutable for this interface-language/model key.
@MainActor enum LanguagePickerCatalogCache {
    enum Catalog: Hashable { case online, automatic, fixed(TranslationModel) }
    struct Key: Hashable {
        let interfaceLanguage: String
        let catalog: Catalog
    }
    private static var indexes: [Key: LanguageSearchIndex] = [:]
    private static var setupIndexes: [String: LanguageSearchIndex] = [:]
    private static var voiceIndexes: [String: LanguageSearchIndex] = [:]
    static func voiceIndex(interfaceLanguage: String) -> LanguageSearchIndex {
        if let index = voiceIndexes[interfaceLanguage] { return index }
        let languages = SpeechLanguage.allCases.filter(\.hasVoice).map(TranslationLanguage.details)
        let index = LanguageSearchIndex(languages: languages, interfaceLanguage: interfaceLanguage, order: .localizedExact)
        voiceIndexes[interfaceLanguage] = index
        return index
    }
    static func setupIndex(interfaceLanguage: String) -> LanguageSearchIndex {
        if let index = setupIndexes[interfaceLanguage] { return index }
        let languages = TranslationLanguage.catalog.filter { item in
            item.available && TranslationModel.selectable.contains(where: { item.connected(to: $0) })
        }
        let index = LanguageSearchIndex(languages: languages, interfaceLanguage: interfaceLanguage, order: .catalog)
        setupIndexes[interfaceLanguage] = index
        return index
    }
    static func index(model: TranslationModel, automatic: Bool, online: Bool, interfaceLanguage: String) -> LanguageSearchIndex {
        let catalog: Catalog = online ? .online : automatic ? .automatic : .fixed(model)
        let key = Key(interfaceLanguage: interfaceLanguage, catalog: catalog)
        if let index = indexes[key] { return index }
        let languages = online ? TranslationLanguage.online : TranslationLanguage.selectable(for: model, automatic: automatic)
        let index = LanguageSearchIndex(languages: languages, interfaceLanguage: interfaceLanguage)
        indexes[key] = index
        return index
    }
}

#if os(macOS)
/// The native language sheet keeps the parent app's other controls disabled.
/// Consume an outside click on that parent only; never click through to the
/// underlying action or dismiss because of another application's events.
@MainActor struct LanguageSheetOutsideClick: NSViewRepresentable {
    let enabled: Bool
    let close: () -> Void

    static func shouldDismiss(point: NSPoint, parent: NSRect, sheet: NSRect,
                              belongsToSession: Bool, nestedSheet: Bool, enabled: Bool) -> Bool {
        enabled && belongsToSession && !nestedSheet && parent.contains(point) && !sheet.contains(point)
    }

    final class Observer: NSView {
        var enabled = true
        var close: () -> Void = {}
        private var token: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            token = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                let consumed = MainActor.assumeIsolated {
                    guard let self, let sheet = self.window, let parent = sheet.sheetParent else { return false }
                    let eventWindow = event.window
                    let point = eventWindow?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                    let belongs = eventWindow === sheet || eventWindow === parent || (eventWindow == nil && NSApp.isActive)
                    if LanguageSheetOutsideClick.shouldDismiss(point: point, parent: parent.frame, sheet: sheet.frame,
                            belongsToSession: belongs, nestedSheet: sheet.attachedSheet != nil, enabled: self.enabled) {
                        self.close()
                        return true
                    }
                    return false
                }
                return consumed ? nil : event
            }
        }

        func stop() {
            if let token { NSEvent.removeMonitor(token); self.token = nil }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Observer { Observer(frame: .zero) }
    func updateNSView(_ view: Observer, context: Context) { view.enabled = enabled; view.close = close }
    static func dismantleNSView(_ view: Observer, coordinator: ()) { view.stop() }
}
#endif

struct LanguageSearchSheet: View {
    @Binding var selection: LanguageSelection
    let side: LanguageSide
    let mode: TranslationInput
    let model: TranslationModel
    let app: AppModel
    @ObservedObject var packages: PackageDownloadCoordinator
    var dismissOverride: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    private func closeSheet() {
        if let dismissOverride { dismissOverride() } else { dismiss() }
    }
    @State private var query = ""
    private var showOverview: Bool {
        #if os(iOS)
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        #else
        true
        #endif
    }
    @State private var voiceLanguage: SpeechLanguage?
    @State private var showIconLegend = false
    #if os(macOS)
    @FocusState private var searchFocused: Bool
    #endif
    @AppStorage("favoriteTranslationLanguages") private var favoriteIDs = ""
    private var favorites: Set<String> { Set(favoriteIDs.split(separator: ",").map(String.init)) }
    private func toggleFavorite(_ id: String) {
        var next = favorites
        if !next.insert(id).inserted { next.remove(id) }
        favoriteIDs = next.sorted().joined(separator: ",")
    }
    private var online: Bool { mode == .voice ? app.onlineVoice : app.chatAccount.router.enabled }
    private var currentID: String { side == .source && selection.automaticActive(in: mode) ? "auto" : side == .source ? selection.sourceID : selection.targetID }

    private struct RowLabels {
        let unavailable = L10n.text("Не подключён для этой модели")
        let voiceUnavailable = L10n.text("Голосовой ввод недоступен · используйте текст")
        let cameraUnavailable = L10n.text("Камера не распознаёт · используйте текст")
        let recognizes = L10n.text("Распознавание речи поддерживается")
        let recognitionPack = L10n.text("Распознавание речи: скачайте пакет Meta")
        let noRecognition = L10n.text("Распознавание речи недоступно")
        let noVoice = L10n.text("Озвучка недоступна")
        let checkingVoice = L10n.text("Озвучка поддерживается, проверяю голос")
        let readyVoice = L10n.text("Озвучка готова")
        let missingVoice = L10n.text("Озвучка: скачайте выбранный голос")
        let voiceLabel = L10n.text("Голоса: ")
        let downloadVoice = L10n.text("Скачать голос: ")
        let busy = L10n.text("Загрузка")
        let unavailableValue = L10n.text("Недоступно")
        let checking = L10n.text("Проверка")
        let ready = L10n.text("Готов")
        let download = L10n.text("Скачать")
        let speechLabel = L10n.text("Речь")
        let removeFavorite = L10n.text("Убрать из избранных: ")
        let addFavorite = L10n.text("В избранные: ")
        let favorite = L10n.text("Избранный")
        let notFavorite = L10n.text("Не избранный")
    }
    private struct RowContext {
        let online: Bool
        let prefersVox: Bool
        let automatic: Bool
        let recognition: (LanguageSelection) -> RecognitionPreference
        let restored: Bool
        let hasOmnilingual: Bool
        let favoriteIDs: Set<String>
        let currentID: String
        let labels: RowLabels
    }
    private struct RowData {
        let entry: LanguageSearchIndex.Row
        let limitation: String?
        let recognizes: Bool
        let voiceReady: Bool
        let restored: Bool
        let busy: Bool
        let voiceItems: [ModelDownloader]
        let current: Bool
        let favorite: Bool
        let capability: String
        let labels: RowLabels
    }
    /// Resolve each prospective pair against one snapshot of installed packs.
    /// Reading UserDefaults and the device profile inside every row slows scrolling.
    private func recognitionLookup() -> (LanguageSelection) -> RecognitionPreference {
        #if os(iOS)
        if packages.requestedRecognition == .automatic, TinySpeech.available {
            let profile = packages.effectiveRecognition
            let whisper = packages.whisper.installedURL != nil
            let meta = packages.omnilingualDirectory != nil
            let folders = packages.recognition.directories
            return { candidate in
                RecognitionCatalog.installedPreference(for: candidate, whisperReady: whisper,
                    omnilingualReady: meta, directories: folders) ?? profile
            }
        }
        #endif
        let current = app.recognitionPreference
        return { _ in current }
    }
    private func limitation(_ language: TranslationLanguage, candidate: LanguageSelection, context: RowContext) -> String? {
        if mode != .voice && context.online { return nil }
        guard context.automatic || language.connected(to: model) else { return context.labels.unavailable }
        if context.prefersVox, !context.online, let target = candidate.runtimeTarget,
           VoxNexus.modelForPair(source: candidate.automaticRequested ? nil : candidate.runtimeSource,
                                  target: target) == nil { return context.labels.unavailable }
        guard let source = candidate.runtimeSource else { return nil }
        if mode == .voice && RecognitionCatalog.package(for: candidate.automaticRequested ? nil : source,
                                                       preference: context.recognition(candidate)) == nil {
            return context.labels.voiceUnavailable
        }
        if mode == .camera && !HybridOCR.supports(source) && source != .russian && source != .english {
            return context.labels.cameraUnavailable
        }
        return nil
    }
    private func rowData(_ entry: LanguageSearchIndex.Row, context: RowContext) -> RowData {
        let language = entry.language
        let runtime = SpeechLanguage(rawValue: language.id)
        var candidate = selection
        if side == .source { candidate.selectSource(language.id) } else { candidate.selectTarget(language.id) }
        var spoken = candidate
        if side == .target { spoken.reverse(); spoken.automaticRequested = false }
        let kind = runtime.flatMap { RecognitionCatalog.package(for: $0, preference: context.recognition(spoken)) }
        let speech: String
        switch kind {
        case .tinyASR: speech = context.labels.recognizes + " · tinyasr"
        case .omnilingual where !context.hasOmnilingual: speech = context.labels.recognitionPack
        case nil: speech = context.labels.noRecognition
        default: speech = context.labels.recognizes
        }
        var ready = false
        var items: [ModelDownloader] = []
        if let runtime, language.hasVoice, runtime.hasVoice {
            let item = packages.selectedVoice(runtime)
            ready = packages.voiceDirectories[item.model.id] != nil
            if !ready { items = packages.components(item) }
        }
        let busy = items.contains { $0.isManaging || packages.installing.contains($0.model.id) || [.checking, .downloading].contains($0.state.phase) }
        let voice = !language.hasVoice ? context.labels.noVoice : !context.restored ? context.labels.checkingVoice
            : ready ? context.labels.readyVoice : context.labels.missingVoice
        return RowData(entry: entry, limitation: limitation(language, candidate: candidate, context: context),
                       recognizes: kind != nil, voiceReady: ready, restored: context.restored, busy: busy,
                       voiceItems: items, current: context.currentID == language.id,
                       favorite: context.favoriteIDs.contains(language.id),
                       capability: speech + ". " + voice, labels: context.labels)
    }
    #if os(iOS)
    @ScaledMetric(relativeTo: .body) private var symbolSize: CGFloat = 17
    #endif
    private var symbolFont: Font {
        #if os(macOS)
        .system(size: 20)
        #else
        // Symbols share fixed 44 pt actions. Keep their badges inside the gap.
        .system(size: min(symbolSize, 22))
        #endif
    }
    private func voiceSymbol(available: Bool = true, badge: String? = nil) -> some View {
        Image(systemName: available ? "speaker.wave.2.fill" : "speaker.slash")
            .font(symbolFont)
            .foregroundStyle(available ? Color.accentColor : Color.secondary)
            .overlay(alignment: .bottomTrailing) {
                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.primary, AppPlatform.badgeBackground)
                        .offset(x: 5, y: 6)
                }
            }
    }
    private var iconLegend: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "mic.fill").font(symbolFont).foregroundStyle(.tint).frame(width: 32, height: 28)
                Text(L10n.text("Распознавание речи поддерживается"))
            }
            HStack(spacing: 12) {
                voiceSymbol().frame(width: 32, height: 28)
                Text(L10n.text("Озвучка готова"))
            }
            HStack(spacing: 12) {
                voiceSymbol(badge: "arrow.down.circle.fill").frame(width: 32, height: 28)
                Text(L10n.text("Озвучка доступна — голос нужно скачать"))
            }
            HStack(spacing: 12) {
                voiceSymbol(badge: "clock.fill").frame(width: 32, height: 28)
                Text(L10n.text("Проверяем скачанные файлы озвучки"))
            }
            HStack(spacing: 12) {
                voiceSymbol(available: false).frame(width: 32, height: 28)
                Text(L10n.text("Озвучка недоступна"))
            }
            Text(L10n.text("Нажмите на динамик, чтобы скачать голос и открыть его настройки."))
                .fixedSize(horizontal: false, vertical: true)
        }.font(AppPlatform.panelCaption).foregroundStyle(.secondary)
    }
    private var pickerTitle: String {
        side == .source ? L10n.text("Исходный язык") : L10n.text("Язык перевода")
    }
    @ViewBuilder private func presentation<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if dismissOverride != nil {
            content()
        } else {
            NavigationStack {
                content().navigationTitle(pickerTitle).katInlineTitle()
            }
        }
    }
    var body: some View {
        let onlineMode = online
        let prefersVox = packages.prefersVox
        let automatic = packages.autoTranslation || prefersVox || onlineMode
        let index = LanguagePickerCatalogCache.index(model: model, automatic: automatic, online: onlineMode,
                                                       interfaceLanguage: L10n.language)
        let favoriteIDs = favorites
        let groups = index.groups(query: query, favoriteIDs: favoriteIDs)
        let context = RowContext(online: onlineMode, prefersVox: prefersVox, automatic: automatic,
                                 recognition: recognitionLookup(), restored: packages.restored,
                                 hasOmnilingual: packages.omnilingualDirectory != nil, favoriteIDs: favoriteIDs,
                                 currentID: currentID, labels: RowLabels())
        presentation {
            VStack(spacing: 0) {
                #if os(macOS)
                if dismissOverride != nil {
                    Text(pickerTitle).font(AppPlatform.panelHeading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 24).padding(.trailing, 52)
                        .frame(height: 48)
                    Divider()
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L10n.text("Название или код языка"), text: $query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .accessibilityIdentifier("language.search")
                }.font(.system(size: 16))
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                    .onAppear { searchFocused = true }
                #endif
            List {
                if showOverview {
                    if side == .source {
                        Section {
                            Button {
                                selection.automaticRequested = true
                                closeSheet()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "globe").font(symbolFont).frame(width: 34, height: 34)
                                    Text(L10n.text("Авто")).font(AppPlatform.languageRowTitle)
                                    Spacer()
                                    if selection.automaticActive(in: mode) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(!selection.supportsAutomatic)
                                .accessibilityIdentifier("language.option.auto")
                        }
                    }
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            let count = index.rows.count
                            let label = onlineMode ? "ChatGPT" : automatic ? L10n.text("Офлайн") : model.title
                            Text(label + L10n.text(" · в текстовом режиме: \(count)")).font(AppPlatform.panelFootnote)
                            Button {
                                withAnimation(.easeInOut(duration: 0.15)) { showIconLegend.toggle() }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: showIconLegend ? "chevron.down" : "chevron.right").foregroundStyle(.tint)
                                    Text(L10n.text("О значках и поддержке языков"))
                                    Spacer(minLength: 0)
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain).font(AppPlatform.panelCaption)
                                .accessibilityIdentifier("language.legend")
                            if showIconLegend {
                                VStack(alignment: .leading, spacing: 8) {
                                    iconLegend
                                    Text(model == .qwen9B ? L10n.text("Расширенный список для пробного перевода. Качество новых языков на телефоне ещё не проверено, включая балийский.") : L10n.text("Новые языки подключены по списку модели. Качество перевода на телефоне ещё не проверено для каждой пары."))
                                }.font(AppPlatform.panelCaption).foregroundStyle(.secondary).padding(.top, 6)
                            }
                        }
                    }
                }
                if groups.isEmpty { Text(L10n.text("Язык не найден")).foregroundStyle(.secondary) }
                if !groups.favorites.isEmpty {
                    Section(L10n.text("Избранные")) {
                        ForEach(groups.favorites) { entry in languageRow(rowData(entry, context: context)) }
                    }
                }
                Section(L10n.text("Все языки")) {
                    ForEach(groups.others) { entry in languageRow(rowData(entry, context: context)) }
                }
            }
            .katScreenSurface()
            }
            #if os(iOS)
            .searchable(text: $query, placement: AppPlatform.searchPlacement, prompt: L10n.text("Название или код языка"))
            #endif
            .sheet(isPresented: Binding(get: { voiceLanguage != nil }, set: { if !$0 { voiceLanguage = nil } })) {
                SettingsView(model: app, initialPage: .voices, initialVoiceLanguage: voiceLanguage)
            }
            .katDoneToolbar(identifier: "language.close") { closeSheet() }
        }.katSheetClose(identifier: "language.close", maxWidth: 560, maxHeight: 640) { closeSheet() }
        #if os(macOS)
        .background {
            if dismissOverride == nil {
                LanguageSheetOutsideClick(enabled: voiceLanguage == nil) { closeSheet() }
                    .frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        #endif
    }
    private func voiceButton(_ row: RowData) -> some View {
        let language = row.entry.language
        return DownloadButton(items: row.voiceItems, action: {
            guard let runtime = SpeechLanguage(rawValue: language.id), runtime.hasVoice else { return }
            if !packages.canSpeak(runtime) {
                #if os(iOS)
                DownloadNotifications.$inlineSetup.withValue(true) { packages.start(.voice(runtime)) }
                return
                #else
                packages.downloadVoice(packages.selectedVoice(runtime))
                #endif
            }
            voiceLanguage = runtime
        }) {
            Group {
                if row.busy { ProgressView().controlSize(.small) }
                else {
                    voiceSymbol(available: language.hasVoice,
                                badge: language.hasVoice && (!row.restored || !row.voiceReady) ? (row.restored ? "arrow.down.circle.fill" : "clock.fill") : nil)
                }
            }.frame(width: 44, height: 44)
        }.buttonStyle(.borderless).disabled(!language.hasVoice || !row.restored || row.busy)
            .accessibilityIdentifier("language.voice." + language.id)
            .accessibilityLabel((row.voiceReady ? row.labels.voiceLabel : row.labels.downloadVoice) + row.entry.title)
            .accessibilityValue(row.busy ? row.labels.busy : !language.hasVoice ? row.labels.unavailableValue : !row.restored ? row.labels.checking : row.voiceReady ? row.labels.ready : row.labels.download)
    }
    private func languageSelectionButton(_ row: RowData) -> some View {
        let language = row.entry.language
        return Button {
            if side == .source { selection.selectSource(language.id) } else { selection.selectTarget(language.id) }
            closeSheet()
        } label: {
            HStack(alignment: .center, spacing: 8) {
                #if os(macOS)
                LanguageFlagBadge(languageID: language.id).scaleEffect(1.15).frame(width: 34, height: 34)
                #else
                LanguageFlagBadge(languageID: language.id)
                #endif
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.entry.title).font(AppPlatform.languageRowTitle).foregroundStyle(.primary)
                    Text(row.entry.subtitle).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                    if let reason = row.limitation {
                        Text(reason).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if row.current { Image(systemName: "checkmark").font(symbolFont).foregroundStyle(.tint) }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(row.limitation != nil)
            .accessibilityIdentifier("language.option." + language.id)
            .accessibilityValue(row.capability)
    }
    private func languageActions(_ row: RowData) -> some View {
        HStack(spacing: 8) {
            Image(systemName: row.recognizes ? "mic.fill" : "mic.slash")
                .foregroundStyle(row.recognizes ? Color.accentColor : Color.secondary)
                .font(symbolFont).frame(width: 28, height: 44)
                .accessibilityLabel(row.labels.speechLabel)
                .accessibilityIdentifier("language.speech." + row.entry.id)
            voiceButton(row)
            Button { toggleFavorite(row.entry.id) } label: {
                Image(systemName: row.favorite ? "star.fill" : "star")
                    .font(symbolFont)
                    .frame(width: 44, height: 44)
            }.buttonStyle(.borderless)
                .accessibilityLabel((row.favorite ? row.labels.removeFavorite : row.labels.addFavorite) + row.entry.title)
                .accessibilityIdentifier("language.favorite." + row.entry.id)
                .accessibilityValue(row.favorite ? row.labels.favorite : row.labels.notFavorite)
        }
    }
    @ViewBuilder private func languageRow(_ row: RowData) -> some View {
        #if os(macOS)
        // The desktop rows can wrap their labels naturally. Avoid measuring a
        // complete interactive row several times in a custom Layout on scroll.
        HStack(spacing: 8) {
            languageSelectionButton(row)
            languageActions(row).fixedSize()
        }
        #else
        LanguageRowLayout {
            languageSelectionButton(row)
            languageActions(row).fixedSize()
        }
        #endif
    }
}

/// Keep the title readable; move actions below it when their intrinsic widths do not fit.
/// A single set of controls also keeps accessibility and hit testing unambiguous.
private struct LanguageRowLayout: Layout {
    private struct Placement {
        let width: CGFloat
        let title: CGSize
        let actions: CGSize
        let inline: Bool
        var height: CGFloat { inline ? max(title.height, actions.height) : title.height + actions.height }
    }

    private func placement(_ proposal: ProposedViewSize, _ subviews: Subviews) -> Placement {
        let idealTitle = subviews[0].sizeThatFits(.unspecified)
        let actions = subviews[1].sizeThatFits(.unspecified)
        let proposedWidth = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let width = max(0, proposedWidth ?? (idealTitle.width + actions.width + 8))
        let inline = idealTitle.width + actions.width + 8 <= width
        let titleWidth = inline ? max(0, width - actions.width - 8) : width
        let title = subviews[0].sizeThatFits(ProposedViewSize(width: titleWidth, height: nil))
        return Placement(width: width, title: title, actions: actions, inline: inline)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let value = placement(proposal, subviews)
        return CGSize(width: value.width, height: value.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let value = placement(ProposedViewSize(width: bounds.width, height: nil), subviews)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + (value.inline ? (value.height - value.title.height) / 2 : 0)),
                          anchor: .topLeading, proposal: ProposedViewSize(value.title))
        subviews[1].place(at: CGPoint(x: bounds.maxX - value.actions.width,
                                    y: bounds.minY + (value.inline ? (value.height - value.actions.height) / 2 : value.title.height)),
                          anchor: .topLeading, proposal: ProposedViewSize(value.actions))
    }
}

struct DirectionChoice: View {
    let pair: LanguagePair
    let choose: (SpeechLanguage) -> Void
    var body: some View {
        VStack(spacing: 8) {
            Text(L10n.text("С какого языка перевести?")).font(.subheadline)
            HStack {
                ForEach([pair.first, pair.second], id: \.rawValue) { language in
                    Button(TranslationLanguage.name(language.rawValue)) { choose(language) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("direction." + language.rawValue)
                }
            }
        }
    }
}
