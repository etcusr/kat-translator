import SwiftUI
import OfflineCore

/// Name on the left, size at the right edge on both platforms (macOS LabeledContent put the
/// value right after the name outside a Form).
private struct SizeRow: View {
    let title: String, value: String, identifier: String?
    init(_ title: String, _ value: String, identifier: String? = nil) { self.title = title; self.value = value; self.identifier = identifier }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).accessibilityIdentifier(identifier ?? "setup.size.title")
            Spacer(minLength: 0)
            Text(value).foregroundStyle(.secondary).monospacedDigit().accessibilityIdentifier("setup.size")
        }
    }
}

private enum SetupField: Hashable { case primary, targets, translation, download }

#if os(macOS)
/// Keep the entire scroll viewport between the close control and the actions.
/// On a short sheet, let a tall download notice scroll with the form instead
/// of squeezing the language and model controls out of the window.
private struct MacSetupLayout<Header: View, Form: View, Actions: View>: View {
    let header: Header
    let form: Form
    let actions: Actions
    let field: SetupField?
    @State private var actionHeight: CGFloat = 0

    private var actionBar: some View {
        actions
            .frame(maxWidth: .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .background(AppPlatform.badgeBackground)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { actionHeight = $0 }
            .id(SetupField.download)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.leading, 20).padding(.trailing, 56)
                .padding(.vertical, 6)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            GeometryReader { area in
                let inline = area.size.height - actionHeight < 210
                VStack(spacing: 0) {
                    ScrollViewReader { reader in
                        ScrollView {
                            VStack(spacing: 0) {
                                form
                                if inline { actionBar }
                            }
                        }
                        .clipped()
                        .accessibilityIdentifier("setup.scroll")
                        .onChange(of: field) { _, field in
                            if let field, inline || field != .download {
                                reader.scrollTo(field, anchor: field == .download ? .bottom : .center)
                            }
                        }
                    }
                    if !inline { actionBar }
                }
                .frame(width: area.size.width, height: area.size.height)
                .clipped()
            }
        }
    }
}
#endif

