import Foundation
import Combine
import OfflineCore

@MainActor final class PackageDownloadCoordinator: ObservableObject {
    static let shared = PackageDownloadCoordinator()
    let whisper = ModelDownloader.shared
    let recognition = RecognitionPackages()
    let vox = ModelDownloader(model: CompactPack.vox.descriptor)
    func accepts(_ choice: TranslationModel) -> Bool {
        guard TranslationModel.selectable.contains(choice) else { return false }
        // This integrated pack ships with LICENSE, NOTICE and the Gemma terms.
        // Never synthesize user consent. Standalone Gemma downloads keep their own gate.
        if choice == .voxNexus { return CompactPack.voxAvailable }
        return !choice.requiresGemmaTerms || gemmaAccepted
    }
    func availableForSetup(_ choice: TranslationModel) -> Bool {
        TranslationModel.selectable.contains(choice) && (choice != .voxNexus || CompactPack.voxAvailable)
    }
    func primaryRecognition(for preference: RecognitionPreference) -> URL? {
        if let id = preference.psy2PackageID {
            return Psy2NativeAPI.bundledBinary == nil ? nil : recognition.directories[id]
        }
        return whisper.installedURL
    }
    let omnilingual = ModelDownloader(model: ModelCatalog.omnilingual)
    var omnilingualDirectory: URL? { voiceDirectories[omnilingual.model.id] }
    let balineseVoice = ModelDownloader(model: ModelCatalog.balineseVoice)
    let balineseTokens = ModelDownloader(model: ModelCatalog.balineseTokens)
    var balineseComponents: [ModelDownloader] { [balineseVoice, balineseTokens] }
    let additionalVoices = AdditionalVoiceCatalog.catalog.packages.flatMap { $0.models.map { ModelDownloader(model: $0) } }
    // Catalog membership is immutable. Directory readiness and user choices
    // are not cached here, only the identities of downloader objects.
    private lazy var additionalVoiceByID = Dictionary(uniqueKeysWithValues: additionalVoices.map { ($0.model.id, $0) })
    private var voiceOptionsByLanguage: [SpeechLanguage: [ModelDownloader]] = [:]
    private func additionalParts(_ definition: VoicePackageDefinition) -> [ModelDownloader] {
        definition.parts.compactMap { additionalVoiceByID[$0.id] }
    }
    private func packageOwner(_ item: ModelDownloader) -> ModelDownloader {
        if let definition = AdditionalVoiceCatalog.catalog.package(containing: item.model.id),
           let owner = additionalParts(definition).first { return owner }
        if balineseComponents.contains(where: { $0 === item }) { return balineseVoice }
        if wayuComponents.contains(where: { $0 === item }) { return wayuVoice }
        return item
    }
    #if os(macOS)
    let indexMLX = MacIndexPackage()
    var indexTranslation: ModelDownloader { indexMLX.downloaders[0] }
    #else
    let indexTranslation = ModelDownloader(model: ModelCatalog.indexTranslation)
    #endif
    @Published private(set) var selectedTranslation = TranslationModel.restoredSelection(UserDefaults.standard.string(forKey: "selectedTranslationModel"))
    func singleFileTranslation(_ choice: TranslationModel) -> ModelDownloader? {
        switch choice {
        case .voxNexus: return vox
        case .index9B: return indexTranslation
        case .index2B: return nil
        case .opusBig, .opusTiny, .opusDirections, .gemma4B, .qwen9B, .mil4B, .mil12B: return nil
        }
    }
    var translationURL: URL? { translationURL(for: selectedTranslation) }
    func translationURL(for choice: TranslationModel) -> URL? {
        if choice == .voxNexus && !accepts(choice) { return nil }
        #if os(macOS)
        // The signed Mac bundle already contains the verified GGUF. Older
        // installations may have their own copy, which remains usable.
        if choice == .voxNexus {
            return vox.installedURL ?? CompactPack.bundledVoxURL
        }
        if choice == .index9B { return indexMLX.directory }
        #endif
        return singleFileTranslation(choice)?.installedURL
    }
    func translationFiles(_ choice: TranslationModel) -> [ModelDownloader] {
        #if os(macOS)
        if choice == .index9B { return indexMLX.downloaders }
        #endif
        return singleFileTranslation(choice).map { [$0] } ?? []
    }
    func translationBytes(_ choice: TranslationModel) -> Int64 {
        #if os(macOS)
        if choice == .index9B { return MacIndexPackage.bytes }
        #endif
        return singleFileTranslation(choice)?.model.byteCount ?? 0
    }
    var translationDownloaders: [ModelDownloader] {
        #if os(macOS)
        return indexMLX.downloaders + [vox]
        #else
        return [indexTranslation, vox]
        #endif
    }
    /// Auto follows the language pair and installed models.
    static func automaticTranslationEnabled(in defaults: UserDefaults) -> Bool {
        defaults.boolPreference(AutoTranslation.preferenceKey,
            fallback: defaults.string(forKey: "selectedTranslationModel") == nil)
    }
    @Published private(set) var autoTranslation: Bool = PackageDownloadCoordinator.automaticTranslationEnabled(in: .standard)
    func setAutoTranslation(_ value: Bool) { autoTranslation = value; UserDefaults.standard.set(value, forKey: AutoTranslation.preferenceKey) }
    var strongDevice: Bool { DeviceProbe.saved?.strong ?? false }
    var autoPrefersVox: Bool { CompactPack.voxAvailable }
    var prefersVox: Bool {
        autoTranslation ? autoPrefersVox : selectedTranslation == .voxNexus
    }
    func recommends(_ model: TranslationModel, source: SpeechLanguage? = nil, target: SpeechLanguage? = nil) -> Bool {
        if let target {
            return AutoTranslation.resolve(source: source ?? target, target: target, installed: availableForSetup) == model
        }
        return ModelMemoryAdvice.recommended(model, physicalMemory: ProcessInfo.processInfo.physicalMemory,
                                             compactAvailable: CompactPack.voxAvailable)
    }
    var routesByPair: Bool { autoTranslation || selectedTranslation == .voxNexus }

