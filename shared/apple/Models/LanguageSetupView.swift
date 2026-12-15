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

struct LanguageSetupView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var packages: PackageDownloadCoordinator
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var chatRouter = ChatAccount.shared.router
    @AppStorage("showTechnicalInfo") private var showTechnicalInfo = false
    @AppStorage("automaticSpeechVoice") private var automaticSpeechVoice = true
    @ObservedObject private var account = ChatAccount.shared
    @State private var setup: LanguageSetup
    @State private var primarySearch = ""
    @State private var targetSearch = ""
    @State private var started = false
    @State private var applying = false
    @State private var onlineSpaceError: String?
    @State private var draftChanged = false
    @State private var probe: DeviceProbeResult? = DeviceProbe.saved
    @State private var probing = false
    @FocusState private var focusedColumn: Int?
    init(model: AppModel) {
        self.model = model; packages = model.packages
        _setup = State(initialValue: model.packages.languageSetup)
        _recognizer = State(initialValue: model.packages.requestedRecognition)
        _draft = State(initialValue: model.packages.autoTranslation ? nil : model.packages.selectedTranslation)
    }
    @State private var draft: TranslationModel?
    @State private var recognizer: RecognitionPreference
    private var plan: LanguageSetup {
        packages.recognitionPlan(setup, translations: planned, requested: recognizer, automaticTranslation: automatic)
    }
    private var options: [TranslationModel] {
        guard let source = SpeechLanguage(rawValue: setup.primaryID) else { return [] }
        return TranslationModel.selectable.filter { item in
            guard item != .opusDirections, packages.availableForSetup(item), packages.accepts(item) else { return false }
            if item == .voxNexus { return true }
            return setup.languages.filter { $0 != source }.allSatisfy {
                item.supports(source: source, target: $0) && item.supports(source: $0, target: source)
            }
        }
    }
    private var manual: TranslationModel? { draft.flatMap { options.contains($0) ? $0 : nil } }
    private var automatic: Bool { manual == nil }
    private var choice: TranslationModel { manual ?? autoPlan.models.first ?? .opusDirections }
    private var planned: [TranslationModel] { automatic ? autoPlan.models : [choice] }
    private var termsAccepted: Bool { planned.allSatisfy { packages.accepts($0) } }
    private var autoPlan: (models: [TranslationModel], directions: [OpusDirectionPackage]) { packages.autoPlan(setup) }
    private var bytes: Int64 { packages.setupBytes(plan, model: choice, automatic: automatic) }
    private var complete: Bool { packages.setupReady(plan, model: choice, automatic: automatic) }
    private func size(_ value: Int64) -> String { L10n.bytes(value) }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    #if os(iOS)
                    ChatPlanSwitch(setup: true).disabled(started || applying || packages.downloadingAll)
                    if chatRouter.access == .automatic {
                        Text(L10n.text("В режиме «Авто» голос переводится на устройстве. Для текста и снимков сначала используется ChatGPT."))
                            .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                        skipDownloads
                    }
                    #else
                    ChatPlanLink().disabled(started || applying)
                    if chatRouter.enabled { skipDownloads }
                    #endif
                    if chatRouter.access.onlineMicrophone {
                        #if os(iOS)
                        onlineSetup
                        #endif
                    } else {
                        localSetup
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
                    .padding(.bottom, 24)
            }
            .katScreenSurface().navigationTitle(L10n.text("Ваши языки")).katInlineTitle()
            .katDoneToolbar(L10n.text("Позже"), enabled: !applying && !account.busy) { dismiss() }
            .safeAreaInset(edge: .bottom) {
                if chatRouter.access.onlineMicrophone {
                    #if os(iOS)
                    onlineActions
                    #endif
                } else {
                    localActions
                }
            }
        }.disabled(packages.cancellingBatch)
        .task(id: chatRouter.access.onlineMicrophone) {
            if !chatRouter.access.onlineMicrophone && probe == nil && !probing { await runProbe() }
        }
        .onChange(of: chatRouter.access.onlineMicrophone) { _, online in
            if online && draftChanged, let target = setup.languages.first(where: { $0.rawValue != setup.primaryID }) {
                model.languages = LanguageSelection(sourceID: setup.primaryID, targetID: target.rawValue)
            }
        }
        .onChange(of: model.languages) { _, pair in
            guard chatRouter.access.onlineMicrophone else { return }
            onlineSpaceError = nil
            let other = setup.targetIDs.filter { $0 != pair.sourceID && $0 != pair.targetID && $0 != setup.targetIDs.first }
            setup.primaryID = pair.sourceID
            setup.targetIDs = [pair.targetID] + other
        }
        .katSheetClose(enabled: !applying && !account.busy, identifier: "setup.close") { dismiss() }
        .interactiveDismissDisabled(packages.downloadingAll || account.busy)
        .preferredColorScheme(.dark).tint(KatTheme.accent)
    }

    private func continueToTranslator() {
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

    #if os(iOS)
    private var missingMicrophone: PackageShortcut? {
        guard let shortcut = model.voiceIssueShortcut, !packages.files(for: shortcut).isEmpty else { return nil }
        return shortcut
    }
    private var missingVoice: PackageShortcut? {
        guard let target = model.languages.runtimeTarget, target.hasVoice, !packages.canSpeak(target) else { return nil }
        return .voice(target)
    }
    private var onlineSetup: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text("Для текста и снимков достаточно войти в ChatGPT. Для разговора скачайте распознавание речи на iPhone."))
                .font(AppPlatform.panelBody).foregroundStyle(.secondary)
            LanguagePairPicker(selection: $model.languages, mode: .voice, model: packages.selectedTranslation,
                               app: model, packages: packages, compact: true)
            VStack(alignment: .leading, spacing: 12) {
                if let shortcut = missingMicrophone {
                    onlineSize(L10n.text("Распознавание речи"), shortcut)
                } else if let issue = model.voiceLanguageIssue {
                    Text(issue).font(.footnote).foregroundStyle(.orange)
                } else {
                    Label(L10n.text("Распознавание речи"), systemImage: "checkmark.circle")
                }
                Divider()
                if model.languages.runtimeTarget?.hasVoice == true {
                    Toggle(L10n.text("Озвучивать перевод"), isOn: $automaticSpeechVoice)
                        .accessibilityIdentifier("setup.online.speech")
                    if automaticSpeechVoice, let shortcut = missingVoice {
                        onlineSize(L10n.text("Голос") + " · " + TranslationLanguage.name(model.languages.targetID), shortcut)
                    }
                } else {
                    Text(L10n.text("Для этого языка пока доступен перевод без озвучки.")).font(.footnote)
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
        let shortcuts = [missingMicrophone, automaticSpeechVoice ? missingVoice : nil].compactMap { $0 }
        let needed = shortcuts.filter { packages.downloadProgress(for: $0) == nil }
        let files = needed.flatMap { packages.missingFiles(for: $0) }
        let bytes = DownloadAccessItem.maximumDownloadBytes(files.map(\.downloadAccessItem))
        return VStack(spacing: 10) {
            if let error = onlineSpaceError { Text(error).font(.footnote).foregroundStyle(.orange) }
            if !files.isEmpty {
                DownloadButton(items: files) {
                    let required = files.map { DownloadRequirement(id: $0.model.id, bytes: $0.model.byteCount, installed: $0.installedURL != nil) }
                    guard packages.checkDownloadSpace(required) else { onlineSpaceError = packages.errors["downloadSpace"]; return }
                    onlineSpaceError = nil
                    DownloadNotifications.$inlineSetup.withValue(true) {
                        for shortcut in needed { packages.start(shortcut) }
                    }
                    continueToTranslator()
                } label: {
                    Text(L10n.text("Скачать для разговора") + (bytes > 0 ? " · " + size(bytes) : ""))
                        .fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 34)
                }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                    .disabled(!packages.restored || (missingMicrophone != nil && packages.recognition.busyID != nil))
                    .accessibilityIdentifier("setup.online.download")
                skipDownloads
            } else {
                Button(L10n.text("Готово"), action: continueToTranslator)
                    .disabled(account.signInRequired)
                    .buttonStyle(.borderedProminent).foregroundStyle(.black).accessibilityIdentifier("setup.done")
            }
        }.disabled(account.busy).padding().frame(maxWidth: .infinity)
            .background(AppPlatform.badgeBackground).overlay(alignment: .top) { Divider() }
    }
    #endif

    @ViewBuilder private var localSetup: some View {
        deviceCheck
        if probe != nil {
            Text(L10n.text("Выберите языки. Общие модели скачиваются один раз, остальные можно добавить позже."))
                .font(AppPlatform.panelBody).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 12) {
                languageColumn(primary: true)
                languageColumn(primary: false)
            }.disabled(started || applying)
            // Leading alignment: centered toggles of different widths looked misaligned on Mac.
            VStack(alignment: .leading, spacing: 12) {
                Toggle(L10n.text("Распознавание речи"), isOn: $setup.recognition).accessibilityIdentifier("setup.recognition")
                if setup.recognition && TinySpeech.available && showDiagnostics {
                    recognitionPicker
                }
                Toggle(L10n.text("Озвучивание перевода"), isOn: $setup.speech).accessibilityIdentifier("setup.speech")
            }.font(AppPlatform.panelBody).frame(maxWidth: .infinity, alignment: .leading)
            // The iOS switch draws its track a few points past its frame; keep it inside the card edge.
            #if os(iOS)
            .padding(.trailing, 4)
            #endif
            .disabled(started || applying)
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.text("Нужные модели")).font(AppPlatform.panelHeading)
                if setup.recognition && TinySpeech.available && !showDiagnostics {
                    recognitionPicker
                }
                Picker(L10n.text("Модель перевода"), selection: Binding(get: { manual }, set: { draft = $0 })) {
                    Text(L10n.text("Авто")).tag(TranslationModel?.none)
                    ForEach(options) { item in Text(item.title).tag(Optional(item)) }
                }.disabled(started || applying).accessibilityIdentifier("setup.translation.picker")
                if automatic {
                    ForEach(autoPlan.models) { item in
                        SizeRow(L10n.text("Перевод") + " · " + item.title, size(packages.translationBytes(item)), identifier: "setup.translation.model")
                    }
                    ForEach(autoPlan.directions) { item in
                        SizeRow(L10n.text("Перевод") + " · OPUS " + item.route.direction, size(item.route.bytes))
                    }
                } else {
                SizeRow(L10n.text("Перевод") + " · " + choice.title, size(packages.translationBytes(choice)))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("setup.translation.model")
                    .accessibilityValue(choice.title)
                }
                if choice == .voxNexus && (!automatic || packages.autoPrefersVox) {
                    Text(L10n.text("Для поддерживаемых пар Kat выбирает VoxNexus. Для остальных использует установленный OPUS или Index 9B. Если их нет, Kat предложит скачать OPUS для нужного направления, когда оно доступно, или Index 9B."))
                        .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("setup.vox.fallback")
                }
                if planned.count == 1 {
                    Text(ModelAdvice.explanation(choice, memory: ProcessInfo.processInfo.physicalMemory))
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
            if planned.contains(.voxNexus) || planned.contains(.opusTiny) {
                Text(L10n.text("Встроенные пакеты загружаются, пока приложение открыто."))
                    .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            } else {
                Text(L10n.text("Загрузка продолжится в фоне. Не закрывайте приложение смахиванием."))
                .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            }
            #else
            Text(L10n.text("Можно свернуть окно: загрузка продолжится. Разрешите уведомления, чтобы узнать о готовности моделей."))
                .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            #endif
            if let error = packages.errors["downloadSpace"] { Text(error).foregroundStyle(.orange) }
            if started {
                if packages.downloadingAll { Text(L10n.text("Скачиваю выбранные пакеты…")).font(AppPlatform.panelCaption) }
                else if complete { Label(L10n.text("Пакеты для перевода готовы"), systemImage: "checkmark.circle") }
                else { Text(L10n.text("Загрузка не завершена. Проверьте подключение и продолжите скачивание.")).foregroundStyle(.orange) }
            }
        }
    }

    private var localActions: some View {
        VStack(spacing: 8) {
            if started {
                let progress = packages.setupProgress(plan, model: choice, automatic: automatic)
                CatDownloadProgressView(value: Double(progress.received), total: Double(progress.total), isActive: packages.downloadingAll && progress.status == .downloading, showsStory: true)
            }
            Text(!packages.restored ? L10n.text("Проверяю модели…") : alreadyInstalled ? L10n.text("Всё нужное уже скачано") : L10n.text("Осталось скачать: ") + size(bytes)).font(AppPlatform.panelHeading).accessibilityIdentifier("setup.bytes")
            if planned.contains(.voxNexus) {
                VoxNoticeView()
            } else {
                Text(L10n.text("Уже установленные файлы не скачиваются повторно."))
                    .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            }
            if packages.downloadingAll {
                Button(L10n.text("Приостановить скачивание")) { Task { await packages.pauseAll() } }
            } else if alreadyInstalled {
                // Nothing to download: Download stays inactive, Done saves the language choice.
                // Same shape and width for both, so the inactive Download does not read as plain text.
                HStack(spacing: 12) {
                    Button {} label: { Text(L10n.text("Скачать")).frame(minWidth: 110) }
                        .buttonStyle(.borderedProminent).foregroundStyle(Color.gray).fontWeight(.semibold)
                        .disabled(true).accessibilityIdentifier("setup.download")
                    Button { Task { await finish() } } label: { Text(L10n.text("Готово")).frame(minWidth: 110) }
                        .buttonStyle(.borderedProminent).foregroundStyle(Color.black).fontWeight(.semibold)
                        .disabled(!setup.isValid || applying || probe == nil || !termsAccepted)
                        .accessibilityIdentifier("setup.done")
                }
            } else {
                DownloadButton(complete && started ? L10n.text("Готово") : L10n.text("Скачать"), items: complete && started ? [] : packages.setupDownloadFiles(plan, model: choice, automatic: automatic)) {
                    if started && complete { dismiss(); Task { await model.applyAutoTranslation(); await model.loadAutomaticallyIfNeeded() } }
                    else { Task { await begin() } }
                }.buttonStyle(.borderedProminent).foregroundStyle(!setup.isValid || !packages.restored || applying || !termsAccepted ? Color.gray : Color.black).fontWeight(.semibold)
                    .disabled(!setup.isValid || !packages.restored || applying || probe == nil || !termsAccepted)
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
    /// Step 1: 3–5 s memory and GPU check before languages, so the plan fits this device.
    private var deviceCheck: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showDiagnostics || probe == nil {
                Text(L10n.text("Проверка устройства")).font(AppPlatform.panelHeading)
            }
            if let probe, !probing {
                if showDiagnostics {
                    let cpu = String(format: "%.0f", probe.cpuGbps), gpu = String(format: "%.0f", probe.gpuGbps), speed = String(format: "%.1f", probe.estimate9B)
                    Text(L10n.text("Память: \(cpu) ГБ/с · GPU: \(gpu) ГБ/с · Index 9B: ~\(speed) ток/с"))
                    .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                }
                let details = (autoPlan.models.map(\.title) + (autoPlan.directions.isEmpty ? [] : ["OPUS"])).joined(separator: " + ")
                let primary = TranslationLanguage.name(setup.primaryID)
                let targets = setup.targetIDs.map(TranslationLanguage.name).joined(separator: ", ")
                Text(showDiagnostics ? L10n.text("Рекомендуется") + " · " + details : primary + " ↔ " + targets)
                    .font(AppPlatform.panelBody).foregroundStyle(KatTheme.accent).accessibilityIdentifier("setup.recommendation")
                if showDiagnostics {
                    Button(L10n.text("Проверить снова")) { Task { await runProbe() } }.disabled(started || applying).accessibilityIdentifier("setup.probe")
                }
            } else {
                ProgressView()
                Text(L10n.text("Проверяю память и графический процессор, 3–5 секунд. Ничего не скачивается.")).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
            }
        }.padding().frame(maxWidth: .infinity, alignment: .leading).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 16))
    }
    @ViewBuilder private var recognitionPicker: some View {
        Picker(L10n.text("Модель распознавания"), selection: $recognizer) {
            Text(L10n.text("Авто")).tag(RecognitionPreference.automatic)
            Text(L10n.text("Экономный режим · tinyasr")).tag(RecognitionPreference.tinyASR)
            Text("Whisper").tag(RecognitionPreference.whisper)
            if recognizer == .ultra || recognizer.experimentalPsy2 {
                Text(recognizer == .ultra ? "Parakeet Ultra" : "TranscribePsy2").tag(recognizer)
            }
        }.accessibilityIdentifier("setup.recognition.picker")
        if plan.compactRecognition == true {
            Text(L10n.text("tinyasr распознаёт речь после паузы. Для автоопределения языка нужен Whisper."))
                .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
        }
    }

    private func runProbe() async { probing = true; probe = await DeviceProbe.run(); probing = false }
    private func names(_ values: [SpeechLanguage]) -> String { values.map { TranslationLanguage.name($0.rawValue) }.joined(separator: ", ") }
    private func languageColumn(primary: Bool) -> some View {
        let compact = setup.recognition && plan.compactRecognition == true
        return VStack(alignment: .leading, spacing: 8) {
            Text(primary ? L10n.text("Основной язык") : L10n.text("Языки перевода")).font(AppPlatform.panelBody.weight(.semibold))
            TextField(L10n.text("Поиск языка"), text: primary ? $primarySearch : $targetSearch)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled().font(AppPlatform.panelBody)
                .focused($focusedColumn, equals: primary ? 0 : 1)
                .accessibilityIdentifier(primary ? "setup.search.primary" : "setup.search.targets")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(TranslationLanguage.catalog.filter { item in item.available && TranslationModel.selectable.contains(where: { item.connected(to: $0) }) }.filter { $0.matches(primary ? primarySearch : targetSearch) && (primary || $0.id != setup.primaryID) }) { item in
                        Button {
                            focusedColumn = nil
                            draftChanged = true
                            if primary { setup.primaryID = item.id; setup.targetIDs.removeAll { $0 == item.id } }
                            else if setup.targetIDs.contains(item.id) { setup.targetIDs.removeAll { $0 == item.id } }
                            else { setup.targetIDs.append(item.id) }
                        } label: {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.displayName).font(AppPlatform.panelBody).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                    if compact && TinyASRPack.pack(for: SpeechLanguage(rawValue: item.id)) != nil {
                                        Text(verbatim: "tinyasr").font(.caption2).foregroundStyle(Color.accentColor)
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
        dismiss(); await model.applyAutoTranslation(); await model.loadAutomaticallyIfNeeded()
    }
    private func begin() async {
        guard await apply() else { return }
        started = true
        #if os(iOS)
        DownloadNotifications.$inlineSetup.withValue(true) { packages.startAll() }
        #else
        packages.startAll()
        #endif
    }
    @discardableResult private func apply() async -> Bool {
        guard setup.isValid, !applying, termsAccepted else { return false }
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
        model.languages = LanguageSelection(sourceID: setup.primaryID, targetID: setup.languages.first { $0.rawValue != setup.primaryID }!.rawValue, automaticRequested: false)
        UserDefaults.standard.set(true, forKey: "languageSetupCompleted")
        return true
    }
}