struct LanguageSetupView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var packages: PackageDownloadCoordinator
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var chatRouter = ChatAccount.shared.router
    @AppStorage("showTechnicalInfo") private var showTechnicalInfo = false
    @AppStorage("automaticSpeechVoice") private var automaticSpeechVoice = true
    @ObservedObject private var account = ChatAccount.shared
    @State private var twoWay: Bool
    @State private var setup: LanguageSetup
    @State private var primarySearch = ""
    @State private var targetSearch = ""
    @State private var started = false
    @State private var applying = false
    @State private var onlineSpaceError: String?
    @State private var onlinePrimaryExpanded = false
    @State private var automaticWiFiDraft: Bool
    @State private var probe: DeviceProbeResult? = DeviceProbe.saved
    @State private var probing = false
    @State private var stage: DeviceProbe.Stage = .memory
    @State private var expandedStage: DeviceProbe.Stage?
    @State private var incompleteCheck = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var heightClass
    private var inlineActions: Bool {
        dynamicTypeSize.isAccessibilitySize || heightClass == .compact ||
            focusedColumn == .primary || focusedColumn == .targets
    }
    #endif
    private var actionsAvailable: Bool {
        chatRouter.access.onlineMicrophone || (probe != nil && !probing)
    }

    @ViewBuilder private var automaticDownloads: some View {
        if actionsAvailable && !started && !applying && !packages.downloadingAll {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $automaticWiFiDraft) {
                    Text(L10n.text("Автоматически скачивать необходимые модели по Wi-Fi"))
                        .lineLimit(nil).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(AppPlatform.settingsRowFont)
                .accessibilityIdentifier("setup.automaticRequiredWiFi")
                Text(L10n.text("Только выбранные языки и модели. Мобильный трафик не используется для автоматических загрузок."))
                    .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            #if os(iOS)
            .padding(16)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 16))
            #else
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.vertical, 10)
            .overlay(alignment: .top) { Divider() }
            #endif
        }
    }

    @ViewBuilder private var setupActions: some View {
        if actionsAvailable {
            VStack(spacing: 0) {
                #if os(macOS)
                automaticDownloads
                #endif
                if chatRouter.access.onlineMicrophone { onlineActions }
                else { localActions }
            }
        }
    }

    @FocusState private var focusedColumn: SetupField?
    init(model: AppModel) {
        self.model = model; packages = model.packages
        _twoWay = State(initialValue: model.languages.twoWay)
        _setup = State(initialValue: model.packages.languageSetup)
        _recognizer = State(initialValue: model.packages.requestedRecognition)
        _draft = State(initialValue: model.packages.autoTranslation ? nil : model.packages.selectedTranslation)
        let defaults = UserDefaults.standard
        _automaticWiFiDraft = State(initialValue: defaults.object(forKey: "automaticRequiredWiFiDownloads") as? Bool
            ?? !defaults.bool(forKey: "languageSetupCompleted"))
    }
    @State private var draft: TranslationModel?
    @State private var recognizer: RecognitionPreference
    private var downloadScope: LanguageSetup {
        var scope = setup
        scope.twoWay = twoWay
        return scope
    }
    private var plan: LanguageSetup {
        packages.recognitionPlan(downloadScope, requested: recognizer)
    }
    private var options: [TranslationModel] {
        guard let source = SpeechLanguage(rawValue: setup.primaryID) else { return [] }
        return TranslationModel.selectable.filter { item in
            guard packages.availableForSetup(item), packages.accepts(item) else { return false }
            if item == .voxNexus { return true }
            return setup.languages.filter { $0 != source }.allSatisfy {
                item.supports(source: source, target: $0) && item.supports(source: $0, target: source)
            }
        }
    }
    private var manual: TranslationModel? { draft.flatMap { options.contains($0) ? $0 : nil } }
    private var automatic: Bool { manual == nil }
    private var choice: TranslationModel { manual ?? autoPlan.first ?? .index9B }
    private var planned: [TranslationModel] { automatic ? autoPlan : [choice] }
    private var translationAdvice: String {
        #if os(macOS)
        if choice == .index9B { return L10n.text("149 языков. Ускоренный локальный перевод на Mac.") }
        #endif
        return ModelAdvice.explanation(choice, memory: ProcessInfo.processInfo.physicalMemory)
    }
    private var termsAccepted: Bool { planned.allSatisfy { packages.accepts($0) } }
    private var autoPlan: [TranslationModel] { packages.autoPlan(downloadScope) }
    private var complete: Bool { packages.setupReady(plan, model: choice, automatic: automatic) }
    private func size(_ value: Int64) -> String { L10n.bytes(value) }
    private var setupFields: some View {
        VStack(alignment: .leading, spacing: 20) {
            #if os(iOS)
            ChatPlanSwitch(setup: true).disabled(started || applying || packages.downloadingAll)
            if chatRouter.access == .automatic {
                Text(L10n.text("В режиме «Авто» голос переводится на устройстве. Для текста и снимков сначала используется ChatGPT."))
                    .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                skipDownloads
            }
            #else
            if chatRouter.enabled { skipDownloads }
            #endif
            if chatRouter.access.onlineMicrophone {
                deviceCheck
                onlineSetup
            } else {
                localSetup
            }
            #if os(iOS)
            automaticDownloads
            // The keyboard, large text or a short window can obscure most
            // of the form. Keep every action and notice in reading order.
            if inlineActions { setupActions }
            #endif
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .padding(.bottom, 24)
    }

    @ViewBuilder private var setupContent: some View {
        #if os(iOS)
        // Give the scroll view its own viewport. Neither the rows nor the scroll
        // indicator should pass underneath the actions or the home indicator.
        VStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView { setupFields }
                    .clipped()
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: focusedColumn) { _, field in
                        // Keyboard avoidance reveals only the field. Reserve
                        // space for the first match before the user types.
                        if let field, field == .primary || field == .targets {
                            reader.scrollTo(field, anchor: .top)
                        }
                    }
            }
            if !inlineActions {
                setupActions
                    .background { AppPlatform.badgeBackground.ignoresSafeArea(.container, edges: .bottom) }
            }
        }
        #else
        MacSetupLayout(header: ChatPlanLink().disabled(started || applying),
                       form: setupFields, actions: setupActions, field: focusedColumn)
        #endif
    }

    var body: some View {
        NavigationStack {
            setupContent
                .katScreenSurface().navigationTitle(L10n.text("Ваши языки")).katInlineTitle()
                .katDoneToolbar(L10n.text("Позже"), enabled: !applying && !account.busy) { dismiss() }
        }.disabled(packages.cancellingBatch)
        .onAppear { model.enterAdaptiveQuickSetup() }
        .onDisappear { model.leaveAdaptiveQuickSetup() }
        .onChange(of: setup.primaryID) { _,_ in model.cancelAdaptiveRecognitionCalibration() }
        .onChange(of: setup.targetIDs) { _,_ in model.cancelAdaptiveRecognitionCalibration() }
        .onChange(of: recognizer) { _,_ in model.cancelAdaptiveRecognitionCalibration() }
        .onChange(of: twoWay) { _,_ in model.cancelAdaptiveRecognitionCalibration() }
        .task {
            if probe?.projectionGFLOPS == nil && !probing { await runProbe() }
        }
        .onChange(of: chatRouter.access.onlineMicrophone) { _, _ in
            model.cancelAdaptiveRecognitionCalibration()
        }
        .onChange(of: model.languages) { _, pair in
            guard chatRouter.access.onlineMicrophone else { return }
            onlineSpaceError = nil
            twoWay = pair.twoWay
        }
        .katSheetClose(enabled: !applying && !account.busy, identifier: "setup.close") { dismiss() }
        .interactiveDismissDisabled(packages.downloadingAll || account.busy)
        .onChange(of: complete) { _,_ in finishApprovedBatchIfReady() }
        .onChange(of: packages.downloadingAll) { _,_ in finishApprovedBatchIfReady() }
        #if os(macOS)
        .onChange(of: setupActivity) { previous, current in
            if current == .interrupted { focusedColumn = .download }
            guard current == .stopped else { return }
            cancelled = previous != .editing && packages.errors["downloadBatch"] == nil &&
                packages.setupProgress(plan, model: choice, automatic: automatic).status == .cancelled
            started = false
            focusedColumn = .primary
        }
        #endif
        .preferredColorScheme(.dark).tint(KatTheme.accent)
    }

    private func saveAutomaticConsent() {
        DownloadAccessSettings.shared.automaticRequiredWiFi = automaticWiFiDraft
    }
    private func finishApprovedBatchIfReady() {
        guard started, complete, !packages.downloadingAll, !packages.cancellingBatch else { return }
        started = false
        dismiss()
        Task { await model.applyAutoTranslation(); await model.resumeAutomaticPreparation() }
    }

    private func continueToTranslator() {
        savePrimaryIfNeeded()
        UserDefaults.standard.set(true, forKey: "languageSetupCompleted")
        dismiss()
    }
    private var skipDownloads: some View {
        Button(L10n.text("Продолжить без скачивания моделей")) {
            #if os(iOS)
            model.showTextAfterSetup = true
            #endif
            continueToTranslator()
        }
            .disabled(started || applying || account.busy).accessibilityIdentifier("setup.skip")
    }

    private var missingMicrophone: PackageShortcut? {
        guard let shortcut = model.voiceIssueShortcut, !packages.files(for: shortcut).isEmpty else { return nil }
        return shortcut
    }
    private var voiceTargets: [SpeechLanguage] {
        if let pair = model.languages.pair { return [pair.second, pair.first].filter(\.hasVoice) }
        return [model.languages.runtimeTarget].compactMap { $0 }.filter(\.hasVoice)
    }
    private var missingVoices: [SpeechLanguage] {
        automaticSpeechVoice ? voiceTargets.filter { !packages.canSpeak($0) } : []
    }
    private var reverseMicrophone: PackageShortcut? {
        guard let item = model.reverseRecognitionShortcut, item != missingMicrophone else { return nil }
        return item
    }
    private func savePrimaryIfNeeded() {
        guard packages.savedLanguageSetup?.primaryID != setup.primaryID else { return }
        packages.savePrimaryLanguage(setup.primaryID)
        model.objectWillChange.send()
    }

    private var savePrimaryButton: some View {
        let saved = packages.savedLanguageSetup?.primaryID == setup.primaryID
        return Button {
            focusedColumn = nil
            savePrimaryIfNeeded()
        } label: {
            Label(saved ? L10n.text("Основной язык сохранён") : L10n.text("Сохранить основной язык"),
                  systemImage: saved ? "checkmark.circle" : "checkmark")
                .font(AppPlatform.settingsRowFont)
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(saved || started || applying || packages.downloadingAll || model.adaptiveCalibrationActive)
        .accessibilityIdentifier("setup.savePrimary")
    }

    private var onlineSetup: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                focusedColumn = nil
                onlinePrimaryExpanded.toggle()
            } label: {
                HStack {
                    Text(L10n.text("Основной язык") + " · " + TranslationLanguage.name(setup.primaryID))
                        .font(AppPlatform.panelBody.weight(.semibold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Image(systemName: onlinePrimaryExpanded ? "chevron.down" : "chevron.right")
                        .accessibilityHidden(true)
                }
                .foregroundStyle(KatTheme.accent)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setup.online.primary")
            .accessibilityAddTraits(onlinePrimaryExpanded ? .isSelected : [])
            if onlinePrimaryExpanded {
                languageColumn(primary: true, showTitle: false)
            }
            savePrimaryButton
            Text(L10n.text("Для разговора скачайте распознавание речи. Для текста и снимков достаточно войти в ChatGPT."))
                .font(AppPlatform.panelBody).foregroundStyle(.secondary)
            LanguagePairPicker(selection: $model.languages, mode: .voice, model: packages.selectedTranslation,
                               app: model, packages: packages, compact: true)
            VStack(alignment: .leading, spacing: 12) {
                if TinySpeech.available {
                    recognitionPicker
                        .onChange(of: recognizer) { _, requested in
                            UserDefaults.standard.set(requested.rawValue, forKey: "recognitionPreference")
                            model.objectWillChange.send()
                        }
                }
                if let shortcut = missingMicrophone {
                    onlineSize(model.usesTinyMicrophone ? "TinyASR" : (shortcut == .recognition(.whisper) ? "Whisper" : L10n.text("Распознавание речи")), shortcut)
                } else if let issue = model.voiceLanguageIssue {
                    Text(issue).font(AppPlatform.panelFootnote).foregroundStyle(.orange)
                } else {
                    Label(L10n.text("Распознавание речи"), systemImage: "checkmark.circle")
                }
                Divider()
                if let shortcut = reverseMicrophone { onlineSize(L10n.text("Распознавание речи") + " · " + TranslationLanguage.name(model.languages.targetID), shortcut) }
                if !voiceTargets.isEmpty {
                    Toggle(L10n.text("Озвучивать перевод"), isOn: $automaticSpeechVoice).font(AppPlatform.settingsRowFont)
                        .accessibilityIdentifier("setup.online.speech")
                    ForEach(missingVoices, id: \.rawValue) { language in
                        onlineSize(L10n.text("Голос") + " · " + TranslationLanguage.name(language.rawValue), .voice(language))
                    }
                } else {
                    Text(L10n.text("Для этого языка пока доступен перевод без озвучки.")).font(AppPlatform.panelFootnote)
                }
            }.padding().background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 16))
        }.disabled(account.busy)
    }
    private func onlineSize(_ title: String, _ shortcut: PackageShortcut) -> some View {
        let files = packages.missingFiles(for: shortcut)
        let bytes = DownloadAccessItem.maximumDownloadBytes(files.map(\.downloadAccessItem))
        return SizeRow(title, bytes > 0 ? size(bytes) : L10n.text("Проверяю модели…"))
    }
    private var onlineActions: some View {
        let shortcuts = [missingMicrophone, reverseMicrophone].compactMap { $0 } + missingVoices.map { PackageShortcut.voice($0) }
        let needed = shortcuts.filter { packages.downloadProgress(for: $0) == nil }
        var seen = Set<String>()
        let files = needed.flatMap { packages.missingFiles(for: $0) }.filter { seen.insert($0.model.id).inserted }
        let bytes = DownloadAccessItem.maximumDownloadBytes(files.map(\.downloadAccessItem))
        return VStack(spacing: 10) {
            if let error = onlineSpaceError { Text(error).font(AppPlatform.panelFootnote).foregroundStyle(.orange) }
            if !files.isEmpty {
                DownloadButton(items: files) {
                    let required = files.map { DownloadRequirement(id: $0.model.id, bytes: $0.model.byteCount, installed: $0.installedURL != nil) }
                    guard packages.checkDownloadSpace(required) else { onlineSpaceError = packages.errors["downloadSpace"]; return }
                    onlineSpaceError = nil
                    saveAutomaticConsent()
                    DownloadNotifications.$inlineSetup.withValue(true) {
                        var packs = Set<String>()
                        for shortcut in needed {
                            if case .recognition(.tinyASR(let pack)) = shortcut { packs.insert(pack.id) }
                            else { packages.start(shortcut) }
                        }
                        if !packs.isEmpty { packages.recognition.start(ids: packs.sorted()) }
                    }
                    continueToTranslator()
                } label: {
                    Text(L10n.text("Скачать для разговора") + (bytes > 0 ? " · " + size(bytes) : ""))
                        .fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 34)
                }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                    .disabled(!packages.restored || probing || ((missingMicrophone != nil || reverseMicrophone != nil) && packages.recognition.busyID != nil))
                    .accessibilityIdentifier("setup.online.download")
                skipDownloads
            } else {
                Button(L10n.text("Готово")) { saveAutomaticConsent(); continueToTranslator() }
                    .disabled(account.signInRequired)
                    .buttonStyle(.borderedProminent).foregroundStyle(.black).accessibilityIdentifier("setup.done")
            }
        }.disabled(account.busy).padding().frame(maxWidth: .infinity)
            .background(AppPlatform.badgeBackground).overlay(alignment: .top) { Divider() }
    }

    private var languageLayout: AnyLayout {
        #if os(iOS)
        if dynamicTypeSize.isAccessibilitySize {
            return AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        }
        #endif
        return AnyLayout(HStackLayout(alignment: .top, spacing: 12))
    }

    @ViewBuilder private var localSetup: some View {
        deviceCheck
        if probe != nil && !probing {
            Text(L10n.text("Выберите языки. Общие модели скачиваются один раз, остальные можно добавить позже."))
                .font(AppPlatform.panelBody).foregroundStyle(.secondary)
            languageLayout {
                languageColumn(primary: true)
                languageColumn(primary: false)
            }.disabled(started || applying)
            savePrimaryButton
            // Leading alignment: centered toggles of different widths looked misaligned on Mac.
            VStack(alignment: .leading, spacing: 12) {
                Toggle(L10n.text("Перевод в обе стороны"), isOn: $twoWay).font(AppPlatform.settingsRowFont)
                    .accessibilityIdentifier("setup.twoWay")
                Toggle(L10n.text("Распознавание речи"), isOn: $setup.recognition).font(AppPlatform.settingsRowFont).accessibilityIdentifier("setup.recognition")
                if setup.recognition && TinySpeech.available && showDiagnostics {
                    recognitionPicker
                }
                Toggle(L10n.text("Озвучивание перевода"), isOn: $setup.speech).font(AppPlatform.settingsRowFont).accessibilityIdentifier("setup.speech")
            }.font(AppPlatform.settingsRowFont).frame(maxWidth: .infinity, alignment: .leading)
            // The iOS switch draws its track a few points past its frame; keep it inside the card edge.
            #if os(iOS)
            .padding(.trailing, 4)
            #endif
            .disabled(started || applying)
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.text("Нужные модели")).font(AppPlatform.panelHeading)
                if setup.recognition && TinySpeech.available && !showDiagnostics {
                    recognitionPicker.disabled(started || applying)
                }
                Picker(L10n.text("Модель перевода"), selection: Binding(get: { manual }, set: { draft = $0 })) {
                    Text(L10n.text("Авто")).tag(TranslationModel?.none)
                    ForEach(options) { item in Text(item.title).tag(Optional(item)) }
                }.font(AppPlatform.settingsRowFont).disabled(started || applying).accessibilityIdentifier("setup.translation.picker")
                    #if os(macOS)
                    .focused($focusedColumn, equals: .translation)
                    .id(SetupField.translation)
                    #endif
                if automatic {
                    ForEach(autoPlan) { item in
                        SizeRow(L10n.text("Перевод") + " · " + item.title, size(packages.translationBytes(item)), identifier: "setup.translation.model")
                    }
                } else {
                SizeRow(L10n.text("Перевод") + " · " + choice.title, size(packages.translationBytes(choice)))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("setup.translation.model")
                    .accessibilityValue(choice.title)
                }
                if choice == .voxNexus && (!automatic || packages.autoPrefersVox) {
                    Text(L10n.text("Для поддерживаемых пар Kat выбирает VoxNexus. Для остальных нужен Index 9B или онлайн-перевод через ChatGPT."))
                        .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("setup.vox.fallback")
                }
                if planned.count == 1 {
                    Text(translationAdvice)
                        .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                }
                if choice == .qwen9B {
                    Text(L10n.text("Часть выбранных языков доступна только в Qwen. Качество этих направлений экспериментальное."))
                        .font(AppPlatform.panelCaption).foregroundStyle(.orange)
                }
                let recognitionIDs = packages.recognitionIDs(for: plan)
                ForEach(RecognitionPackages.definitions.filter { recognitionIDs.contains($0.id) }) { item in
                    SizeRow(item.title, size(item.parts.reduce(0) { $0 + $1.byteCount }), identifier: "setup.asr." + item.id)
                }
                if recognitionIDs.contains(ModelDescriptor.turbo.id) {
                    SizeRow(packages.whisper.model.title, size(packages.whisper.model.byteCount), identifier: "setup.asr." + ModelDescriptor.turbo.id)
                }
                if recognitionIDs.contains(LanguageSetup.omnilingualID) {
                    SizeRow("Meta Omnilingual", size(packages.omnilingual.model.byteCount))
                }
                ForEach(packages.setupVoices(setup), id: \.model.id) { item in
                    SizeRow(item.model.title, size(packages.components(item).reduce(0) { $0 + $1.model.byteCount }))
                }
                if !plan.missingRecognition.isEmpty {
                    Text(L10n.text("Без распознавания: ") + names(plan.missingRecognition)).font(AppPlatform.panelCaption).foregroundStyle(.orange)
                }
                if !setup.missingSpeech.isEmpty {
                    Text(L10n.text("Без озвучки: ") + names(setup.missingSpeech)).font(AppPlatform.panelCaption).foregroundStyle(.orange)
                }
            }.font(AppPlatform.panelBody).frame(maxWidth: .infinity, alignment: .leading)
                .padding().background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 16))
                .accessibilityElement(children: .contain).accessibilityIdentifier("setup.panel.models")
            Text(ModelMemoryAdvice.approximateRAM(choice)).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            if !automatic && !packages.recommends(choice) {
                Text(ModelAdvice.recommendation(choice, memory: ProcessInfo.processInfo.physicalMemory)).font(AppPlatform.panelCaption).foregroundStyle(.orange)
            }
            #if os(iOS)
            if planned.contains(.voxNexus) {
                Text(CompactPack.vox.bundledURL != nil
                    ? L10n.text("Встроенный VoxNexus готовится без интернета.")
                    : L10n.text("Встроенные пакеты загружаются, пока приложение открыто."))
                    .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            } else {
                Text(L10n.text("Загрузка продолжится в фоне. Не закрывайте приложение смахиванием."))
                .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            }
            #else
            Text(L10n.text("Можно свернуть окно: загрузка продолжится. Разрешите уведомления, чтобы узнать о готовности моделей."))
                .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            #endif
            #if os(iOS)
            if let error = packages.errors["downloadSpace"] { Text(error).foregroundStyle(.orange) }
            #endif
            if started {
                if packages.downloadingAll { Text(L10n.text("Скачиваю выбранные пакеты…")).font(AppPlatform.panelCaption) }
                else if complete { Label(L10n.text("Пакеты для перевода готовы"), systemImage: "checkmark.circle") }
                #if os(iOS)
                if !packages.downloadingAll && !complete { Text(L10n.text("Загрузка не завершена. Проверьте подключение и продолжите скачивание.")).foregroundStyle(.orange) }
                #endif
            }
        }
    }

    #if os(macOS)
    @State private var cancelled = false
    @Environment(\.appearsActive) private var appearsActive
    private enum SetupActivity { case editing, pending, interrupted, stopped }
    private var setupActivity: SetupActivity {
        guard started, !complete else { return .editing }
        if packages.cancellingBatch || packages.downloadingAll { return .pending }
        return packages.canCancelBatch ? .interrupted : .stopped
    }
    #endif
    private var actionColor: Color {
        #if os(macOS)
        if !appearsActive { return .primary }
        #endif
        return .black
    }
    private func downloadTitle(onlyLocalPreparation: Bool) -> String {
        if onlyLocalPreparation { return L10n.text("Готово") }
        #if os(macOS)
        if started { return L10n.text("Продолжить скачивание") }
        #endif
        return L10n.text("Скачать")
    }
    private var localActions: some View {
        VStack(spacing: 8) {
            let ready = alreadyInstalled
            let estimate = ready ? (network: Int64(0), local: Int64(0))
                : packages.setupDownloadEstimate(plan, model: choice, automatic: automatic)
            let onlyLocalPreparation = estimate.local > 0 && estimate.network == 0
            #if os(macOS)
            if let error = packages.errors["downloadSpace"] {
                Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if cancelled && !started {
                Text(L10n.text("Загрузка отменена")).accessibilityIdentifier("setup.cancelled")
            }
            #endif
            if started {
                let progress = packages.setupProgress(plan, model: choice, automatic: automatic)
                #if os(macOS)
                if !packages.downloadingAll && !complete {
                    ProgressView(value: progress.fraction).accessibilityLabel(L10n.text("Загрузка"))
                    Text(progress.status == .paused ? L10n.text("Загрузка прервана. Можно продолжить.") :
                        L10n.text("Загрузка не завершена. Проверьте подключение и продолжите скачивание."))
                        .font(AppPlatform.panelCaption).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("setup.interrupted")
                } else {
                    CatDownloadProgressView(value: Double(progress.received), total: Double(progress.total), isActive: packages.downloadingAll && progress.status == .downloading, showsStory: true)
                }
                #else
                CatDownloadProgressView(value: Double(progress.received), total: Double(progress.total), isActive: packages.downloadingAll && progress.status == .downloading, showsStory: true)
                #endif
            }
            Text(!packages.restored ? L10n.text("Проверяю модели…") : ready ? L10n.text("Всё нужное уже скачано") :
                 onlyLocalPreparation ? L10n.text("Осталось подготовить: ") + size(estimate.local) :
                 L10n.text("Осталось скачать: ") + size(estimate.network))
                .font(AppPlatform.panelHeading).accessibilityIdentifier("setup.bytes")
            if planned.contains(.voxNexus) {
                VoxNoticeView()
            } else {
                Text(L10n.text("Уже установленные файлы не скачиваются повторно."))
                    .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            }
            if packages.downloadingAll {
                Button(L10n.text("Приостановить скачивание")) { Task { await packages.pauseAll() } }
            } else if ready {
                // Nothing to download: Download stays inactive, Done saves the language choice.
                // Same shape and width for both, so the inactive Download does not read as plain text.
                HStack(spacing: 12) {
                    Button {} label: { Text(L10n.text("Скачать")).frame(minWidth: 110) }
                        .buttonStyle(.borderedProminent).foregroundStyle(Color.gray).fontWeight(.semibold)
                        .disabled(true).accessibilityIdentifier("setup.download")
                    Button { Task { await finish() } } label: { Text(L10n.text("Готово")).frame(minWidth: 110) }
                        .buttonStyle(.borderedProminent).foregroundStyle(actionColor).fontWeight(.semibold)
                        .disabled(!setup.isValid || applying || model.adaptiveCalibrationActive || probe == nil || !termsAccepted)
                        .accessibilityIdentifier("setup.done")
                }
            } else {
                DownloadButton(complete && started ? L10n.text("Готово") : downloadTitle(onlyLocalPreparation: onlyLocalPreparation), items: complete && started ? [] : packages.setupDownloadFiles(plan, model: choice, automatic: automatic)) {
                    if started && complete { dismiss(); Task { await model.applyAutoTranslation(); await model.loadAutomaticallyIfNeeded() } }
                    else { Task { await begin() } }
                }.buttonStyle(.borderedProminent).foregroundStyle(!setup.isValid || !packages.restored || applying || !termsAccepted ? Color.gray : actionColor).fontWeight(.semibold)
                    #if os(macOS)
                    .focused($focusedColumn, equals: .download)
                    #endif
                    .disabled(!setup.isValid || !packages.restored || applying || model.adaptiveCalibrationActive || probe == nil || !termsAccepted)
                    .accessibilityIdentifier("setup.download")
            }
            CancelDownloadBatchButton(model: model, packages: packages)
            if let error = packages.errors["downloadBatch"] { Text(error).foregroundStyle(.red) }
        }.frame(maxWidth: .infinity).padding().background(AppPlatform.badgeBackground)
            .overlay(alignment: .top) { Divider() }
            .accessibilityElement(children: .contain).accessibilityIdentifier("setup.bar")
    }
    private var showDiagnostics: Bool {
        #if os(iOS)
        showTechnicalInfo
        #else
        true
        #endif
    }
    private var profileSummary: String {
        let local = planned.map(\.title)
        let online = chatRouter.access.onlineMicrophone
        var labels = online ? ["ChatGPT"] : local
        let scope = plan
        let route = online ? model.recognitionPreference : scope.recognitionRoute
        let inputs: [SpeechLanguage?] = online ? [model.microphoneSource] : (scope.recognition ? scope.languages : [])
        for language in inputs {
            let label: String
            switch RecognitionCatalog.package(for: language, preference: route) {
            case .tinyASR: label = "TinyASR"
            case .whisper: label = "Whisper"
            case .ultra: label = "Parakeet Ultra"
            case .omnilingual: label = "Meta Omnilingual"
            case .psy2Metal, .psy2Split: label = "TranscribePsy2"
            case nil: continue
            }
            if !labels.contains(label) { labels.append(label) }
        }
        return labels.joined(separator: "  ·  ")
    }

    private func stageButton(_ item: DeviceProbe.Stage, running: Bool) -> some View {
        let names = [L10n.text("Память"), L10n.text("Перевод"), L10n.text("Речь")]
        let current = running && stage == item
        let complete = !running || item.rawValue < stage.rawValue
        let highlight = current || expandedStage == item
        let symbols = ["memorychip", "character.bubble", "waveform"]
        let unavailable = !running && ((item == .memory && (probe?.cpuGbps ?? 0) <= 0) ||
            (item == .translation && (probe?.gpuGbps ?? 0) <= 0) ||
            (item == .speech && probe?.projectionGFLOPS == nil))
        return Button {
            expandedStage = expandedStage == item ? nil : item
        } label: {
            VStack(spacing: 7) {
                Capsule().fill(unavailable ? Color.secondary : complete ? KatTheme.accent : current ? KatTheme.accent.opacity(0.55) : Color.secondary.opacity(0.25))
                    .frame(height: 4)
                HStack(spacing: 5) {
                    if current {
                        Image(systemName: symbols[item.rawValue]).foregroundStyle(KatTheme.accent)
                            .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                    } else if unavailable { Image(systemName: "minus.circle").foregroundStyle(.secondary) }
                    else { Image(systemName: complete ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(complete ? KatTheme.accent : Color.secondary) }
                    Text(names[item.rawValue]).font(AppPlatform.panelCaption).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, minHeight: 34)
                    .background(highlight ? KatTheme.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 9))
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
        .accessibilityValue(unavailable ? L10n.text("Проверить снова") : complete ? L10n.text("Готово") : current ? L10n.text("Проверка устройства") : "")
        .accessibilityIdentifier("setup.stage.\(item.rawValue)")
    }

    private var deviceCheck: some View {
        let running = probing || probe == nil
        let actions = [L10n.text("Проверяю, сколько памяти доступно и как быстро устройство читает данные."), L10n.text("Проверяю, с какой скоростью устройство сможет переводить без интернета."), L10n.text("Сравниваю нагрузку при распознавании речи. Микрофон не используется.")]
        let hints = [L10n.text("Скорость чтения и объём памяти помогают подобрать размер модели."), L10n.text("Оцениваю скорость перевода. Модель подбирается для каждой пары языков."), L10n.text("По скорости обработки речи выбираю между Whisper и TinyASR. Ручной выбор сохраняется.")]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "pawprint.fill").foregroundStyle(KatTheme.accent)
                Text(running ? L10n.text("Подбираю модели") : L10n.text("Проверка устройства"))
                    .font(AppPlatform.panelHeading)
                Spacer(minLength: 4)
                if running {
                    Text("\(stage.rawValue + 1) / 3").font(AppPlatform.panelCaption.monospacedDigit()).foregroundStyle(.secondary)
                } else {
                    Button { Task { await runProbe() } } label: {
                        Image(systemName: "arrow.clockwise").frame(width: 40, height: 40).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(started || applying || packages.downloadingAll || account.busy || model.adaptiveCalibrationActive)
                        .accessibilityLabel(L10n.text("Проверить снова")).accessibilityIdentifier("setup.probe")
                }
            }
            HStack(alignment: .top, spacing: 6) {
                ForEach(DeviceProbe.Stage.allCases, id: \.rawValue) { item in stageButton(item, running: running) }
            }
            if let expandedStage {
                Text(hints[expandedStage.rawValue]).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            }
            if running {
                Text(actions[stage.rawValue]).font(AppPlatform.panelBody)
                    .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("setup.stage.status")
                Text(L10n.text("Без скачивания моделей и записи звука")).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            } else {
                Text(profileSummary).font(AppPlatform.panelBody).foregroundStyle(KatTheme.accent)
                    .accessibilityIdentifier("setup.recommendation")
                if incompleteCheck || probe?.projectionGFLOPS == nil || (probe?.cpuGbps ?? 0) <= 0 || (probe?.gpuGbps ?? 0) <= 0 {
                    Text(L10n.text("Не все проверки завершились. Можно повторить их позже.")).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                }
                if let probe, showDiagnostics, expandedStage != nil {
                    let cpu = String(format: "%.0f", probe.cpuGbps), gpu = String(format: "%.0f", probe.gpuGbps)
                    let speed = String(format: "%.1f", probe.estimate9B)
                    Text(L10n.text("Память: \(cpu) ГБ/с · GPU: \(gpu) ГБ/с · Index 9B: ~\(speed) ток/с"))
                        .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                }
                adaptiveSetupCheck
            }
        }.animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: stage)
            .padding().frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private var adaptiveSetupCheck: some View {
        let source = SpeechLanguage(rawValue: setup.primaryID)
        if model.adaptiveCalibrationActive {
            ProgressView(L10n.text("Проверяю установленные распознаватели…"))
                .accessibilityIdentifier("setup.adaptiveASR.progress")
            Button(L10n.text("Отмена")) { model.cancelAdaptiveRecognitionCalibration() }
                .accessibilityIdentifier("setup.adaptiveASR.cancel")
        } else if model.adaptiveSetupAvailable(source: source, preference: recognizer, twoWay: twoWay) {
            if let profile = model.adaptiveSetupProfile(source: source, preference: recognizer, twoWay: twoWay) {
                ForEach(profile.scores, id: \.engine) { score in
                    Text(verbatim: score.engine.name + " · WER " + score.wordErrorRate.formatted(.percent.precision(.fractionLength(1))) +
                         " · " + score.medianSeconds.formatted(.number.precision(.fractionLength(2))) + " s")
                        .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
                }
            }
            Button(L10n.text("Проверка скорости и качества")) {
                model.startAdaptiveCalibrationFromQuickSetup(source: source, preference: recognizer, twoWay: twoWay)
            }.disabled(started || applying || probing || packages.downloadingAll || account.busy ||
                        !model.adaptiveSetupCanStart(source: source, preference: recognizer, twoWay: twoWay))
                .accessibilityIdentifier("setup.adaptiveASR.test")
            Text(L10n.text("Без скачивания моделей и записи звука"))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
            #if os(iOS)
            Text(L10n.text("Измерения не меняют распознавание до проверки на устройстве."))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
            #endif
        }
    }

    @ViewBuilder private var recognitionPicker: some View {
        Picker(L10n.text("Модель распознавания"), selection: $recognizer) {
            Text(L10n.text("Авто")).tag(RecognitionPreference.automatic)
            Text(L10n.text("Экономный режим · tinyasr")).tag(RecognitionPreference.tinyASR)
            Text("Whisper").tag(RecognitionPreference.whisper)
            if recognizer == .ultra || recognizer.experimentalPsy2 {
                Text(recognizer == .ultra ? "Parakeet Ultra" : "TranscribePsy2").tag(recognizer)
            }
        }.font(AppPlatform.settingsRowFont).accessibilityIdentifier("setup.recognition.picker")
        if plan.compactRecognition == true {
            Text(L10n.text("tinyasr распознаёт речь после паузы. Для автоопределения языка нужен Whisper."))
                .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
        }
    }

    @MainActor private func runProbe() async {
        guard !probing, !model.adaptiveCalibrationActive else { return }
        expandedStage = nil
        stage = .memory
        probing = true
        defer { probing = false }
        let measured = await DeviceProbe.run { stage = $0 }
        if !Task.isCancelled {
            let saved = DeviceProbe.saved
            incompleteCheck = saved != measured
            probe = saved ?? measured
            model.objectWillChange.send()
        }
    }
    private func names(_ values: [SpeechLanguage]) -> String { values.map { TranslationLanguage.name($0.rawValue) }.joined(separator: ", ") }
    private var setupLanguageIndex: LanguageSearchIndex {
        LanguagePickerCatalogCache.setupIndex(interfaceLanguage: L10n.language)
    }
    private func matches(primary: Bool) -> [LanguageSearchIndex.Row] {
        let query = primary ? primarySearch : targetSearch
        return setupLanguageIndex.matchingRows(query: query).filter { primary || $0.id != setup.primaryID }
    }
    private func selectLanguage(_ id: String, primary: Bool) {
        if primary { setup.selectPrimary(id) }
        else if setup.targetIDs.contains(id) { setup.targetIDs.removeAll { $0 == id } }
        else { setup.targetIDs.append(id) }
    }
    #if os(macOS)
    private func submitLanguage(primary: Bool) {
        let query = (primary ? primarySearch : targetSearch).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        let results = matches(primary: primary)
        let index = setupLanguageIndex
        let candidates = results.count == 1 ? results : results.filter { index.exactMatch($0, query: query) }
        guard candidates.count == 1, let id = candidates.first?.id else { return }
        // Return confirms a target that is already checked. Only a row click toggles it off.
        if primary || !setup.targetIDs.contains(id) { selectLanguage(id, primary: primary) }
        focusedColumn = chatRouter.access.onlineMicrophone ? nil : (primary ? .targets : .translation)
    }
    #endif
    private func languageColumn(primary: Bool, showTitle: Bool = true) -> some View {
        let compact = setup.recognition && plan.compactRecognition == true
        return VStack(alignment: .leading, spacing: 8) {
            if showTitle {
                Text(primary ? L10n.text("Основной язык") : L10n.text("Языки перевода")).font(AppPlatform.panelBody.weight(.semibold))
                if primary {
                    Text(TranslationLanguage.name(setup.primaryID))
                        .font(AppPlatform.panelCaption).foregroundStyle(KatTheme.accent)
                        .accessibilityIdentifier("setup.selectedPrimary")
                } else {
                    Text(names(setup.languages.filter { $0.rawValue != setup.primaryID }))
                        .font(AppPlatform.panelCaption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            TextField(L10n.text("Поиск языка"), text: primary ? $primarySearch : $targetSearch)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled().font(AppPlatform.panelBody)
                .focused($focusedColumn, equals: primary ? .primary : .targets)
                .accessibilityIdentifier(primary ? "setup.search.primary" : "setup.search.targets")
                .id(primary ? SetupField.primary : SetupField.targets)
                #if os(macOS)
                .onSubmit { submitLanguage(primary: primary) }
                #else
                .onSubmit { focusedColumn = nil }
                #endif
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(matches(primary: primary)) { item in
                        Button {
                            focusedColumn = nil
                            selectLanguage(item.id, primary: primary)
                        } label: {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.title).font(AppPlatform.panelBody).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                    if compact && TinyASRPack.pack(for: SpeechLanguage(rawValue: item.id)) != nil {
                                        Text(verbatim: "tinyasr").font(AppPlatform.panelCaption).foregroundStyle(Color.accentColor)
                                            .accessibilityIdentifier("setup.tinyasr." + item.id)
                                    }
                                }
                                Spacer(minLength: 0)
                                if primary ? setup.primaryID == item.id : setup.targetIDs.contains(item.id) { Image(systemName: "checkmark.circle.fill") }
                            }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier((primary ? "setup.primary." : "setup.target.") + item.id)
                        Divider()
                    }
                }
            }.frame(height: 230)
        }.frame(maxWidth: .infinity)
    }
    /// The plan is ready before any download (all files installed and the user has not started one).
    private var alreadyInstalled: Bool { packages.restored && !started && complete }
    private func finish() async {
        guard await apply() else { return }
        dismiss(); await model.applyAutoTranslation(); await model.resumeAutomaticPreparation()
    }
    private func begin() async {
        guard await apply() else { return }
        #if os(iOS)
        started = true
        DownloadNotifications.$inlineSetup.withValue(true) { packages.startAll() }
        #else
        cancelled = false
        packages.startAll()
        // A space refusal starts no batch. Keep the current editor and selection intact.
        started = packages.downloadingAll || packages.canCancelBatch
        #endif
    }
    @discardableResult private func apply() async -> Bool {
        guard setup.isValid, !applying, termsAccepted, !model.adaptiveCalibrationActive else { return false }
        applying = true
        defer { applying = false }
        if automatic { packages.setAutoTranslation(true) }
        else {
            await model.selectTranslation(choice)
            guard !packages.autoTranslation, packages.selectedTranslation == choice else { return false }
        }
        if setup.recognition && TinySpeech.available {
            UserDefaults.standard.set(recognizer.rawValue, forKey: "recognitionPreference")
        }
        packages.saveLanguageSetup(plan)
        model.objectWillChange.send()
        model.languages = LanguageSelection(sourceID: setup.primaryID, targetID: setup.languages.first { $0.rawValue != setup.primaryID }!.rawValue, automaticRequested: false, twoWay: twoWay)
        saveAutomaticConsent()
        UserDefaults.standard.set(true, forKey: "languageSetupCompleted")
        return true
    }
}