    /// Return the proposed model even when it still needs a download. Never
    /// infer readiness for one direction from the presence of a different one.
    func modelForPair(source: SpeechLanguage?, target: SpeechLanguage) -> TranslationModel {
        guard autoTranslation || prefersVox else { return selectedTranslation }
        // For automatic recognition this is a seed. Resolve again once the source is known.
        // An existing Index-only installation can keep working without a new download.
        if autoTranslation || source == nil,
           let ready = AutoTranslation.resolve(source: source ?? target, target: target,
                                               installed: { self.translationURL(for: $0) != nil }) {
            return ready
        }
        return AutoTranslation.resolve(source: source ?? target, target: target, installed: availableForSetup) ?? .index9B
    }
    func readyURL(for choice: TranslationModel, source: SpeechLanguage?, target: SpeechLanguage) -> URL? {
        guard choice.supports(source: source ?? target, target: target) else { return nil }
        return translationURL(for: choice)
    }
    func resolvedTranslation(source: SpeechLanguage, target: SpeechLanguage) -> TranslationModel? {
        let model = modelForPair(source: source, target: target)
        return readyURL(for: model, source: source, target: target) == nil ? nil : model
    }
    var translationResolver: TranslationResolver? { translationResolver(selectingModel: true) }
    /// The floating translator may resolve another pair without rewriting the
    /// model selected by the primary workspace.
    func translationResolver(selectingModel: Bool) -> TranslationResolver? {
        guard routesByPair else { return nil }
        return { [weak self] source, target in
            guard let self, let model = self.resolvedTranslation(source: source, target: target),
                  let url = self.translationURL(for: model) else { throw PipelineError.modelLanguageUnavailable }
            if selectingModel && self.autoTranslation && self.selectedTranslation != model {
                self.selectTranslation(model)
            }
            return TranslationInstallation(model: model, url: url)
        }
    }
    /// One multilingual model handles both directions. Defer Index for mixed lists.
    func autoPlan(_ setup: LanguageSetup) -> [TranslationModel] {
        guard autoPrefersVox && VoxNexus.coversAny(setup) else { return [.index9B] }
        #if os(iOS)
        // Match modelForPair: an existing Index installation is enough. An
        // explicit Vox selection can still request the compact pack.
        if translationURL(for: .voxNexus) == nil, translationURL(for: .index9B) != nil,
           setup.languages.allSatisfy({ TranslationLanguage.details($0).connected(to: .index9B) }) {
            return [.index9B]
        }
        #endif
        return [.voxNexus]
    }
    var translationTermsAccepted: Bool { accepts(selectedTranslation) }
    func setupTermsAccepted(_ setup: LanguageSetup, model: TranslationModel) -> Bool {
        (autoTranslation ? autoPlan(setup) : [model]).allSatisfy(accepts)
    }
    func selectTranslation(_ model: TranslationModel) {
        guard TranslationModel.selectable.contains(model) else { return }
        selectedTranslation = model
        Self.persistTranslation(model, automatic: autoTranslation, in: .standard)
    }
    static func persistTranslation(_ model: TranslationModel, automatic: Bool, in defaults: UserDefaults) {
        // On first launch Auto is implicit. Saving the routed model without
        // its mode would make the next launch treat it as a manual choice.
        if automatic && defaults.object(forKey: AutoTranslation.preferenceKey) == nil {
            defaults.set(true, forKey: AutoTranslation.preferenceKey)
        }
        defaults.set(model.rawValue, forKey: "selectedTranslationModel")
    }
    let russianVoice = ModelDownloader(model: ModelCatalog.russianVoice)
    let englishVoice = ModelDownloader(model: ModelCatalog.englishVoice)
    let irinaVoice = ModelDownloader(model: ModelCatalog.irinaVoice)
    let lessacVoice = ModelDownloader(model: ModelCatalog.lessacVoice)
    let supertonicVoice = ModelDownloader(model: ModelCatalog.supertonicVoice)
    let chineseVoice = ModelDownloader(model: ModelCatalog.chineseVoice)
    let makhamVoice = ModelDownloader(model: ModelCatalog.makhamVoice)
    let wayuVoice = ModelDownloader(model: ModelCatalog.wayuVoice)
    let wayuCurves = ModelDownloader(model: ModelCatalog.wayuCurves)
    let wayuDecoder = ModelDownloader(model: ModelCatalog.wayuDecoder)
    let wayuStyles = ModelDownloader(model: ModelCatalog.wayuStyles)
    var wayuComponents: [ModelDownloader] { [wayuVoice, wayuCurves, wayuDecoder, wayuStyles] }
    func components(_ item: ModelDownloader) -> [ModelDownloader] {
        if let definition = AdditionalVoiceCatalog.catalog.package(containing: item.model.id) { return additionalParts(definition) }
        return packageOwner(item) === wayuVoice ? wayuComponents : packageOwner(item) === balineseVoice ? balineseComponents : [item]
    }
    let ocrRussian = ModelDownloader(model: ModelCatalog.ocrRussian)
    let ocrEnglish = ModelDownloader(model: ModelCatalog.ocrEnglish)
    func ocr(_ language: SpeechLanguage) -> ModelDownloader? { language == .russian ? ocrRussian : language == .english ? ocrEnglish : nil }
    private var validationDownloaders: [ModelDownloader] {
        #if DOWNLOAD_VALIDATION
        return DownloadValidationProbe.items
        #elseif os(iOS) && targetEnvironment(simulator) && KAT_LOOPBACK_TRANSFER
        return [LoopbackPackage.item].compactMap { $0 }
        #else
        return []
        #endif
    }
    var downloaders: [ModelDownloader] { [whisper, omnilingual, balineseVoice, balineseTokens] + translationDownloaders + [russianVoice, englishVoice, irinaVoice, lessacVoice, supertonicVoice, chineseVoice, wayuVoice, wayuCurves, wayuDecoder, wayuStyles, makhamVoice, ocrRussian, ocrEnglish] + additionalVoices + recognition.downloaders + validationDownloaders }
    var requiredDownloaders: [ModelDownloader] { translationFiles(selectedTranslation) }
    func voices(_ language: SpeechLanguage) -> [ModelDownloader] {
        if let options = voiceOptionsByLanguage[language] { return options }
        let options = catalogVoiceOptions(language)
        voiceOptionsByLanguage[language] = options
        return options
    }
    private func catalogVoiceOptions(_ language: SpeechLanguage) -> [ModelDownloader] {
        let additional = AdditionalVoiceCatalog.catalog.voices(language: language.rawValue).compactMap { additionalVoiceByID[$0.id] }
        switch language {
        // First choice for setup and playback. selectedVoice keeps manual choices and installed fallbacks.
        case .russian: return [irinaVoice, russianVoice, supertonicVoice] + additional
        case .english: return [lessacVoice, englishVoice, supertonicVoice] + additional
        case .chinese: return [chineseVoice] + additional
        case .thai: return [wayuVoice, makhamVoice] + additional
        case .lang_ban: return [balineseVoice] + additional
        default:
            let supertonicLanguages: Set<String> = ["ar", "de", "es", "fr", "hi", "it", "ja", "ko", "pt", "tr", "nl", "pl", "ro", "sv", "vi", "id", "uk", "cs", "el", "da", "hu", "fi", "sk", "bg", "lt", "sl", "et", "lv", "hr"]
            return (supertonicLanguages.contains(language.rawValue) ? [supertonicVoice] : []) + additional
        }
    }
    var selectedVoiceDirectories: [SpeechLanguage: URL] {
        Dictionary(uniqueKeysWithValues: SpeechLanguage.allCases.filter(\.hasVoice).compactMap { language in
            let selected = selectedVoice(language)
            return voiceDirectories[selected.model.id].flatMap { directory -> (SpeechLanguage, URL)? in
                if selected === makhamVoice {
                    guard var url = URLComponents(url: directory, resolvingAgainstBaseURL: false) else { return nil }
                    url.fragment = "makham"
                    return url.url.map { (language, $0) }
                }
                if selected === wayuVoice {
                    var url = URLComponents(url: directory, resolvingAgainstBaseURL: false)!
                    url.fragment = "wayu:" + WayuVoice.selected.rawValue
                    return (language, url.url!)
                }
                if selected.model.id == PocketVoiceCatalog.id {
                    guard let fallbackID = pocketFallbackID,
                          var url = URLComponents(url: directory, resolvingAgainstBaseURL: false) else { return nil }
                    url.fragment = "pocket:" + fallbackID
                    return url.url.map { (language, $0) }
                }
                if selected.model.id == "omnivoice-q8-base" {
                    var url = URLComponents(url: directory, resolvingAgainstBaseURL: false)!
                    url.fragment = "omni:" + language.rawValue
                    return (language, url.url!)
                }
                return (language, directory)
            }
        })
    }
    var selectedVoiceModelIDs: [SpeechLanguage: String] {
        Dictionary(uniqueKeysWithValues: selectedVoiceDirectories.map { language, url in
            let voice = selectedVoice(language)
            let suffix = voice === wayuVoice ? ":" + WayuVoice.selected.rawValue
                : voice.model.id == PocketVoiceCatalog.id ? ":" + (PocketVoiceCatalog.fallbackID(for: url) ?? "") : ""
            return (language, voice.model.id + suffix)
        })
    }
    var readyVoiceLanguageCount: Int { selectedVoiceDirectories.count }
    var missingVoiceDownloaders: [ModelDownloader] {
        var seen = Set<String>()
        return SpeechLanguage.allCases.filter(\.hasVoice).flatMap { components(selectedVoice($0)) }.filter {
            voiceDirectories[$0.model.id] == nil && seen.insert($0.model.id).inserted
        }
    }
    var missingVoiceBytes: Int64 { missingVoiceDownloaders.filter { $0.installedURL == nil }.reduce(0) { $0 + $1.model.byteCount } }
    var pocketFallbackID: String? {
        PocketVoiceCatalog.fallbackIDs.first { voiceDirectories[$0] != nil }
    }
    func canSelectVoice(_ item: ModelDownloader) -> Bool {
        voiceDirectories[item.model.id] != nil && (item.model.id != PocketVoiceCatalog.id || pocketFallbackID != nil)
    }
    func selectedVoice(_ language: SpeechLanguage) -> ModelDownloader {
        let id = UserDefaults.standard.string(forKey: "voice." + language.rawValue)
        let options = voices(language)
        if let chosen = options.first(where: { $0.model.id == id }),
           chosen.model.id != PocketVoiceCatalog.id || canSelectVoice(chosen) { return chosen }
        // Pocket is never implicitly selected, even if it is the only
        // installed English pack. Its original-text Piper fallback is required.
        let standard = options.filter { $0.model.id != PocketVoiceCatalog.id }
        if voiceDirectories[standard[0].model.id] == nil,
           let installed = standard.first(where: { voiceDirectories[$0.model.id] != nil }) { return installed }
        return standard[0]
    }
    func selectVoice(_ item: ModelDownloader, language: SpeechLanguage) {
        guard canSelectVoice(item), voices(language).contains(where: { $0 === item }) else { return }
        objectWillChange.send(); UserDefaults.standard.set(item.model.id, forKey: "voice." + language.rawValue)
    }
    func downloadVoice(_ item: ModelDownloader) {
        guard restored, !translationDownloaders.contains(where: { $0 === item }), item !== whisper else { return }
        if components(item).count > 1 { startVoiceQueue(components(item)); return }
        DownloadNotifications.started(packageOwner(item).model.id)
        if item.installedURL != nil { prepareVoice(item) }
        else { item.start(resuming: item.state.phase == .paused) }
    }
    @Published private(set) var voiceDirectories: [String: URL] = [:]
    @Published private(set) var installing = Set<String>()
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var downloadingAll = false
    @Published private(set) var cancellingBatch = false
    @Published private(set) var currentBatch: DownloadBatch = {
        guard let data = UserDefaults.standard.data(forKey: "currentDownloadBatch"),
              let value = try? JSONDecoder().decode(DownloadBatch.self, from: data) else { return DownloadBatch() }
        return value
    }()
    var canCancelBatch: Bool { !currentBatch.ids.isEmpty && !cancellingBatch }
    var batchTitles: String {
        Set(downloaders.filter { currentBatch.ids.contains($0.model.id) }.map { $0.model.title }).sorted().joined(separator: "\n")
    }
    private func persistBatch() {
        UserDefaults.standard.set(try? JSONEncoder().encode(currentBatch), forKey: "currentDownloadBatch")
    }
    /// Ends the current batch once all its files are installed, even if they completed outside the queue.
    func releaseCompletedBatch() {
        guard !cancellingBatch, !currentBatch.ids.isEmpty else { return }
        let installed = Set(downloaders.filter { $0.installedURL != nil }.map(\.model.id))
        if currentBatch.isComplete(installed: { installed.contains($0) }) { currentBatch = DownloadBatch(); persistBatch() }
    }
    @Published private(set) var downloadingVoices = false
    @Published private(set) var voiceQueueItems: [ModelDownloader] = []
    var voiceQueueTotalBytes: Int64 { voiceQueueItems.reduce(0) { $0 + $1.model.byteCount } }
    var voiceQueueReceivedBytes: Int64 {
        voiceQueueItems.reduce(0) { $0 + ($1.installedURL != nil ? $1.model.byteCount : min($1.state.receivedBytes, $1.model.byteCount)) }
    }
    var voiceQueueStatus: String {
        if voiceQueueItems.contains(where: { installing.contains($0.model.id) || $0.state.phase == .checking }) { return L10n.text("Проверяю файлы голоса…") }
        return L10n.text("Скачиваю голоса…")
    }
    @Published private(set) var restored = false
    @Published var gemmaAccepted = UserDefaults.standard.bool(forKey: "gemmaTermsAccepted") {
        didSet { UserDefaults.standard.set(gemmaAccepted, forKey: "gemmaTermsAccepted") }
    }
    private let store = PackageStore(root: ModelDownloader.root.appendingPathComponent("VoicePackages"), onUncachedVerification: ModelVerificationStatus.changed)
    private var manifests: [String: ModelPackage] = [:]
    private var jobs: [String: Task<Void, Never>] = [:]
    private var voiceQueueTask: Task<Void, Never>?
    private var queueTask: Task<Void, Never>?
    private var detachedSetupIDs = Set<String>()
    private var observers = Set<AnyCancellable>()
    private var restoreJob: Task<Void, Never>?
    var ready: Bool { translationURL != nil }
    func downloadPackageFailed(_ item: ModelDownloader) -> Bool {
        #if os(macOS)
        if indexMLX.contains(item) { return indexMLX.error != nil }
        #endif
        if let definition = RecognitionPackages.definitions.first(where: { $0.parts.contains { $0.id == item.model.id } }) { return recognition.errors[definition.id] != nil }
        return errors[packageOwner(item).model.id] != nil
    }
    func downloadReady(_ item: ModelDownloader) -> Bool {
        #if os(macOS)
        if indexMLX.contains(item) { return indexMLX.directory != nil }
        #endif
        guard item.installedURL != nil else { return false }
        if let definition = RecognitionPackages.definitions.first(where: { $0.parts.contains { $0.id == item.model.id } }) {
            return recognition.directories[definition.id] != nil
        }
        let owner = packageOwner(item).model.id
        if item === makhamVoice || manifests[owner] != nil || wayuComponents.contains(where: { $0 === item }) { return voiceDirectories[owner] != nil }
        return true
    }
    func canSpeak(_ language: SpeechLanguage) -> Bool { language.hasVoice && voiceDirectories[selectedVoice(language).model.id] != nil }
    private init() {
        let defaults = UserDefaults.standard
        RetiredTranslationModels.migratePreferences(defaults)
        for id in currentBatch.ids where id == RetiredTranslationModels.index2BID || RetiredTranslationModels.isLegacyPackage(id) {
            currentBatch.discard(id)
        }
        autoTranslation = defaults.boolPreference(AutoTranslation.preferenceKey, fallback: autoTranslation)
        let preference = RecognitionPreference.restoredSelection(defaults.string(forKey: "recognitionPreference"), includeExperimental: Psy2NativeAPI.bundledBinary != nil)
        defaults.set(preference.rawValue, forKey: "recognitionPreference")
        #if os(macOS)
        indexMLX.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &observers)
        #endif
        recognition.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &observers)
        do {
            guard let url = Bundle.main.url(forResource: "voice-manifests", withExtension: "json") else { throw PackageError.incomplete }
            let list = try JSONDecoder().decode([ModelPackage].self, from: Data(contentsOf: url))
            manifests = Dictionary(uniqueKeysWithValues: (list + [PocketVoiceCatalog.manifest]).map { ($0.id, $0) })
        } catch { errors["catalog"] = error.localizedDescription }
        for downloader in downloaders {
            downloader.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send(); DownloadLiveActivity.changed() }.store(in: &observers)
            downloader.$installedURL.dropFirst().sink { [weak self, weak downloader] url in
                guard url != nil, let self, let downloader else { return }
                // Published delivers before installedURL is assigned; install on the next actor turn.
                Task { @MainActor [weak self, weak downloader] in
                    guard let self, let downloader else { return }
                    self.prepareVoice(downloader)
                    self.releaseCompletedBatch()
                }
            }.store(in: &observers)
        }
    }
    func reportRetiredVoiceError(_ error: Error) {
        errors[ModelCatalog.wayuVoice.id] = L10n.text("Не удалось удалить старый тайский голос: \(error.localizedDescription)")
    }
    func reportRetiredRecognitionError(_ error: Error) {
        errors[RetiredWhisperKit.id] = error.localizedDescription
    }
    func reportRetiredTranslationError(_ error: Error) {
        errors["retiredTranslationModels"] = error.localizedDescription
    }
    func restore() async {
        if let restoreJob { await restoreJob.value; return }
        let job = Task {
            ModelVerificationStatus.shared.beginRestoration()
            defer { ModelVerificationStatus.shared.endRestoration() }
            await removeRetiredTranslationModels()
            await removeRetiredThaiVoice()
            await removeRetiredWhisperKit()
            for downloader in downloaders { await downloader.restore(); prepareVoice(downloader) }
            for job in jobs.values { await job.value }
            await recognition.restore()
            #if os(macOS)
            await indexMLX.restore()
            #endif
            restored = true
            releaseCompletedBatch()
            if UserDefaults.standard.bool(forKey: "downloadAllPending") {
                startAll(excluding: Set(UserDefaults.standard.stringArray(forKey: "detachedSetupIDs") ?? []))
            }
            if let pending = UserDefaults.standard.stringArray(forKey: "pendingVoiceIDs") {
                startVoiceQueue(pending.compactMap { id in downloaders.first { $0.model.id == id } })
            }
        }
        restoreJob = job; await job.value
    }
    func finishBackgroundDownload(_ downloader: ModelDownloader) async {
        #if os(macOS)
        if indexMLX.contains(downloader) { for item in indexMLX.downloaders { await item.restore() }; await indexMLX.assembleIfComplete(); return }
        #endif
        // Reattach only this package after a system relaunch. Revalidating every
        // installed model here can exhaust the finite background execution window.
        let definition = RecognitionPackages.definitions.first { $0.parts.contains { $0.id == downloader.model.id } }
        let related = definition.map { recognition.parts($0) } ?? components(downloader)
        for item in related { await item.restore() }
        prepareVoice(downloader)
        if let job = jobs[packageOwner(downloader).model.id] { await job.value }
        await recognition.assembleCompletedPackages()
        DownloadLiveActivity.changed()
    }
    private func prepareVoice(_ downloader: ModelDownloader) {
        guard !cancellingBatch else { return }
        #if os(macOS)
        if indexMLX.contains(downloader) { Task { await indexMLX.assembleIfComplete() }; return }
        #endif
        if let definition = AdditionalVoiceCatalog.catalog.package(containing: downloader.model.id), definition.kind != .archive {
            let id = definition.id
            let parts = additionalParts(definition)
            guard let package = manifests[id], parts.allSatisfy({ $0.installedURL != nil }),
                  jobs[id] == nil, voiceDirectories[id] == nil else { return }
            let files = Dictionary(uniqueKeysWithValues: zip(definition.parts, parts).map { ($0.0.path, $0.1.installedURL!) })
            installing.insert(id); errors[id] = nil
            jobs[id] = Task {
                let background = DownloadBackgroundWork()
                defer { background.end() }
                defer { installing.remove(id); jobs[id] = nil; DownloadLiveActivity.changed() }
                do {
                    let ready = try await store.readyDirectory(for: package)
                    let directory: URL
                    if let ready { directory = ready }
                    else if let preparation = definition.piperPreparation, let model = files["model.onnx"] {
                        directory = try await store.installPiper(model: model, preparation: preparation, package: package)
                    } else { directory = try await store.install(files: files, package: package) }
                    try Task.checkCancellation()
                    for part in parts { voiceDirectories[part.model.id] = directory }
                    DownloadLiveActivity.changed()
                    await DownloadNotifications.ready(id, title: downloader.model.title)
                } catch is CancellationError {} catch { errors[id] = error.localizedDescription }
            }
            return
        }
        if balineseComponents.contains(where: { $0 === downloader }) {
            let id = balineseVoice.model.id
            guard let package = manifests[id], let model = balineseVoice.installedURL, let tokens = balineseTokens.installedURL,
                  jobs[id] == nil, voiceDirectories[id] == nil else { return }
            installing.insert(id); errors[id] = nil
            jobs[id] = Task {
                let background = DownloadBackgroundWork()
                defer { background.end() }
                defer { installing.remove(id); jobs[id] = nil; DownloadLiveActivity.changed() }
                do {
                    let ready = try await store.readyDirectory(for: package)
                    let directory: URL
                    if let ready { directory = ready }
                    else { directory = try await store.install(files: ["model.onnx": model, "tokens.txt": tokens], package: package) }
                    try Task.checkCancellation()
                    for item in balineseComponents { voiceDirectories[item.model.id] = directory }
                    DownloadLiveActivity.changed()
                    await DownloadNotifications.ready(id, title: balineseVoice.model.title)
                } catch is CancellationError {} catch { errors[id] = error.localizedDescription }
            }
            return
        }
        let id = downloader.model.id
        if downloader === makhamVoice {
            guard let file = downloader.installedURL, voiceDirectories[id] == nil else { return }
            voiceDirectories[id] = file.deletingLastPathComponent()
            Task { DownloadLiveActivity.changed()
                await DownloadNotifications.ready(id, title: downloader.model.title) }
            return
        }
        if wayuComponents.contains(where: { $0 === downloader }) {
            if wayuComponents.allSatisfy({ $0.installedURL != nil }), let directory = wayuVoice.installedURL?.deletingLastPathComponent() {
                for item in wayuComponents { voiceDirectories[item.model.id] = directory }
                Task { DownloadLiveActivity.changed()
                    await DownloadNotifications.ready(wayuVoice.model.id, title: wayuVoice.model.title) }
            }
            return
        }
        guard let package = manifests[id], let archive = downloader.installedURL, jobs[id] == nil, voiceDirectories[id] == nil else { return }
        installing.insert(id); errors[id] = nil
        jobs[id] = Task {
            let background = DownloadBackgroundWork()
            defer { background.end() }
            defer { installing.remove(id); jobs[id] = nil; DownloadLiveActivity.changed() }
            do {
                let ready = try await store.readyDirectory(for: package)
                let directory: URL
                if let ready { directory = ready }
                else { directory = try await store.install(archive: archive, package: package) }
                try Task.checkCancellation(); voiceDirectories[id] = directory
                DownloadLiveActivity.changed()
                await DownloadNotifications.ready(id, title: downloader.model.title)
            } catch is CancellationError { }
            catch { errors[id] = error.localizedDescription }
        }
    }
    #if os(macOS)
    func startIndexMLX() {
        guard restored, checkDownloadSpace(indexMLX.requirements) else { return }
        indexMLX.start()
    }
    #endif
    func startAll() { startAll(excluding: []) }
    private func startAll(excluding excluded: Set<String>) {
        guard !downloadingAll, !cancellingBatch, restored else { return }
        let setup = activeDownloadSetup
        guard setupTermsAccepted(setup, model: selectedTranslation) else { return }
        let requirements = setupRequirements(setup, model: selectedTranslation).filter { !excluded.contains($0.id) }
        guard checkDownloadSpace(requirements) else { return }
        currentBatch.include(requirements); persistBatch()
        detachedSetupIDs = excluded
        UserDefaults.standard.set(excluded.sorted(), forKey: "detachedSetupIDs")
        downloadingAll = true; UserDefaults.standard.set(true, forKey: "downloadAllPending")
        let required = setupFiles(setup, model: selectedTranslation).filter { !excluded.contains($0.model.id) }
        for item in required where item.installedURL == nil {
            DownloadNotifications.started(packageOwner(item).model.id)
            item.start(resuming: item.state.phase == .paused)
        }
        let recognitionIDs = recognitionIDs(for: setup)
        #if os(iOS)
        recognition.startSetup(ids: recognitionIDs, excludingParts: excluded)
        #else
        recognition.start(ids: Array(recognitionIDs))
        #endif
        queueTask = Task {
            defer {
                downloadingAll = false; queueTask = nil; UserDefaults.standard.set(false, forKey: "downloadAllPending")
                detachedSetupIDs.removeAll()
                UserDefaults.standard.removeObject(forKey: "detachedSetupIDs")
                if !Task.isCancelled, !cancellingBatch, setupReady(setup, model: selectedTranslation) {
                    currentBatch = DownloadBatch(); persistBatch()
                }
            }
            await recognition.waitForDownloads()
            guard !Task.isCancelled, recognitionIDs.filter({ $0 != LanguageSetup.omnilingualID && $0 != ModelDescriptor.turbo.id }).allSatisfy({ recognition.directories[$0] != nil }) else { return }
            for downloader in required {
                guard !Task.isCancelled else { return }
                // All transfers started above. A row action can detach this package
                // before we reach it or while we are waiting for one of its parts.
                let id = downloader.model.id
                while !detachedSetupIDs.contains(id), voiceTransferActive(downloader) {
                    do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
                }
                if detachedSetupIDs.contains(id) { continue }
                guard downloader.installedURL != nil else { return }
                prepareVoice(downloader)
                #if os(macOS)
                if indexMLX.contains(downloader) { await indexMLX.assembleIfComplete() }
                #endif
                let owner = packageOwner(downloader).model.id
                if let job = jobs[owner] { await job.value }
                if !detachedSetupIDs.contains(id), errors[owner] != nil { return }
            }
        }
    }
    /// Download just the translator for the displayed pair. Do not start the
    /// entire saved language plan when the user asks for a single package.
    func startPairTranslation(_ setup: LanguageSetup, selected: TranslationModel, automatic: Bool) {
        guard restored, automatic == autoTranslation, setup.isValid, setup.targetIDs.count == 1,
              let source = SpeechLanguage(rawValue: setup.primaryID),
              let target = setup.languages.first(where: { $0 != source }),
              selected == modelForPair(source: source, target: target),
              selected.supports(source: source, target: target), accepts(selected),
              readyURL(for: selected, source: source, target: target) == nil else { return }
        #if os(macOS)
        if selected == .index9B { startIndexMLX(); return }
        #endif
        guard let file = singleFileTranslation(selected), file.installedURL == nil,
              checkDownloadSpace([DownloadRequirement(id: file.model.id, bytes: file.model.byteCount, installed: false)]) else { return }
        file.start(resuming: file.state.phase == .paused)
    }
    /// Start only fresh assets required by the visible selected workflow.
    /// Never undo an explicit cancellation/removal; the transfer generation
    /// persists across launches. Remote transfers are captured Wi-Fi-only.
    func startAutomaticallyRequired(_ files: [ModelDownloader], blocked: Bool,
                                    start: () -> Void) async {
        guard restored, !blocked, !cancellingBatch, !downloadingAll, AppPlatform.isActive else { return }
        let needed = files.filter { $0.installedURL == nil }
        guard !needed.isEmpty else { return }
        func fresh() -> Bool {
            needed.allSatisfy {
                $0.restored && !$0.isManaging && $0.installedURL == nil &&
                $0.state.phase == .idle && $0.state.generation == 0
            }
        }
        let allLocal = needed.allSatisfy { $0.compactPack?.bundledURL != nil }
        let uncachedODR = needed.contains { $0.compactPack != nil && $0.compactPack?.bundledURL == nil }
        guard fresh(), allLocal || (DownloadAccessSettings.shared.automaticRequiredWiFi && !uncachedODR) else { return }
        let network: DownloadNetworkState = allLocal ? .offline : await DownloadNetworkMonitor.shared.currentState()
        guard !Task.isCancelled, AppPlatform.isActive, !cancellingBatch, !downloadingAll,
              RequiredDownloadPolicy.canStart(fresh: fresh(), allLocal: allLocal,
                                              includesUncachedODR: uncachedODR,
                                              approved: DownloadAccessSettings.shared.automaticRequiredWiFi,
                                              network: network) else { return }
        let requirements = needed.map { DownloadRequirement(id: $0.model.id, bytes: $0.model.byteCount, installed: false) }
        guard checkDownloadSpace(requirements) else { return }
        DownloadStartContext.$initiation.withValue(.automaticWiFiOnly) {
            DownloadNotifications.$inlineSetup.withValue(true) { start() }
        }
        // Expose the familiar batch cancellation flow for just newly started
        // files, preserving unrelated installed components. A busy/no-op
        // package start does not create an empty/phantom batch.
        let started = Set(needed.filter { $0.state.generation != 0 }.map { $0.model.id })
        if !started.isEmpty {
            currentBatch.include(requirements.filter { started.contains($0.id) }); persistBatch()
        }
    }

    func checkDownloadSpace(_ files: [DownloadRequirement]) -> Bool {
        errors["downloadSpace"] = nil
        let required = DownloadRequirement.missingBytes(files) * 2 + 256 * 1024 * 1024
        if let available = try? ModelDownloader.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage, available < required {
            errors["downloadSpace"] = L10n.text("Нужно \(L10n.bytes(required)) свободного места; доступно \(L10n.bytes(Int64(available))).")
            return false
        }
        return true
    }
    func startAllVoices() {
        startVoiceQueue(missingVoiceDownloaders)
    }
    private func startVoiceQueue(_ items: [ModelDownloader]) {
        guard restored, !items.isEmpty, checkDownloadSpace(items.map { DownloadRequirement(id: $0.model.id, bytes: $0.model.byteCount, installed: $0.installedURL != nil) }) else { return }
        for item in items where item.installedURL == nil {
            DownloadNotifications.started(packageOwner(item).model.id)
            item.start(resuming: item.state.phase == .paused)
        }
        if downloadingVoices {
            for item in items where !voiceQueueItems.contains(where: { $0 === item }) { voiceQueueItems.append(item) }
            persistVoiceQueue()
            return
        }
        voiceQueueItems = items
        downloadingVoices = true
        persistVoiceQueue()
        voiceQueueTask = Task {
            defer { downloadingVoices = false; voiceQueueTask = nil; UserDefaults.standard.removeObject(forKey: "pendingVoiceIDs") }
            // All files started above. Observe the packages independently so a paused
            // or failed part cannot block a different voice or trigger a silent retry.
            var prepared = Set<String>()
            while !Task.isCancelled {
                var waiting = false
                for item in voiceQueueItems {
                    if voiceTransferActive(item) {
                        waiting = true
                        continue
                    }
                    guard item.installedURL != nil else {
                        let parts = components(item)
                        if !parts.contains(where: voiceTransferActive) { detachVoice(parts) }
                        continue
                    }
                    guard voiceDirectories[item.model.id] == nil else { continue }
                    if prepared.insert(item.model.id).inserted { prepareVoice(item) }
                    let owner = packageOwner(item).model.id
                    if jobs[owner] != nil { waiting = true }
                    else if errors[owner] != nil { detachVoice(components(item)) }
                }
                guard waiting else { return }
                do { try await Task.sleep(nanoseconds: 200_000_000) } catch { return }
            }
        }
    }
    private func voiceTransferActive(_ item: ModelDownloader) -> Bool {
        item.state.phase == .downloading || item.state.phase == .checking || item.isManaging
    }
    private func persistVoiceQueue() {
        let pending = voiceQueueItems.filter { voiceDirectories[$0.model.id] == nil }.map { $0.model.id }
        if pending.isEmpty { UserDefaults.standard.removeObject(forKey: "pendingVoiceIDs") }
        else { UserDefaults.standard.set(pending, forKey: "pendingVoiceIDs") }
    }
    private func detachVoice(_ parts: [ModelDownloader]) {
        guard downloadingVoices else { return }
        let ids = Set(parts.map { $0.model.id })
        guard voiceQueueItems.contains(where: { ids.contains($0.model.id) }) else { return }
        voiceQueueItems.removeAll { ids.contains($0.model.id) }
        persistVoiceQueue()
    }
    private func stopTracking(_ parts: [ModelDownloader]) async {
        detachVoice(parts)
        detachFromSetup(parts)
    }
    func detachFromSetup(_ parts: [ModelDownloader]) {
        // Keep the remaining setup live across relaunch. Batch ownership still
        // belongs to the original plan until it finishes or the user discards it.
        guard downloadingAll, parts.contains(where: { currentBatch.ids.contains($0.model.id) }) else { return }
        detachedSetupIDs.formUnion(parts.map { $0.model.id })
        UserDefaults.standard.set(detachedSetupIDs.sorted(), forKey: "detachedSetupIDs")
    }
    func pauseVoice(_ item: ModelDownloader) async {
        let parts = components(item)
        await stopTracking(parts)
        for part in parts where part.state.phase == .downloading { await part.pause() }
    }
    func pauseVoiceDownloads() async {
        voiceQueueTask?.cancel(); await voiceQueueTask?.value
        for item in ([russianVoice, englishVoice, irinaVoice, lessacVoice, supertonicVoice, chineseVoice, makhamVoice] + wayuComponents + balineseComponents + additionalVoices) where item.state.phase == .downloading {
            await item.pause()
        }
    }
    func pauseAll() async {
        // Stop queue monitors before pausing tasks, otherwise they can resume a paused part.
        queueTask?.cancel(); voiceQueueTask?.cancel()
        await recognition.pause()
        #if os(macOS)
        await indexMLX.pause()
        #endif
        await pauseVoiceDownloads()
        queueTask?.cancel(); await queueTask?.value
        for downloader in downloaders where downloader.state.phase == .downloading { await downloader.pause() }
    }
    /// Delete only files absent when the current batch began. In particular,
    /// never pass a partial package to the ordinary whole-package remove API.
    func cancelCurrentBatch() async {
        guard canCancelBatch else { return }
        cancellingBatch = true
        defer { cancellingBatch = false; DownloadLiveActivity.changed() }
        let ids = currentBatch.ids
        errors["downloadBatch"] = nil
        await pauseAll()
        let items = downloaders.filter { ids.contains($0.model.id) }
        let owners = Set(items.map { packageOwner($0).model.id })
        for owner in owners { jobs[owner]?.cancel() }
        for owner in owners { await jobs[owner]?.value }
        // Stop verification before touching files; clear source references before
        // invalidating assembled packages so an observer cannot rebuild them.
        do {
            for item in items {
                // A separate Pause action may still be receiving resume data.
                // Let it finish before cancel consumes that data and its partial file.
                while item.isManaging { try await Task.sleep(for: .milliseconds(20)) }
                try Task.checkCancellation()
                await item.cancel()
                try await item.store.remove(item.model)
                await item.clearInstalledReference()
            }
            for definition in RecognitionPackages.definitions where definition.parts.contains(where: { ids.contains($0.id) }) { try await recognition.discardAssembly(definition) }
            #if os(macOS)
            if indexMLX.downloaders.contains(where: { ids.contains($0.model.id) }) { try await indexMLX.discardAssembly() }
            #endif
            for owner in owners {
                if let package = manifests[owner] { try await store.remove(package) }
                if let item = downloaders.first(where: { $0.model.id == owner }) {
                    for part in components(item) { voiceDirectories[part.model.id] = nil }
                }
                errors[owner] = nil
            }
            currentBatch = DownloadBatch(); persistBatch()
        } catch { errors["downloadBatch"] = error.localizedDescription }
    }
    func cancel(_ downloader: ModelDownloader) async {
        #if os(macOS)
        if indexMLX.contains(downloader) { queueTask?.cancel(); await queueTask?.value; await indexMLX.cancel(); return }
        #endif
        await stopTracking(components(downloader))
        let id = packageOwner(downloader).model.id
        jobs[id]?.cancel(); await jobs[id]?.value
        for item in components(downloader) { await item.cancel() }
    }
    func remove(_ downloader: ModelDownloader) async {
        #if os(macOS)
        if indexMLX.contains(downloader) { await cancel(downloader); await indexMLX.remove(); return }
        #endif
        if components(downloader).count > 1 {
            let owner = packageOwner(downloader)
            await cancel(owner)
            if let package = manifests[owner.model.id] {
                do { try await store.remove(package) }
                catch { errors[owner.model.id] = error.localizedDescription; return }
            }
            for part in components(downloader) { voiceDirectories[part.model.id] = nil }
            for item in components(downloader) {
                do { try await item.store.remove(item.model); await item.clearInstalledReference(); voiceDirectories[item.model.id] = nil }
                catch { errors[item.model.id] = error.localizedDescription }
            }
            return
        }
        await cancel(downloader)
        let id = downloader.model.id
        if let package = manifests[id] {
            do { try await store.remove(package); voiceDirectories[id] = nil }
            catch { errors[id] = error.localizedDescription; return }
        }
        // cancel resets phase, so deleting the stored file uses the store directly.
        do { try await downloader.removeStorage(); voiceDirectories[id] = nil }
        catch { errors[id] = error.localizedDescription }
        await downloader.clearInstalledReference()
    }
}
