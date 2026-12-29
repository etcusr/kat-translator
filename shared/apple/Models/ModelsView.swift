import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif
import OfflineCore

/// Integrated model notices are available offline, including on the main screen
/// where a NavigationLink may have no enclosing navigation stack.
struct VoxNoticeView: View {
    @State private var showingTerms = false

    var body: some View {
        Button {
            showingTerms = true
        } label: {
            Label(L10n.text("VoxNexus · Действуют ограничения Gemma (§ 3.2)"), systemImage: "info.circle")
                .font(AppPlatform.panelCaption).fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading).padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("vox.terms")
        .sheet(isPresented: $showingTerms) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(verbatim: "Powered by VoxNexus").font(.headline)
                        Text(verbatim: CompactPack.terms ?? "").textSelection(.enabled)
                    }.padding()
                }
                .navigationTitle(L10n.text("Условия VoxNexus и Gemma")).katInlineTitle()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.text("Готово")) { showingTerms = false }
                            .accessibilityIdentifier("vox.terms.done")
                    }
                }
            }
            #if os(macOS)
            .frame(minWidth: 480, idealWidth: 620, minHeight: 420, idealHeight: 540)
            #endif
        }
    }
}

enum ModelSettingsCategory: Hashable {
    case translation, recognition, downloads
    var title: String {
        switch self {
        case .translation: return L10n.text("Перевод")
        case .recognition: return L10n.text("Распознавание речи")
        case .downloads: return L10n.text("Загрузки")
        }
    }
}

/// Embedded destinations; the shared Settings navigation owns back and close controls.
struct ModelsView: View {
    @ObservedObject var coordinator: PackageDownloadCoordinator
    @ObservedObject var session: ConversationPipeline
    @ObservedObject var model: AppModel
    var category: ModelSettingsCategory = .translation
    /// A package hint opens its existing card inside the selected category.
    var focus: PackageShortcut? = nil
    let remove: (ModelDownloader) async -> Void
    @ObservedObject private var downloadAccess = DownloadAccessSettings.shared
    @AppStorage("recognitionPreference") private var recognitionPreference: RecognitionPreference = .automatic
    @State private var details: TranslationModel?
    #if os(macOS)
    @State private var offerModelAlerts = false
    @State private var requestingModelAlerts = false
    #endif
    private let memory = ProcessInfo.processInfo.physicalMemory
    var body: some View {
        ScrollViewReader { proxy in
            List {
                switch category {
                case .translation: translationSections
                case .recognition: recognitionSections
                case .downloads: downloadSections
                }
            }.katSettingsList()
                .task(id: focus) {
                    guard let focus, let id = coordinator.modelsCardID(for: focus) else { return }
                    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                    withAnimation { proxy.scrollTo(id, anchor: .top) }
                }
        }.navigationTitle(category.title).katInlineTitle()
            .disabled(coordinator.cancellingBatch)
                .sheet(item: $details) { choice in
                    NavigationStack {
                        List {
                            KatPanelSection(L10n.text("На этом устройстве")) {
                                LabeledContent(L10n.text("Всего RAM"), value: L10n.bytes(Int64(memory)))
                                Text(ModelAdvice.recommendation(choice, memory: memory))
                                Text(ModelAdvice.explanation(choice, memory: memory))
                            }
                            KatPanelSection(L10n.text("Языки и качество")) {
                                NavigationLink {
                                    ModelLanguagesView(model: choice)
                                        .katDoneToolbar(identifier: "model.info.close") { details = nil }
                                } label: {
                                    HStack {
                                        Text(L10n.text("Доступные языки"))
                                        Spacer()
                                        Text("\(TranslationLanguage.supported(by: choice).count)")
                                            .foregroundStyle(.secondary)
                                    }
                                }.accessibilityIdentifier("model.languages.open")
                                    .accessibilityValue("\(TranslationLanguage.supported(by: choice).count)")
                                Text(L10n.text("Заявлено авторами: ") + ModelAdvice.languages(choice))
                                Text(choice == .qwen9B ? L10n.text("Это общий языковой охват Qwen, а не подтверждение одинакового качества перевода на всех языках.") : L10n.text("Качество зависит от языка и текста. Число языков само по себе не означает лучший перевод."))
                                Text(L10n.text("В меню приложения пока \(TranslationLanguage.supported(by: choice).count) языков. Список зависит от выбранной модели. Для Qwen новые направления доступны для пробного перевода. Для речи нужны отдельные модели распознавания и голоса; для камеры — распознавание текста."))
                                if let url = choice.modelCardURL { Link(L10n.text("Источник: описание модели"), destination: url) }
                            }
                            KatPanelSection(L10n.text("Память и скачивание")) {
                                Text(ModelMemoryAdvice.approximateRAM(choice))
                                LabeledContent(L10n.text("Файл модели"), value: L10n.bytes(coordinator.translationBytes(choice)))
                                Text(L10n.text("Размер файла — место в хранилище, а не расход RAM. При работе нужна дополнительная память для перевода, распознавания и озвучки. Общая RAM телефона не равна лимиту приложения."))
                                Text(L10n.text("Рекомендация предварительная: учитывает общий объём RAM и наши проверки, но не гарантирует стабильность при любой нагрузке. На непроверенном устройстве начните с короткой фразы."))
                            }
                        }.katSettingsList().navigationTitle(choice.title).katInlineTitle()
                            .katDoneToolbar(identifier: "model.info.close") { details = nil }
                    }.katSheetClose(identifier: "model.info.close") { details = nil }
                }
    }
    @ViewBuilder private var translationSections: some View {
        KatPanelSection(L10n.text("Модель перевода")) {
            Text(ModelAdvice.startingPoint(memory: memory))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
                .id(PackageShortcut.translationCardID)
            Button {
                coordinator.setAutoTranslation(true); Task { await model.applyAutoTranslation() }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack { Text(L10n.text("Авто")).font(AppPlatform.panelHeading); Spacer(minLength: 4)
                        if coordinator.autoTranslation { Image(systemName: "checkmark.circle.fill") } }
                    Text(coordinator.autoPrefersVox
                         ? L10n.text("Для поддерживаемых пар Kat выбирает VoxNexus. Для остальных нужен Index 9B или онлайн-перевод через ChatGPT.")
                         : L10n.text("Автовыбор учитывает пару языков и установленные модели."))
                        .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                    Label(L10n.text("Рекомендуется"), systemImage: "checkmark.seal.fill").font(AppPlatform.panelCaption).foregroundStyle(.tint)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(.plain).accessibilityIdentifier("model.select.auto")
                .disabled(session.isBusy || model.changingTranslation || !coordinator.restored)
            ForEach(TranslationModel.selectable.filter { coordinator.availableForSetup($0) }) { choice in
                HStack(alignment: .top, spacing: 8) {
                    Button {
                        Task { await model.selectTranslation(choice) }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(choice.title).font(AppPlatform.panelHeading)
                                Spacer(minLength: 4)
                                if !coordinator.autoTranslation && coordinator.selectedTranslation == choice { Image(systemName: "checkmark.circle.fill") }
                            }
                            Text(L10n.bytes(coordinator.translationBytes(choice)) + L10n.text(" скачать · заявлено: ") + ModelAdvice.languages(choice))
                                .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                            Text(ModelMemoryAdvice.approximateRAM(choice)).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                            if !coordinator.autoTranslation && coordinator.recommends(choice, source: model.languages.runtimeSource, target: model.languages.runtimeTarget) {
                                Label(L10n.text("Рекомендуется для вашего устройства"), systemImage: "checkmark.seal.fill")
                                    .font(AppPlatform.panelCaption).foregroundStyle(.tint)
                                    .accessibilityIdentifier("model.recommended." + choice.rawValue)
                            }
                            Text(ModelAdvice.recommendation(choice, memory: memory))
                                .font(AppPlatform.panelCaption)
                                .foregroundStyle(choice == .mil12B || (memory < 10_500_000_000 && choice.defersRecognitionLoading) ? Color.orange : Color.primary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                        .accessibilityIdentifier("model.select." + choice.rawValue)
                        .accessibilityValue(coordinator.selectedTranslation == choice ? L10n.text("Выбрана") : L10n.text("Не выбрана"))
                        .disabled(session.isBusy || model.changingTranslation || !coordinator.restored)
                    Button { details = choice } label: {
                        Image(systemName: "info.circle").frame(width: 44, height: 44)
                    }.buttonStyle(.borderless)
                        .accessibilityLabel(L10n.text("Подробнее о ") + choice.title)
                        .accessibilityIdentifier("model.info." + choice.rawValue)
                }.padding(.vertical, 4)
                if choice == .voxNexus { VoxNoticeView() }
            }
            Text(L10n.text("Число языков заявлено авторами моделей. Для выбранной модели в приложении доступны \(TranslationLanguage.supported(by: coordinator.selectedTranslation).count); озвучка и камера имеют отдельные ограничения."))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
            if let url = coordinator.selectedTranslation.modelCardURL { Link(L10n.text("О модели и лицензии"), destination: url) }
            Button(L10n.text("Выгрузить из памяти")) { Task { await model.unload() } }
                .disabled(!session.isReady || session.isBusy || model.changingTranslation)
                .accessibilityIdentifier("model.unload").katStableAction()
            Text(L10n.text("Выбор другой модели освобождает память предыдущей. Скачанные файлы остаются на телефоне; удалить их можно отдельной кнопкой ниже."))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
        }
        #if os(macOS)
        MacIndexPackageRow(package: coordinator.indexMLX, coordinator: coordinator, remove: {
            await model.closeCamera(); await model.unload(); await coordinator.pauseAll(); await coordinator.indexMLX.remove()
        })
        ForEach(compactDownloaders, id: \.model.id) {
            item in PackageRow(downloader: item, coordinator: coordinator, remove: { await remove(item) })
        }
        #else
        ForEach(coordinator.translationDownloaders.filter { $0.compactPack == nil } + compactDownloaders, id: \.model.id) { item in
            PackageRow(downloader: item, coordinator: coordinator, remove: { await remove(item) })
        }
        #endif
    }
    private var compactDownloaders: [ModelDownloader] {
        CompactPack.voxAvailable ? [coordinator.vox] : []
    }
    @ViewBuilder private var recognitionSections: some View {
        Section {
            ForEach(RecognitionPreference.available(includeExperimental: Psy2NativeAPI.bundledBinary != nil, includeTinyASR: TinySpeech.available), id: \.self) { choice in
                Button {
                    recognitionPreference = choice
                    model.objectWillChange.send()
                    Task { await model.synchronizeRecognition() }
                } label: {
                    HStack {
                        Text(recognitionTitle(choice)).foregroundStyle(.primary)
                        Spacer()
                        if recognitionPreference == choice { Image(systemName: "checkmark").foregroundStyle(KatTheme.accent) }
                    }.frame(minHeight: 28).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .accessibilityIdentifier("settings.recognition." + choice.rawValue)
                    .accessibilityAddTraits(recognitionPreference == choice ? .isSelected : [])
            }
        } header: { Text(L10n.text("Распознавание речи")) } footer: {
            Text(L10n.text("Авто выбирает распознаватель по языку. В ручном режиме используется только выбранный движок; его пакет нужно скачать в разделе моделей. Выбор применяется со следующей записи и не меняет модель перевода."))
            if recognitionPreference == .ultra {
                Text(L10n.text("Ultra поддерживает 25 языков, включая русский и английский. Для остальных выберите Авто или Whisper."))
            }
            if recognitionPreference.experimentalPsy2 {
                Text(L10n.text("Psy2 — экспериментальное распознавание. Выберите русский или английский вручную."))
            }
            if let issue = model.voiceLanguageIssue {
                if let shortcut = model.voiceIssueShortcut, case .recognition = shortcut {
                    PackageHintButton(text: issue, shortcut: shortcut, packages: coordinator)
                } else { Text(issue) }
            }
        }
        if recognitionPreference == .automatic, model.adaptiveCalibrationAvailable {
            Section {
                if let profile = model.adaptiveCalibrationProfile {
                    ForEach(profile.scores, id: \.engine) { score in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(score.engine.name)
                                Spacer()
                                if score.engine == model.adaptiveCalibratedEngine {
                                    Image(systemName: "checkmark").foregroundStyle(KatTheme.accent)
                                }
                            }
                            Text(verbatim: "WER " + score.wordErrorRate.formatted(.percent.precision(.fractionLength(1))) +
                                 " · " + score.medianSeconds.formatted(.number.precision(.fractionLength(2))) + " s")
                                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(L10n.text("Проверка скорости и качества") + " · " + L10n.text("Быстрая настройка"))
                    .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
                #if os(iOS)
                Text(L10n.text("Измерения не меняют распознавание до проверки на устройстве."))
                    .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
                #else
                Text(L10n.text("Авто: прежние правила для других языков, двухсторонней речи и длинной записи."))
                    .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
                #endif
            } header: {
                Text(L10n.text("Авто: короткие законченные записи"))
            }
            .accessibilityIdentifier("settings.recognition.adaptiveCalibration")
        }
        KatPanelSection(L10n.text("Распознавание речи")) {
            if TinySpeech.available {
                Text(L10n.text("С VoxNexus режим «Авто» выбирает tinyasr для поддерживаемых языков. Для остальных используются Whisper или Meta."))
                    .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
                Text(L10n.text("tinyasr распознаёт речь после паузы. Для автоопределения языка нужен Whisper."))
                    .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
            } else {
                Text(L10n.text("Авто: обычный Whisper для поддерживаемых им языков, включая русский и английский; Meta — для дополнительных. Ultra доступен вручную в настройках. Скачиваются только пакеты для выбранных языков."))
                    .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
            }
            Text(L10n.text("Первая подготовка распознавания может занять несколько минут. При смене языка может понадобиться загрузка другого распознавания."))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
        }
        #if os(iOS) && targetEnvironment(simulator) && KAT_LOOPBACK_TRANSFER
        if let pair = LoopbackPackage.recognitionPair {
            DownloadButton("Kat · RU + ES", items: coordinator.recognition.downloaders) {
                if ProcessInfo.processInfo.environment["KAT_TEST_ASR_PAIR"] != "manual" {
                    coordinator.startAll()
                } else {
                    coordinator.recognition.start(ids: pair.map(\.id))
                }
            }.accessibilityIdentifier("test.recognition.pair")
        }
        #endif
        ForEach(RecognitionPackages.definitions) { definition in
            RecognitionPackageRow(definition: definition, packages: coordinator.recognition, remove: {
                await model.unload(); await coordinator.recognition.remove(definition)
            })
        }
        if Psy2NativeAPI.bundledBinary != nil {
            ForEach(Psy2LocalCatalog.profiles) { profile in
                Psy2LocalPackageRow(profile: profile, packages: coordinator.recognition, busy: session.isBusy, remove: {
                    await model.unload()
                    await coordinator.recognition.removePsy2(profile)
                })
            }
        }
        PackageRow(downloader: coordinator.whisper, coordinator: coordinator, remove: { await remove(coordinator.whisper) })
        KatPanelSection(L10n.text("Дополнительное распознавание")) {
            Text(L10n.text("Meta Omnilingual добавляет голосовой ввод для 39 языков и вариантов из нашего списка, включая балийский. Для остальных остаётся Whisper. Новые направления экспериментальные; язык выбирается вручную."))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
            Link("Meta Omnilingual · Apache 2.0", destination: URL(string: "https://huggingface.co/facebook/omniASR-CTC-300M-v2")!)
        }
        PackageRow(downloader: coordinator.omnilingual, coordinator: coordinator, remove: { await remove(coordinator.omnilingual) })
    }
    @ViewBuilder private var downloadSections: some View {
        #if os(iOS) && targetEnvironment(simulator) && KAT_LOOPBACK_TRANSFER
        if let item = LoopbackPackage.item {
            PackageRow(downloader: item, coordinator: coordinator, remove: { await remove(item) })
        }
        #endif
        Section {
            #if os(macOS)
            Text(L10n.text("Модели выполняют перевод на Mac. После скачивания сеть для перевода не нужна."))
                .task { offerModelAlerts = await DownloadNotifications.canOfferNotifications() }
            if offerModelAlerts {
                Button(L10n.text("Уведомлять о готовности моделей…")) {
                    requestingModelAlerts = true
                    Task {
                        await DownloadNotifications.requestIfNeeded()?.value
                        offerModelAlerts = await DownloadNotifications.canOfferNotifications()
                        requestingModelAlerts = false
                    }
                }
                .disabled(requestingModelAlerts)
                .accessibilityIdentifier("models.enableCompletionNotifications")
            }
            #else
            Text(L10n.text("Модели выполняют перевод на iPhone. После скачивания сеть для перевода не нужна."))
            #endif
            Toggle(L10n.text("Автоматически скачивать необходимые модели по Wi-Fi"), isOn: $downloadAccess.automaticRequiredWiFi)
                .font(AppPlatform.settingsRowFont).accessibilityIdentifier("models.automaticRequiredWiFi")
            Text(L10n.text("Только выбранные языки и модели. Мобильный трафик не используется для автоматических загрузок."))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
            Toggle(L10n.text("Разрешить мобильный интернет"), isOn: $downloadAccess.allowCellular).font(AppPlatform.settingsRowFont)
                .accessibilityIdentifier("models.allowCellular")
            if coordinator.autoTranslation ? coordinator.autoPlan(coordinator.activeDownloadSetup).contains(.voxNexus) : coordinator.selectedTranslation == .voxNexus && CompactPack.voxAvailable {
                VoxNoticeView()
            }
            if !coordinator.restored { CatPreparationProgressView(label: L10n.text("Проверяю модели…")) }
            else if coordinator.downloadingAll {
                let progress = coordinator.setupProgress(coordinator.activeDownloadSetup, model: coordinator.selectedTranslation)
                CatDownloadProgressView(value: Double(progress.received), total: Double(progress.total), isActive: progress.status == .downloading)
                    #if os(iOS)
                    .modifier(DownloadProgressNote(received: progress.received, total: progress.total,
                                                   active: progress.status == .downloading))
                    #endif
                Button(L10n.text("Приостановить скачивание")) { Task { await coordinator.pauseAll() } }
            } else if !coordinator.setupReady(coordinator.activeDownloadSetup, model: coordinator.selectedTranslation) {
                let bytes = coordinator.setupBytes(coordinator.activeDownloadSetup, model: coordinator.selectedTranslation)
                let local = coordinator.setupLocalPreparationBytes(coordinator.activeDownloadSetup, model: coordinator.selectedTranslation)
                let network = max(0, bytes - local)
                DownloadButton(network == 0 && local > 0
                    ? L10n.text("Подготовить") + " · " + L10n.bytes(local)
                    : L10n.text("Скачать модели · ") + L10n.bytes(network),
                    items: coordinator.setupDownloadFiles(coordinator.activeDownloadSetup, model: coordinator.selectedTranslation)) {
                    coordinator.startAll()
                }.disabled(!coordinator.setupTermsAccepted(coordinator.activeDownloadSetup, model: coordinator.selectedTranslation))
            } else { Label(L10n.text("Пакеты для перевода готовы"), systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            CancelDownloadBatchButton(model: model, packages: coordinator)
            if let error = coordinator.errors["downloadSpace"] { Text(error).foregroundStyle(.red) }
            if let error = coordinator.errors["downloadBatch"] { Text(error).foregroundStyle(.red) }
            if let error = coordinator.errors["catalog"] { Text(error).foregroundStyle(.red) }
            if let error = coordinator.errors["retiredTranslationModels"] { Text(error).foregroundStyle(.red) }
        }
        KatPanelSection(L10n.text("Офлайн и восстановление")) {
            Text(L10n.text("Приостановленную загрузку можно продолжить, если сервер сохранил данные. Изменение мобильной сети применяется только к новой загрузке. Выбор, скачивание и удаление голосов доступны в разделе «Модели и голоса» → «Голоса и образцы»."))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
        }
    }
    private func recognitionTitle(_ preference: RecognitionPreference) -> String {
        switch preference {
        case .automatic: return L10n.text("Авто")
        case .tinyASR: return L10n.text("Экономный режим · tinyasr")
        case .ultra: return "Parakeet Ultra"
        case .whisper: return L10n.text("Whisper (классический)")
        case .psy2Metal: return "TranscribePsy2 · Metal"
        case .psy2Split: return "TranscribePsy2 · Core ML"
        }
    }
}
private struct ModelLanguagesView: View {
    let model: TranslationModel
    @State private var query = ""
    private var background: Color {
        #if os(macOS)
        AppPlatform.panelBackground
        #else
        Color(uiColor: .secondarySystemBackground)
        #endif
    }
    var body: some View {
        let index = LanguagePickerCatalogCache.index(model: model, automatic: false, online: false, interfaceLanguage: L10n.language)
        let matches = index.matchingRows(query: query)
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.title).font(AppPlatform.panelHeading)
                Text(L10n.text("Языки перевода в приложении: \(index.rows.count)"))
                    .accessibilityIdentifier("model.languages.count")
                Text(L10n.text("Распознавание речи, озвучка и перевод изображений могут поддерживать меньше языков."))
                    .font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L10n.text("Название или код языка"), text: $query)
                        .textFieldStyle(.plain).autocorrectionDisabled()
                        .accessibilityIdentifier("model.languages.search")
                }.padding(12).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }.padding(.horizontal, 16).padding(.top, 12)
            List {
                if matches.isEmpty { Text(L10n.text("Язык не найден")).foregroundStyle(.secondary) }
                ForEach(matches) { language in
                    HStack(spacing: 12) {
                        LanguageFlagBadge(languageID: language.id).frame(width: 34)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(language.title).font(AppPlatform.languageRowTitle)
                            Text(language.nativeName).font(AppPlatform.panelCaption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("model.languages.row." + language.id)
                }
            }.scrollContentBackground(.hidden).background(background)
        }.background(background).katPanelTypography().navigationTitle(L10n.text("Доступные языки")).katInlineTitle()
    }
}
struct CancelDownloadBatchButton: View {
    @ObservedObject var model: AppModel
    @ObservedObject var packages: PackageDownloadCoordinator
    @State private var confirming = false
    var body: some View {
        if packages.canCancelBatch {
            Button(L10n.text("Отменить всё"), role: .destructive) { confirming = true }
                .accessibilityIdentifier("download.batch.cancel")
                .alert(L10n.text("Отменить текущую загрузку?"), isPresented: $confirming) {
                    Button(L10n.text("Удалить файлы этой загрузки"), role: .destructive) {
                        Task { await model.unload(); await packages.cancelCurrentBatch() }
                    }.accessibilityIdentifier("download.batch.confirm")
                    Button(L10n.text("Продолжить загрузку"), role: .cancel) {}
                } message: {
                    Text(L10n.text("Будут удалены готовые и незавершённые файлы этой загрузки. Ранее установленные модели и голоса сохранятся.") + "\n\n" + packages.batchTitles)
                }
        }
    }
}

#if os(iOS)
/// Background sessions don't expose a reliable waiting-for-connectivity callback.
/// Only describe the visible byte count. Replaying a prefix isn't forward progress.
private struct DownloadProgressNote: ViewModifier {
    let received: Int64
    let total: Int64
    var active = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var furthest: Int64 = 0
    @State private var delayed: Int64?

    func body(content: Content) -> some View {
        let observing = active && scenePhase == .active && received >= 0 && received < total
        let checkpoint: Int64? = observing ? max(furthest, received) : nil
        VStack(alignment: .leading, spacing: 6) {
            content
            if let checkpoint, delayed == checkpoint {
                Text(L10n.text("Загрузка пока не продвигается."))
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("model.download.stalled")
            }
        }
        .task(id: checkpoint) {
            delayed = nil
            furthest = checkpoint ?? 0
            guard let checkpoint else { return }
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard !Task.isCancelled else { return }
            delayed = checkpoint
        }
        .onDisappear {
            delayed = nil
            furthest = 0
        }
    }
}
#endif

struct PackageRow: View {
    @ObservedObject var downloader: ModelDownloader
    @ObservedObject var coordinator: PackageDownloadCoordinator
    let remove: () async -> Void
    @State private var confirm = false
    var body: some View {
        KatPanelSection(downloader.model.title) {
            LabeledContent(L10n.text("Загрузка"), value: L10n.bytes(downloader.model.byteCount))
                .id(PackageShortcut.cardID(downloader.model.id))
            if downloader.model.id == TranslationModel.mil12B.rawValue {
                Label(L10n.text("Не рекомендуется: на iPhone 17 Pro приложение закрывалось из-за нехватки памяти."), systemImage: "exclamationmark.triangle")
                    .font(AppPlatform.panelFootnote).foregroundStyle(.orange)
            }
            if coordinator.installing.contains(downloader.model.id) {
                CatPreparationProgressView(label: L10n.text("Распаковка и проверка…"))
                Button(L10n.text("Отменить"), role: .destructive) { Task { await coordinator.cancel(downloader) } }
            } else if downloader.isManaging || !downloader.restored { ProgressView(L10n.text("Подготовка…")) }
            else if downloader.state.phase == .downloading {
                CatDownloadProgressView(value: Double(downloader.state.receivedBytes), total: Double(downloader.model.byteCount))
                    #if os(iOS)
                    .modifier(DownloadProgressNote(received: downloader.state.receivedBytes, total: downloader.model.byteCount))
                    #endif
                Text(L10n.bytes(downloader.state.receivedBytes)).font(AppPlatform.panelCaption)
                Button(L10n.text("Пауза")) { Task { await coordinator.pauseAll(); await downloader.pause() } }
                Button(L10n.text("Отменить"), role: .destructive) { Task { await coordinator.cancel(downloader) } }
            } else if downloader.state.phase == .checking {
                CatPreparationProgressView(label: L10n.text("Проверка целостности…"))
                Button(L10n.text("Отменить"), role: .destructive) { Task { await coordinator.cancel(downloader) } }
            } else if downloader.installedURL != nil {
                Label(coordinator.errors[downloader.model.id] == nil ? L10n.text("Скачано и проверено") : L10n.text("Нужна повторная установка"), systemImage: "checkmark.circle")
                    .accessibilityIdentifier("model.installed." + downloader.model.id)
                Button(L10n.text("Удалить"), role: .destructive) { confirm = true }
            } else {
                if downloader.state.phase == .paused {
                    CatDownloadProgressView(value: Double(downloader.state.receivedBytes), total: Double(downloader.model.byteCount), isActive: false)
                }
                Text(downloader.state.phase == .paused ? L10n.text("На паузе") : L10n.text("Не установлено"))
                    .foregroundStyle(.secondary)
                DownloadButton(downloader.state.phase == .paused ? L10n.text("Продолжить скачивание") : L10n.text("Скачать"), items: [downloader]) {
                    downloader.start(resuming: downloader.state.phase == .paused)
                }.disabled(!coordinator.restored || !(TranslationModel(rawValue: downloader.model.id).map { coordinator.accepts($0) } ?? true))
                    .accessibilityIdentifier("model.download." + downloader.model.id)
                #if os(macOS)
                Button(L10n.text("Импортировать скачанный файл…")) {
                    let panel = NSOpenPanel(); panel.allowsMultipleSelection = false; panel.canChooseDirectories = false
                    if panel.runModal() == .OK, let url = panel.url { Task { await downloader.importFile(url) } }
                }.disabled(!coordinator.restored || !(TranslationModel(rawValue: downloader.model.id).map { coordinator.accepts($0) } ?? true))
                #endif
            }
            if let error = coordinator.errors[downloader.model.id] ?? downloader.state.error { Text(error).foregroundStyle(.red).font(AppPlatform.panelFootnote) }
        }
        .confirmationDialog(L10n.text("Удалить пакет?"), isPresented: $confirm) {
            Button(L10n.text("Удалить"), role: .destructive) { Task { await remove() } }
        } message: { Text(L10n.text("Перед удалением активная обработка остановится. Пакет можно скачать снова.")) }
    }
}

/// Conservative guidance, not a measured working-set requirement or a compatibility guarantee.
enum ModelAdvice {
    static func languages(_ model: TranslationModel) -> String {
        switch model {
        case .voxNexus: return L10n.text("31 язык")
        case .gemma4B: return L10n.text("55 языков")
        case .index9B: return L10n.text("149 языков")
        case .index2B, .opusBig, .opusTiny, .opusDirections: return ""
        case .qwen9B: return L10n.text("201 язык и диалект")
        case .mil4B, .mil12B: return L10n.text("46 языков и вариантов")
        }
    }
    static func startingPoint(memory: UInt64) -> String {
        if CompactPack.voxAvailable {
            return L10n.text("VoxNexus для 31 языка и Index 9B для 149 языков.")
        }
        return L10n.text("Index 9B поддерживает 149 языков.")
    }
    static func recommendation(_ model: TranslationModel, memory: UInt64) -> String {
        switch model {
        case .voxNexus: return L10n.text("Быстрый перевод для поддерживаемых пар на любом устройстве.")
        case .index2B, .opusBig, .opusTiny, .opusDirections: return ""
        case .mil12B: return L10n.text("Не рекомендуется для iPhone")
        case .index9B:
            if CompactPack.voxAvailable { return L10n.text("Для остальных языковых пар или ручного выбора.") }
            return L10n.text("Index 9B поддерживает 149 языков.")
        case .qwen9B: return memory >= 10_500_000_000 ? L10n.text("Альтернатива Index · сравните качество") : L10n.text("Много памяти · для поддерживаемых пар можно выбрать VoxNexus")
        case .gemma4B: return memory < 6_000_000_000 ? L10n.text("Компактная · запас памяти ограничен") : L10n.text("Компактная · меньше расход памяти")
        case .mil4B: return memory < 6_000_000_000 ? L10n.text("Компактная · запас памяти ограничен") : L10n.text("Компактная альтернатива · для сравнения")
        }
    }
    static func explanation(_ model: TranslationModel, memory: UInt64) -> String {
        switch model {
        case .voxNexus: return L10n.text("VoxNexus переводит между 31 языком. Проверяйте числа, имена и даты.")
        case .index2B, .opusBig, .opusTiny, .opusDirections: return ""
        case .mil12B:
            return L10n.text("При использовании MiLMMT-46 12B на iPhone 17 Pro iOS закрывала приложение из-за нехватки памяти. Для повседневного перевода выберите Index 9B или Qwen 9B. На других устройствах устойчивость 12B не подтверждена.")
        case .index9B, .qwen9B:
            return memory >= 10_500_000_000
                ? L10n.text("На iPhone 17 Pro эти модели уже выполняли переводы. Более длинный текст, другие приложения и одновременная работа с речью могут увеличить нагрузку. Качество оценивайте на нужных вам языках.")
                : L10n.text("Эта модель требует много памяти. Для поддерживаемых языков можно выбрать VoxNexus.")
        case .gemma4B, .mil4B:
            return L10n.text("Более лёгкий вариант, если 9B не помещается или работает медленно. В наших пробах компактные модели допускали смысловые ошибки; меньший расход памяти не означает то же качество.")
        }
    }
}

#if os(macOS)
enum MacRecognitionTransfer {
    case idle, active, managing, verifying, paused

    static func status(phases: [TransferPhase], assembling: Bool, managing: Bool) -> Self {
        if managing { return .managing }
        if phases.contains(.downloading) { return .active }
        if phases.contains(.checking) || (assembling && !phases.isEmpty && phases.allSatisfy({ $0 == .installed })) {
            return .verifying
        }
        if assembling { return .active }
        return phases.contains(.paused) ? .paused : .idle
    }
}
#endif

private struct RecognitionPackageRow: View {
    let definition: RecognitionPackage
    @ObservedObject var packages: RecognitionPackages
    let remove: () async -> Void
    @State private var confirmRemove = false
    var body: some View {
        KatPanelSection(definition.title) {
            LabeledContent(L10n.text("Загрузка"), value: L10n.bytes(definition.manifest.expandedBytes))
                .id(PackageShortcut.cardID(definition.id))
            if packages.directories[definition.id] != nil {
                Label(L10n.text("Скачано и проверено"), systemImage: "checkmark.circle.fill")
                    .accessibilityIdentifier("model.installed." + definition.id)
                Button(L10n.text("Удалить"), role: .destructive) { confirmRemove = true }
            } else {
                transferControls(packages.parts(definition))
            }
            Link(definition.license, destination: definition.sourceURL).font(AppPlatform.panelCaption)
            if let error = packages.errors[definition.id] { Text(error).font(AppPlatform.panelFootnote).foregroundStyle(.orange) }
        }.confirmationDialog(L10n.text("Удалить пакет?"), isPresented: $confirmRemove) {
            Button(L10n.text("Удалить"), role: .destructive) { Task { await remove() } }
        }
    }
    @ViewBuilder private func transferControls(_ items: [ModelDownloader]) -> some View {
        let active = items.contains { $0.state.phase == .downloading }
        #if os(iOS)
        // A setup submits multiple packages together. busyID only tracks which one is being awaited.
        let paused = !active && items.contains { $0.state.phase == .paused }
        let busy = active || (!paused && packages.isMonitoring(definition))
        let managing = packages.cancellingID == definition.id || items.contains { $0.isManaging }
        let verifying = busy && !active && (items.contains { $0.state.phase == .checking } || items.allSatisfy { $0.installedURL != nil })
        #else
        let status = MacRecognitionTransfer.status(phases: items.map { $0.state.phase },
            assembling: packages.busyID == definition.id, managing: items.contains { $0.isManaging })
        let busy = status == .active
        let paused = status == .paused
        let managing = status == .managing
        let verifying = status == .verifying
        #endif
        if managing {
            ProgressView(L10n.text("Подготовка…"))
        } else if verifying {
            CatPreparationProgressView(label: L10n.text("Проверка целостности…"))
        } else {
            if busy || paused {
                let received = items.reduce(Int64(0)) { $0 + ($1.installedURL != nil ? $1.model.byteCount : min($1.state.receivedBytes, $1.model.byteCount)) }
                CatDownloadProgressView(value: Double(received), total: Double(definition.manifest.expandedBytes), isActive: active)
                    #if os(iOS)
                    .modifier(DownloadProgressNote(received: received, total: definition.manifest.expandedBytes, active: active))
                    #endif
            }
            if busy {
                #if os(iOS)
                Button(L10n.text("Пауза")) { Task { await packages.pauseTransfer(definition) } }
                    .accessibilityIdentifier("model.pause." + definition.id)
                #else
                Button(L10n.text("Пауза")) { Task { await packages.pause() } }
                #endif
            } else {
                if paused { Text(L10n.text("На паузе")).foregroundStyle(.secondary) }
                DownloadButton(paused ? L10n.text("Продолжить скачивание") : L10n.text("Скачать"), items: items) {
                    #if os(iOS)
                    if paused { packages.resumeTransfer(definition); return }
                    #endif
                    packages.start(ids: [definition.id])
                }
                #if os(iOS)
                .disabled((packages.busyID != nil && !paused) || items.contains { !$0.restored })
                #else
                // Mac downloads run serially, including a resumed package.
                .disabled(packages.busyID != nil || items.contains { !$0.restored })
                #endif
                .accessibilityIdentifier("model.download." + definition.id)
            }
            #if os(iOS)
            if (busy || paused) && packages.canCancelTransfer(definition) {
                Button(L10n.text("Отменить скачивание"), role: .destructive) {
                    Task { await packages.cancelTransfer(definition) }
                }.accessibilityIdentifier("model.cancel." + definition.id)
            }
            #endif
        }
    }

}


private struct Psy2LocalPackageRow: View {
    let profile: Psy2LocalProfile
    @ObservedObject var packages: RecognitionPackages
    let busy: Bool
    let remove: () async -> Void
    @State private var importing = false
    @State private var confirmRemove = false
    @State private var importError: String?
    var body: some View {
        KatPanelSection(profile.title) {
            LabeledContent(L10n.text("Загрузка"), value: L10n.bytes(profile.manifest.expandedBytes))
                .id(PackageShortcut.cardID(profile.id))
            Text(L10n.text("Импортируйте локальный проверенный пакет Psy2. Автоматической загрузки нет."))
                .font(AppPlatform.panelFootnote).foregroundStyle(.secondary)
            if packages.directories[profile.id] != nil {
                Label(L10n.text("Скачано и проверено"), systemImage: "checkmark.circle.fill")
                    .accessibilityIdentifier("model.installed." + profile.id)
                Button(L10n.text("Удалить"), role: .destructive) { confirmRemove = true }
                    .disabled(busy || packages.localBusyID != nil)
            } else {
                Button(L10n.text("Импортировать пакет")) { importing = true }
                    .disabled(busy || packages.localBusyID != nil || packages.busyID != nil)
                    .accessibilityIdentifier("model.import." + profile.id)
            }
            if packages.localBusyID == profile.id { ProgressView() }
            if let error = importError ?? packages.errors[profile.id] { Text(error).font(AppPlatform.panelFootnote).foregroundStyle(.orange) }
        }.fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder):
                importError = nil
                Task { await packages.importPsy2(profile, folder: folder) }
            case .failure(let error): importError = error.localizedDescription
            }
        }.confirmationDialog(L10n.text("Удалить пакет?"), isPresented: $confirmRemove) {
            Button(L10n.text("Удалить"), role: .destructive) { Task { await remove() } }
        }
    }
}
