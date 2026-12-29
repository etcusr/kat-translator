import SwiftUI
import Combine
import AVFoundation
import OfflineCore
#if os(iOS)
/// The shortcut can arrive before creation of the first window. Consume it once.
@MainActor final class ConversationRequest: ObservableObject {
    static let shared = ConversationRequest()
    @Published private(set) var pending: UUID?
    func open() { pending = UUID() }
    func consume(_ id: UUID) -> Bool {
        guard pending == id else { return false }
        pending = nil
        return true
    }
}

#endif

@MainActor final class AppModel: ObservableObject {
    let downloader = ModelDownloader.shared
    let packages = PackageDownloadCoordinator.shared
    let session: ConversationPipeline
    let chatAccount: ChatAccount
    let history: HistoryModel
    #if os(macOS)
    lazy var camera = CameraModel(packages: packages, history: history, router: chatAccount.router, beforePreparing: { [weak self] in await self?.unload() })
    #else
    lazy var camera = CameraModel(packages: packages, history: history)
    #endif
    @Published private(set) var usingCamera = false
    // Current input surface, independent of the tab that owns the last pipeline result.
    @Published private(set) var inputMode: ConversationMode? = .voice
    @Published private(set) var acceptsExternalInput = false
    // Calibration is an explicit Quick Setup operation only. Main translation
    // consumes already qualified evidence; no launch/idle/toggle initiates a test.
    @Published private(set) var adaptiveCalibrationActive = false
    private var adaptiveCalibrationTask: Task<Void, Never>?
    @Published private var adaptiveQuickSetupVisible = false
    private let adaptiveCalibrationEnabled: Bool
    private typealias AdaptiveContext = (key: AdaptiveASRKey, installed: [AdaptiveASREngine: URL])
    private func adaptiveCandidates(for source: SpeechLanguage) -> AdaptiveContext? {
        guard adaptiveCalibrationEnabled, packages.restored,
              source == .english || source == .russian || source.rawValue == "uk",
              TinySpeech.available, let tiny = packages.recognition.compactDirectories[TinyASRPack.east.id],
              let whisper = packages.whisper.installedURL,
              AdaptiveASREngine.tinyEast.matches(tiny), AdaptiveASREngine.whisper.matches(whisper) else { return nil }
        return (AppleAdaptiveASR.key(language: source), [.tinyEast: tiny, .whisper: whisper])
    }
    private var adaptiveContext: AdaptiveContext? {
        guard packages.requestedRecognition == .automatic, !languages.automaticRequested,
              !languages.twoWay, !onlineVoice, let source = languages.runtimeSource else { return nil }
        return adaptiveCandidates(for: source)
    }
    var adaptiveCalibrationProfile: AdaptiveASRProfile? {
        adaptiveContext.flatMap { AppleAdaptiveASR.saved($0.key) }
    }
    var adaptiveCalibratedEngine: AdaptiveASREngine? {
        guard let context = adaptiveContext, let prior = AppleAdaptiveASR.qualifiedPrior(context.key.language) else { return nil }
        if let profile = AppleAdaptiveASR.saved(context.key) {
            // A complete local profile with failed quality gates is not
            // overwritten by the general prior.
            return AdaptiveASRPolicy.winner(profile, prior: prior)
        }
        // No local measurements: choose only a deterministic, qualified
        // quality prior for these exact installed packages. No inference here.
        return AdaptiveASRPolicy.preferredQualifiedPrior(prior)
    }
    var adaptiveCalibrationAvailable: Bool { adaptiveContext != nil }
    func enterAdaptiveQuickSetup() { adaptiveQuickSetupVisible = true }
    func leaveAdaptiveQuickSetup() {
        adaptiveQuickSetupVisible = false
        cancelAdaptiveRecognitionCalibration()
    }
    private func adaptiveSetupContext(source: SpeechLanguage?, preference: RecognitionPreference,
                                      twoWay: Bool) -> AdaptiveContext? {
        guard preference == .automatic, !twoWay, !onlineVoice, let source else { return nil }
        return adaptiveCandidates(for: source)
    }
    func adaptiveSetupProfile(source: SpeechLanguage?, preference: RecognitionPreference,
                              twoWay: Bool) -> AdaptiveASRProfile? {
        adaptiveSetupContext(source: source, preference: preference, twoWay: twoWay).flatMap {
            AppleAdaptiveASR.saved($0.key)
        }
    }
    func adaptiveSetupAvailable(source: SpeechLanguage?, preference: RecognitionPreference, twoWay: Bool) -> Bool {
        adaptiveSetupContext(source: source, preference: preference, twoWay: twoWay) != nil
    }
    func adaptiveSetupCanStart(source: SpeechLanguage?, preference: RecognitionPreference, twoWay: Bool) -> Bool {
        guard let context = adaptiveSetupContext(source: source, preference: preference, twoWay: twoWay) else { return false }
        return adaptiveCalibrationTask == nil && adaptiveSetupIdle(context.key, installed: context.installed)
    }
    private func adaptiveSetupIdle(_ key: AdaptiveASRKey, installed: [AdaptiveASREngine: URL]) -> Bool {
        guard adaptiveQuickSetupVisible, !isShuttingDown, acceptsExternalInput, !onlineVoice,
              let current = adaptiveCandidates(for: key.language), current.key == key, current.installed == installed,
              !session.isBusy, !session.isPreparingRecognition, !session.isSpeaking,
              !usingCamera, !recorder.isRecording, !recorder.starting, !preparingRecording, !finishing,
              !importingAudio, !changingTranslation, history.playingID == nil, voicePreview.playing == nil,
              packages.recognition.busyID == nil, packages.recognition.localBusyID == nil,
              packages.currentBatch.ids.isEmpty,
              !packages.downloaders.contains(where: { [.checking, .downloading].contains($0.state.phase) }),
              !recoverWithLessMemory, AppleAdaptiveASR.admitted() else { return false }
        #if os(macOS)
        guard !externalOperation else { return false }
        #endif
        return true
    }
    /// The only production caller is the Quick Setup speed/quality test action.
    /// The draft defines the language without changing persistent manual choices.
    func startAdaptiveCalibrationFromQuickSetup(source: SpeechLanguage?, preference: RecognitionPreference, twoWay: Bool) {
        guard adaptiveCalibrationTask == nil,
              let context = adaptiveSetupContext(source: source, preference: preference, twoWay: twoWay),
              adaptiveSetupIdle(context.key, installed: context.installed) else { return }
        let key = context.key
        adaptiveCalibrationActive = true
        adaptiveCalibrationTask = Task(priority: .utility) { [weak self] in
            guard let self else { return }
            defer { self.adaptiveCalibrationActive = false; self.adaptiveCalibrationTask = nil }
            let started = ProcessInfo.processInfo.systemUptime
            let watchdog = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled, let self else { return }
                    if !self.adaptiveSetupIdle(key, installed: context.installed) ||
                       ProcessInfo.processInfo.systemUptime - started >= 45 {
                        self.cancelAdaptiveRecognitionCalibration()
                        return
                    }
                }
            }
            defer { watchdog.cancel() }
            do {
                let profile = try await AdaptiveASRCalibration.run(key: key, installed: context.installed,
                    backend: RoutedASRBackend()) { [weak self] in
                    self?.adaptiveSetupIdle(key, installed: context.installed) == true
                }
                guard !Task.isCancelled, self.adaptiveSetupIdle(key, installed: context.installed) else { return }
                AppleAdaptiveASR.save(profile, expected: key)
            } catch {
                // Incomplete/aborted runs retain previous complete profile.
            }
        }
    }
    func cancelAdaptiveRecognitionCalibration() { adaptiveCalibrationTask?.cancel() }
    private func drainAdaptiveRecognitionCalibration() async {
        let job = adaptiveCalibrationTask
        job?.cancel(); await job?.value
    }
    private func adaptiveRecognition(for source: SpeechLanguage?) -> AdaptiveASREngine? {
        guard let context = adaptiveContext, context.key.language == source,
              AppleAdaptiveASR.admitted(), !recoverWithLessMemory else { return nil }
        return adaptiveCalibratedEngine
    }
    #if os(iOS)
    private var beforeConversation: LanguageSelection?
    private var temporaryDirection = false

    func openConversation() {
        guard !isShuttingDown, !recorder.isRecording, !recorder.starting, !preparingRecording,
              !importingAudio, !finishing else { return }
        selectInputMode(.voice)
        guard !showLanguageSetup, languages.pair == nil,
              let pair = LanguagePair(languages.runtimeSource, languages.runtimeTarget) else { return }
        switch recognitionPreference {
        case .tinyASR: guard pair.hasTwoMicrophones else { return }
        case .whisper, .automatic: guard pair.canDetectVoice else { return }
        default: return
        }
        // The shortcut never rewrites the user's manual direction preference.
        beforeConversation = languages
        var temporary = languages
        temporary.automaticRequested = false
        temporary.twoWay = true
        temporaryDirection = true
        languages = temporary
        temporaryDirection = false
    }
    #endif

    func selectInputMode(_ mode: ConversationMode?) {
        if mode != .voice {
            cancelAdaptiveRecognitionCalibration()
            if preparingRecording { recordingStart.cancel() }
        }
        if inputMode != mode {
            invalidatePendingAudioImport()
            automaticPreparation.newOpportunity()
        }
        inputMode = mode
        #if os(iOS)
        if mode != .voice, let saved = beforeConversation {
            beforeConversation = nil
            temporaryDirection = true
            languages = saved
            temporaryDirection = false
        }
        #endif
    }
    var onlineVoice: Bool { chatAccount.router.access.onlineMicrophone }
    var isVoiceReady: Bool {
        inputMode == .voice && !usingCamera && session.isReady && session.preparedForOnlineVoice == onlineVoice && session.recognitionIsReady(
            for: microphoneSource,
            preference: recognitionPreference)
    }
    var canPrepareVoice: Bool {
        inputMode == .voice && !usingCamera && packages.restored && !showLanguageSetup &&
            voiceLanguageIssue == nil && (onlineVoice || (pairTranslationReady && packages.accepts(pairTranslation)))
    }
    private var inputPrepared: Bool {
        if inputMode == .voice { return isVoiceReady }
        return inputMode == .text && session.isReady && !session.preparedForOnlineVoice
    }
    func synchronizeRecognition() async {
        await drainAdaptiveRecognitionCalibration()
        guard !isShuttingDown, !recorder.isRecording, !recorder.starting else { return }
        if inputMode != .voice || usingCamera {
            await session.setRecognitionNeeded(false)
            return
        }
        #if os(iOS)
        // A pending file retry still owns the local translator, even in Online.
        if session.directionRetry != nil, !session.preparedForOnlineVoice, onlineVoice { return }
        #endif
        if packages.restored, !showLanguageSetup, !session.isBusy, !preparingRecording,
           session.isReady && session.preparedForOnlineVoice != onlineVoice {
            await load(resultMode: .voice)
            return
        }
        await refreshVoiceFiles()
        guard !isShuttingDown, !Task.isCancelled else { return }
        await session.setRecognitionNeeded(inputMode == .voice && !usingCamera,
            source: microphoneSource)
        if inputMode == .voice, let error = session.recognitionPreparationError {
            message = error
            automaticPreparation.suppress()
        } else if inputPrepared { automaticPreparation.newOpportunity() }
    }
    @Published private(set) var isShuttingDown = false
    #if os(macOS)
    private var shutdownTask: Task<Void, Never>?
    lazy var integration = MacIntegration(model: self)
    @Published var externalOperation = false
    @Published private(set) var screenImageRequestID = 0
    @Published private(set) var importingScreenImage = false
    private var screenImageTask: Task<Void, Never>?
    private var pendingScreenImage: (image: CGImage, languages: LanguageSelection, generation: Int)?
    func requestScreenImage(_ image: CGImage) {
        guard !isShuttingDown, !externalOperation, !session.isBusy, !recorder.isRecording,
              !recorder.starting, !finishing, !importingAudio, !changingTranslation,
              !camera.recognizing, !camera.opening, !camera.translation.working else { return }
        // Screen captures use the direction selected in the main window.
        pendingScreenImage = (image, languages, camera.router.generation)
        importingScreenImage = true; externalOperation = true
        screenImageRequestID += 1
    }
    // Wait for the Image tab before opening its model, so tab activation cannot invalidate OCR.
    func activateRequestedScreenImage() {
        guard screenImageTask == nil, let request = pendingScreenImage, !isShuttingDown else { return }
        pendingScreenImage = nil
        screenImageTask = Task {
            defer { importingScreenImage = false; externalOperation = false; screenImageTask = nil }
            languages = request.languages
            await openCamera()
            guard !Task.isCancelled, !isShuttingDown, request.generation == camera.router.generation else { return }
            camera.importPixels(request.image, screenCapture: true)
        }
    }
    #endif
    private var cameraSwitch = 0
    #if os(iOS)
    private var restoreConversationAfterCamera = false
    private var cameraConversationUnload: Task<Void, Never>?
    #endif
    let recorder = AudioRecorder()
    let voicePreview = VoicePreviewPlayer()
    static func savedLanguages() -> LanguageSelection {
        let defaults = UserDefaults.standard
        let old = defaults.string(forKey: "translationDirection") ?? "ru"
        let source = defaults.string(forKey: "translationSource") ?? (old == "en" ? "en" : "ru")
        let target = defaults.string(forKey: "translationTarget") ?? (source == "ru" ? "en" : "ru")
        let auto = defaults.object(forKey: "automaticLanguage") == nil ? old == "auto" : defaults.bool(forKey: "automaticLanguage")
        let selection = LanguageSelection(sourceID: source, targetID: target, automaticRequested: auto,
            twoWay: defaults.boolPreference("twoWayTranslation", fallback: true))
        return selection.isAvailable ? selection : LanguageSelection()
    }
    @Published var languages: LanguageSelection = AppModel.savedLanguages() {
        didSet {
            if oldValue != languages { invalidatePendingAudioImport() }
            #if os(iOS)
            if temporaryDirection {
                session.discardDirectionRetry()
                textLanguageChoice = nil
                return
            }
            beforeConversation = nil
            #endif
            UserDefaults.standard.set(languages.sourceID, forKey: "translationSource")
            UserDefaults.standard.set(languages.targetID, forKey: "translationTarget")
            UserDefaults.standard.set(languages.automaticRequested, forKey: "automaticLanguage")
            UserDefaults.standard.set(languages.twoWay, forKey: "twoWayTranslation")
            if oldValue != languages {
                cancelAdaptiveRecognitionCalibration()
                #if os(macOS)
                whisperDialog = nil
                #endif
                textLanguageChoice = nil
                session.discardDirectionRetry()
                let wasPrepared = session.isReady
                automaticPreparation.newOpportunity()
                Task {
                    await applyAutoTranslation()
                    if wasPrepared { await synchronizeRecognition() }
                    await loadAutomaticallyIfNeeded()
                }
            }
        }
    }
    func offersTwoWay(_ selection: LanguageSelection, mode: TranslationInput) -> Bool {
        guard !selection.automaticRequested,
              let pair = LanguagePair(selection.runtimeSource, selection.runtimeTarget) else { return false }
        if mode != .voice { return true }
        switch recognitionPreference {
        case .tinyASR: return pair.hasTwoMicrophones
        case .whisper, .automatic: return pair.canDetectVoice
        default: return false
        }
    }

    #if os(macOS)
    // An explicit switch for this conversation never changes the user's ASR preference.
    @Published private(set) var whisperDialog: LanguagePair?
    func useDialogDetection(_ enabled: Bool) async {
        guard !recorder.isRecording, !recorder.starting, !preparingRecording, !session.isBusy,
              !finishing, !importingAudio, inputMode == .voice, let pair = languages.pair,
              !enabled || (pair.canDetectVoice && packages.whisper.installedURL != nil) else { return }
        whisperDialog = enabled ? pair : nil
        session.discardDirectionRetry()
        await synchronizeRecognition()
    }
    #endif

    var recognitionPreference: RecognitionPreference {
        #if os(macOS)
        let selection = packages.effectiveRecognition
        if selection == .tinyASR, let pair = languages.pair, pair.canDetectVoice,
           packages.whisper.installedURL != nil {
            if whisperDialog == pair { return .whisper }
            // Unrelated languages in setup must not force two buttons for this pair.
            if packages.requestedRecognition == .automatic && packages.prefersWhisper { return .automatic }
        }
        #else
        let selection = packages.effectiveRecognition(for: languages)
        #endif
        return selection
    }
    var voicePair: LanguagePair? {
        guard let pair = languages.pair, pair.canDetectVoice,
              recognitionPreference == .automatic || recognitionPreference == .whisper else { return nil }
        return pair
    }
    var microphoneSource: SpeechLanguage? {
        voicePair != nil || languages.automaticActive(in: .voice) ? nil : languages.runtimeSource
    }
    var compactPair: LanguagePair? {
        guard let pair = languages.pair, recognitionPreference == .tinyASR,
              pair.hasTwoMicrophones else { return nil }
        return pair
    }
    var reverseRecognitionShortcut: PackageShortcut? {
        guard let pair = compactPair else { return nil }
        return recognitionCheckFiles.missingRecognitionPackage(for: pair.second).map { .recognition($0) }
    }
    @Published var textLanguageChoice: String?
    var usesTinyMicrophone: Bool {
        recognitionPreference == .tinyASR && TinyASRPack.pack(for: microphoneSource) != nil
    }
    /// The user's preference stays VoxNexus while an unsupported pair uses Index 9B.
    private func initialSource(for selection: LanguageSelection) -> SpeechLanguage? {
        guard !selection.automaticRequested else { return nil }
        if let pair = selection.pair, packages.routesByPair,
           packages.resolvedTranslation(source: pair.first, target: pair.second) == nil,
           packages.resolvedTranslation(source: pair.second, target: pair.first) != nil { return pair.second }
        return selection.runtimeSource
    }
    private func initialTarget(for selection: LanguageSelection) -> SpeechLanguage? {
        initialSource(for: selection).flatMap { selection.pair?.other(than: $0) } ?? selection.runtimeTarget
    }
    private var initialSource: SpeechLanguage? { initialSource(for: languages) }
    private var initialTarget: SpeechLanguage? { initialTarget(for: languages) }
    private func translationModel(for selection: LanguageSelection) -> TranslationModel {
        guard let target = initialTarget(for: selection) else { return packages.selectedTranslation }
        return packages.modelForPair(source: initialSource(for: selection), target: target)
    }
    private func translationReady(for selection: LanguageSelection) -> Bool {
        guard let target = initialTarget(for: selection) else { return false }
        return packages.readyURL(for: translationModel(for: selection), source: initialSource(for: selection), target: target) != nil
    }
    var pairTranslation: TranslationModel { translationModel(for: languages) }
    var pairTranslationReady: Bool { translationReady(for: languages) }
    #if os(macOS)
    func quickTranslationReady(_ selection: LanguageSelection) -> Bool {
        translationReady(for: selection) && packages.accepts(translationModel(for: selection))
    }
    /// usingCamera means the Image tab is selected, not that it is busy.
    /// Keep a finished image visible while handing over only the native model.
    func prepareQuickWorkspace() async -> Bool {
        guard externalOperation, !isShuttingDown, !Task.isCancelled else { return false }
        if !usingCamera { return true }
        guard !importingScreenImage, await camera.yieldIdleTranslationToQuick() else { return false }
        return allowsConversationWork(.quick) && !Task.isCancelled && !isShuttingDown
    }
    func quickMicrophoneSource(_ selection: LanguageSelection) -> SpeechLanguage? {
        selection.automaticActive(in: .voice) ? nil : selection.runtimeSource
    }
    func quickVoiceIssue(_ selection: LanguageSelection) -> String? {
        if !onlineVoice, let issue = languageIssue(for: selection) { return issue }
        guard let source = selection.runtimeSource,
              selection.automaticActive(in: .voice) || source.supportsRecognition ||
                (recognitionPreference == .tinyASR && TinyASRPack.pack(for: source) != nil) else {
            return PipelineError.recognitionUnavailable.localizedDescription
        }
        do { _ = try recognitionCheckFiles.recognitionURL(for: quickMicrophoneSource(selection)) }
        catch { return error.localizedDescription }
        return nil
    }
    #endif
    var needsPairTranslation: Bool { !pairTranslationReady || languageIssue != nil }
    func translationAccessChanged() async {
        session.discardDirectionRetry()
        guard !isShuttingDown, !usingCamera, !showLanguageSetup, packages.restored,
              !recorder.isRecording, !recorder.starting, !preparingRecording, !finishing,
              !importingAudio, !session.isBusy else { return }
        if session.preparedForOnlineVoice && !onlineVoice {
            await session.unload()
        }
        if !onlineVoice { await applyAutoTranslation() }
        guard inputMode != nil, !Task.isCancelled else { return }
        automaticPreparation.newOpportunity()
        if inputMode == .voice && session.isReady { await synchronizeRecognition() }
        await loadAutomaticallyIfNeeded()
    }
    @Published var showLanguageSetup = false
    var showTextAfterSetup = false
    @Published var message: String?
    @Published var finishing = false
    @Published private(set) var preparingRecording = false
    @Published private(set) var recordingReverse = false
    @Published private(set) var importingAudio = false
    private var audioFileTask: Task<CapturedAudio, Error>?
    private var audioImportID: UUID?
    @Published private(set) var changingTranslation = false
    @Published var exportURL: URL?
    private var recordingStart = RecordingStartGate()
    private var capturedLanguage: SpeechLanguage? = .russian
    private var capturedTarget: SpeechLanguage = .english
    private var capturedMode = "toggle"
    private var capturedPair: LanguagePair?
    private var capturedAutomaticSpeech = true
    private var capturedMicrophone: MicrophoneTranslation?
    #if os(macOS)
    static let desktopSegments = true
    #else
    static let desktopSegments = false
    #endif
    private var capturedPreview = false
    private var capturedVerification = true
    private var previewFallback: String?
    private static let afterStopHintKey = "recordingAfterStopHintSeen"
    @Published private(set) var previewHint: RecordingPreviewHint?
    private var recoverWithLessMemory = false

    func previewHintShown() {
        if previewHint == .afterStop { UserDefaults.standard.set(true, forKey: Self.afterStopHintKey) }
    }
    func dismissPreviewHint() {
        previewHintShown()
        previewHint = nil
    }
    private var recordingResources: Task<Void, Never>?
    private var peakRecordingFootprint: UInt64 = 0, peakRecordingResident: UInt64 = 0
    private var interactionID = 0
    private var observers: [NSObjectProtocol] = []
    #if os(iOS)
    /// Auto-lock moves the app to the background, which cancels a recording or translation in progress.
    private var keepAwake: AnyCancellable?
    private var deferredRecordingRetry: AnyCancellable?
    #endif
    init(session: ConversationPipeline? = nil, chatAccount: ChatAccount? = nil) {
        adaptiveCalibrationEnabled = session == nil && !ProcessInfo.processInfo.environment.keys.contains(where: { $0.hasPrefix("XCTest") })
        self.chatAccount = chatAccount ?? .shared
        TemporarySpeechFiles.prepareForLaunch()
        let store = TranslationHistory(root: ModelDownloader.root.appendingPathComponent("History"))
        history = HistoryModel(store: store)
        self.session = session ?? ConversationPipeline(asr: RoutedASRBackend(), translator: RoutedTranslationBackend(), speech: SherpaSpeechBackend(), player: SpeechPlayer(), archive: store)
        #if os(macOS)
        self.session.showsTranslationPartials = MacTranslationOptions.chunksEnabled()
        #else
        self.session.showsTranslationPartials = true
        #endif
        recorder.onLimit = { [weak self] in Task { await self?.finishRecording() } }
        #if os(iOS)
        keepAwake = Publishers.CombineLatest3(recorder.$isRecording, recorder.$starting, self.session.$isBusy)
            .map { $0 || $1 || $2 }.removeDuplicates()
            .sink { UIApplication.shared.isIdleTimerDisabled = $0 }
        #endif
        recorder.onBoundary = { [weak self] end, quiet in
            guard let self else { return }
            RecordingStopTrace.mark("preview.offer.end=\(end).quiet=\(quiet).thermal=\(Self.thermalState)")
            if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) { self.session.suspendRecordingPreview(reason: "thermal") }
            else { self.session.offerRecordingBoundary(end, endsInSilence: quiet) }
        }
        recorder.onInterruption = { [weak self] message in self?.cancel(); self?.message = message }
        #if os(iOS)
        // A call, Siri or lost headphones end the recording with what was captured. A call or Siri defers its
        // processing until the app is active again; a route change on screen processes it now (audit 22.10, iOS P2).
        recorder.onCaptureLost = { [weak self] interrupted in
            if interrupted { self?.recordingInterrupted = true }
            Task { await self?.finishRecording(deferProcessing: interrupted || UIApplication.shared.applicationState != .active) }
        }
        observeDeferredRecording()
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.recordingBecameActive() }
        })
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.routeChangeNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if name == AVAudioSession.interruptionNotification {
                    let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                    if type == AVAudioSession.InterruptionType.ended.rawValue {
                        Task { @MainActor in
                            self?.recordingInterrupted = false
                            if UIApplication.shared.applicationState == .active { await self?.processDeferredRecording() }
                        }
                        return
                    }
                    guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
                } else {
                    guard (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                }
                // Speech stops; a running translation does not need audio and continues.
                Task { @MainActor in self?.pauseSpeechForAudioChange() }
            })
        }
        #endif
    }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
    private var automaticPreparation = AutomaticPreparationGate()
    func prepare() async {
        guard !isShuttingDown else { return }
        #if DOWNLOAD_VALIDATION
        if ["1", "voice", "cleanup", "cleanup-voice"].contains(ProcessInfo.processInfo.environment["OT_DOWNLOAD_VALIDATION"] ?? "") {
            automaticPreparation.suppress()
            await DownloadValidationProbe.run { [weak self] in self?.message = $0 }
            return
        }
        #endif
        await history.refresh(); await packages.restore()
        guard !isShuttingDown else { return }
        #if APPLE_SPEECH_PROBE
        if ProcessInfo.processInfo.environment["OT_APPLE_ASR_PROBE"] == "1" {
            automaticPreparation.suppress()
            await AppleSpeechProbe.run(packages: packages) { [weak self] in self?.message = $0 }
            return
        }
        #endif
        #if ASR_COMPARISON_PROBE
        if ProcessInfo.processInfo.environment["OT_ASR_COMPARISON"] == "1" {
            automaticPreparation.suppress()
            do { try await ASRComparisonProbe.run(packages: packages) { [weak self] in self?.message = $0 } }
            catch {
                message = "ASR probe: " + error.localizedDescription
                let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? message?.write(to: documents.appendingPathComponent("asr-comparison-status.txt"), atomically: true, encoding: .utf8)
            }
            return
        }
        #endif
        #if os(iOS)
        if ProcessInfo.processInfo.environment["OT_RECORDING_PREVIEW_PROBE"] == "1" {
            automaticPreparation.suppress()
            do { try await RecordingPreviewProbe.run(packages: packages) { [weak self] in self?.message = $0 } }
            catch {
                message = "probe-error: " + error.localizedDescription
                let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                try? message?.write(to: documents.appendingPathComponent("recording-preview-status.txt"), atomically: true, encoding: .utf8)
            }
            return
        }
        #endif
        if UserDefaults.standard.bool(forKey: "reviewChangedLanguagePair") {
            UserDefaults.standard.removeObject(forKey: "reviewChangedLanguagePair")
            showLanguageSetup = true
        } else if !UserDefaults.standard.bool(forKey: "languageSetupCompleted") {
            if UserDefaults.standard.string(forKey: "selectedTranslationModel") != nil || packages.translationDownloaders.contains(where: { $0.installedURL != nil }) {
                UserDefaults.standard.set(true, forKey: "languageSetupCompleted")
            } else { showLanguageSetup = true }
        }
        await applyAutoTranslation()
        await loadAutomaticallyIfNeeded()
        acceptsExternalInput = true
    }
    /// New foreground, successful download or actual configuration change.
    /// No polling/retry loop on a failed or user-cancelled preparation.
    func resumeAutomaticPreparation() async {
        automaticPreparation.newOpportunity()
        await loadAutomaticallyIfNeeded()
    }
    func loadAutomaticallyIfNeeded() async {
        if inputMode == .text && chatAccount.router.enabled { return }
        #if os(macOS)
        guard !externalOperation else { return }
        #endif
        let online = inputMode == .voice && onlineVoice
        guard !isShuttingDown, inputMode != nil, !showLanguageSetup, packages.restored,
              inputMode == .voice ? canPrepareVoice : (pairTranslationReady && packages.accepts(pairTranslation)),
              AppPlatform.isActive, !usingCamera, !session.isBusy, !adaptiveCalibrationActive, !preparingRecording, !finishing,
              !changingTranslation, !importingAudio, !recorder.isRecording, !recorder.starting,
              UserDefaults.standard.boolPreference("automaticModelLoad", fallback: true),
              !UserDefaults.standard.bool(forKey: "memorySaving"),
              automaticPreparation.begin(needed: !inputPrepared) else { return }
        defer { automaticPreparation.finish(ready: inputPrepared) }
        if online || session.isReady { await load(); return }
        let defaults = UserDefaults.standard
        let key = "unfinishedAutomaticModelLoad"
        let retry = "unfinishedAutomaticModelLoadReducedMemory"
        let model = pairTranslation.rawValue
        switch AutomaticPreparationRecovery.decision(model: model, unfinished: defaults.string(forKey: key),
                                                      retriedWithLessMemory: defaults.string(forKey: retry)) {
        case .normal: defaults.removeObject(forKey: retry)
        case .reducedMemory:
            recoverWithLessMemory = true
            defaults.set(model, forKey: retry)
            message = L10n.text("Предыдущий запуск прервался. При повторной подготовке Kat снизит расход памяти.")
        case .deferUntilUserAction:
            recoverWithLessMemory = true
            message = L10n.text("Предыдущий запуск прервался. При повторной подготовке Kat снизит расход памяти.")
            return // Real Translate/Record request can still prepare with reduced memory.
        }
        defaults.set(model, forKey: key)
        await load()
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: retry)
    }
    func load(resultMode: ConversationMode? = nil, localImport: Bool = false, quickMicrophone: Bool = false,
              quickSelection: LanguageSelection? = nil, detectingTextLanguage: Bool = false) async {
        await drainAdaptiveRecognitionCalibration()
        defer {
            if resultMode != .quick {
                if inputPrepared { automaticPreparation.newOpportunity() }
            }
        }
        guard !isShuttingDown else { return }
        automaticPreparation.suppress()
        let mode = resultMode ?? inputMode ?? .text
        let selection = mode == .quick ? (quickSelection ?? languages) : languages
        let recognitionSource = mode == .quick
            ? (selection.automaticActive(in: .voice) ? nil : selection.runtimeSource) : microphoneSource
        let needsMicrophone = mode == .voice || (mode == .quick && quickMicrophone)
        let online = needsMicrophone && onlineVoice && !localImport
        if session.isReady && session.preparedForOnlineVoice == online {
            if mode != .quick { message = nil }
            await refreshVoiceFiles(quick: mode == .quick)
            await session.setRecognitionNeeded(needsMicrophone,
                source: recognitionSource)
            if mode != .quick, let error = session.recognitionPreparationError { message = error }
            return
        }
        let translator = translationModel(for: selection)
        let mt = online ? nil : initialTarget(for: selection).flatMap {
            packages.readyURL(for: translator, source: initialSource(for: selection), target: $0)
        }
        guard online || mt != nil else {
            if session.preparedForOnlineVoice { await session.unload() }
            return
        }
        let asr = packages.primaryRecognition(for: recognitionPreference)
        if mode != .quick { message = nil }
        let files = PipelineFiles(asr: asr, translation: mt, voices: packages.selectedVoiceDirectories,
            voiceModelIDs: packages.selectedVoiceModelIDs, translationModel: translator,
            omnilingual: packages.omnilingualDirectory, ultra: packages.recognition.ultra,
            recognitionPreference: recognitionPreference, compactASR: packages.recognition.compactDirectories,
            translationResolver: online ? nil : packages.translationResolver(selectingModel: mode != .quick))
        await session.prepare(files, memorySaving: recoverWithLessMemory || UserDefaults.standard.bool(forKey: "memorySaving"),
            recognitionLanguage: recognitionSource, resultMode: mode,
            deferUntilTextDetection: detectingTextLanguage && !needsMicrophone)
        if mode != .quick, !online, UserDefaults.standard.string(forKey: "unfinishedAutomaticModelLoad") == pairTranslation.rawValue {
            UserDefaults.standard.removeObject(forKey: "unfinishedAutomaticModelLoad")
            UserDefaults.standard.removeObject(forKey: "unfinishedAutomaticModelLoadReducedMemory")
        }
    }
    func selectTranslation(_ selected: TranslationModel, keepAuto: Bool = false) async {
        guard !isShuttingDown, TranslationModel.selectable.contains(selected) else { return }
        guard selected != .voxNexus || packages.availableForSetup(.voxNexus) else { return }
        guard !changingTranslation, !session.isBusy, !finishing, !importingAudio, !recorder.isRecording, !recorder.starting else { return }
        let wasAuto = packages.autoTranslation
        if !keepAuto { packages.setAutoTranslation(false) }
        guard selected != packages.selectedTranslation || (wasAuto && !keepAuto) else { return }
        changingTranslation = true
        defer { changingTranslation = false }
        await closeCamera()
        await unload()
        guard !isShuttingDown else { return }
        packages.selectTranslation(selected)
        message = nil
        automaticPreparation.newOpportunity()
    }
    /// Auto: switch to the best installed model for the current pair and this device; the
    /// preference stays Auto, only the loaded engine changes.
    func applyAutoTranslation() async {
        #if os(macOS)
        // A delayed language-change observer must not unload the pipeline
        // and cancel a pending selection or quick request. The active input
        // resolves its own model from the actual language pair.
        guard !externalOperation else { return }
        #endif
        guard packages.autoTranslation, packages.restored, !(inputMode == .voice && onlineVoice) else { return }
        let resolved = pairTranslation
        guard !usingCamera, resolved != packages.selectedTranslation else { return }
        await selectTranslation(resolved, keepAuto: true)
        automaticPreparation.newOpportunity()
        await loadAutomaticallyIfNeeded()
    }
    func selectVoice(_ item: ModelDownloader, language: SpeechLanguage) async {
        guard !isShuttingDown else { return }
        guard !session.isBusy else { return }
        voicePreview.stop(); packages.selectVoice(item, language: language)
        await refreshVoiceFiles()
    }
    func selectWayuVoice(_ voice: WayuVoice) async {
        guard !isShuttingDown else { return }
        guard !session.isBusy else { return }
        voicePreview.stop(); UserDefaults.standard.set(voice.rawValue, forKey: "wayuVoice")
        packages.objectWillChange.send()
        await refreshVoiceFiles()
    }
    private func refreshVoiceFiles(quick: Bool = false) async {
        guard !isShuttingDown else { return }
        session.updateTranslationResolver(session.preparedForOnlineVoice ? nil : packages.translationResolver(selectingModel: !quick))
        await session.updateVoices(packages.selectedVoiceDirectories, modelIDs: packages.selectedVoiceModelIDs)
        await session.updateRecognitionFiles(asr: packages.primaryRecognition(for: recognitionPreference), ultra: packages.recognition.ultra, omnilingual: packages.omnilingualDirectory, preference: recognitionPreference, compactASR: packages.recognition.compactDirectories)
    }
    private func languageIssue(for selection: LanguageSelection) -> String? {
        let model = translationModel(for: selection)
        if selection.automaticActive(in: .text), let target = selection.runtimeTarget {
            return TranslationLanguage.details(target).connected(to: model) ? nil : PipelineError.modelLanguageUnavailable.localizedDescription
        }
        if let source = initialSource(for: selection), let target = initialTarget(for: selection),
           model.supports(source: source, target: target) { return nil }
        return PipelineError.modelLanguageUnavailable.localizedDescription
    }
    var languageIssue: String? { languageIssue(for: languages) }
    private var recognitionCheckFiles: PipelineFiles {
        PipelineFiles(asr: packages.primaryRecognition(for: recognitionPreference), translation: URL(fileURLWithPath: "/unused"), voices: [:], omnilingual: packages.omnilingualDirectory, ultra: packages.recognition.ultra, recognitionPreference: recognitionPreference, compactASR: packages.recognition.compactDirectories)
    }
    var voiceLanguageIssue: String? {
        if !onlineVoice, let languageIssue { return languageIssue }
        guard let source = languages.runtimeSource,
              languages.automaticActive(in: .voice) || source.supportsRecognition ||
                (recognitionPreference == .tinyASR && TinyASRPack.pack(for: source) != nil) else { return PipelineError.recognitionUnavailable.localizedDescription }
        do { _ = try recognitionCheckFiles.recognitionURL(for: microphoneSource) }
        catch { return error.localizedDescription }
        return nil
    }
    /// The package behind `voiceLanguageIssue`, so its hint can download it or open its card.
    var voiceIssueShortcut: PackageShortcut? {
        if !onlineVoice && languageIssue != nil { return .translation }
        guard languages.runtimeSource != nil else { return nil }
        return recognitionCheckFiles.missingRecognitionPackage(for: microphoneSource).map { .recognition($0) }
    }
    private func prepareMicrophoneCapture(_ microphone: MicrophoneTranslation?, target: SpeechLanguage, speakResult: Bool) {
        guard onlineVoice == (microphone != nil) else { return }
        if let microphone {
            guard microphone.isCurrent, chatAccount.voiceApproved, chatAccount.connected else { return }
            Task { [chatAccount] in await chatAccount.prepareMicrophone(microphone) }
        }
        guard ![.serious, .critical].contains(ProcessInfo.processInfo.thermalState) else { return }
        session.prepareMicrophoneVoice(target: target, speakResult: speakResult, pair: capturedPair)
    }

    func beginRecording(reverse: Bool = false) async {
        RecordingStopTrace.mark("start.request")
        guard !isShuttingDown else { return }
        #if os(macOS)
        guard !externalOperation else { return }
        #endif
        if let voiceLanguageIssue { message = voiceLanguageIssue; return }
        let online = onlineVoice
        let account = chatAccount
        guard !online || (account.voiceApproved && account.connected) else { return }
        let microphone = online ? MicrophoneTranslation(router: account.router) : nil
        guard !online || microphone != nil else { return }
        guard languages.isAvailable, canPrepareVoice, !session.isBusy, !finishing, !importingAudio, !recorder.starting, !recorder.isRecording,
              let request = recordingStart.begin() else { return }
        recordingReverse = reverse
        preparingRecording = true
        var captureStarted = false
        defer {
            preparingRecording = false
            if !captureStarted { recordingStart.settle(request, succeeded: false) }
        }
        // Acquire the capture token BEFORE the first suspension. Releasing
        // hold while an idle calibration drains must invalidate this request
        // just as when the selected recognizer is loading.
        await drainAdaptiveRecognitionCalibration()
        guard recordingStart.isCurrent(request), !Task.isCancelled, !isShuttingDown,
              inputMode == .voice, AppPlatform.isActive else { return }
        if !isVoiceReady { await load(resultMode: .voice) }
        // A hold release, second tap, tab change or cancellation while a model
        // initializes invalidates the original capture. Never start the mic late.
        guard !isShuttingDown, inputMode == .voice, AppPlatform.isActive,
              isVoiceReady, online == onlineVoice, microphone?.isCurrent != false,
              recordingStart.isCurrent(request), !Task.isCancelled else {
            if recordingStart.isCurrent(request), !Task.isCancelled {
                message = session.recognitionPreparationError ?? session.voiceFields.error ?? L10n.text("Не удалось подготовить перевод.")
            }
            recordingStart.cancel(); return
        }
        await refreshVoiceFiles(); await history.applyRecordingSettings()
        guard !isShuttingDown, inputMode == .voice, AppPlatform.isActive,
              isVoiceReady, online == onlineVoice, microphone?.isCurrent != false,
              recordingStart.isCurrent(request), !Task.isCancelled else { recordingStart.cancel(); return }
        capturedMicrophone = microphone
        history.stopPlayback(); voicePreview.stop()
        let reversePair = reverse ? compactPair : nil
        guard !reverse || (reversePair != nil && reverseRecognitionShortcut == nil) else { return }
        session.discardDirectionRetry()
        capturedPair = voicePair
        capturedTarget = reversePair?.first ?? languages.runtimeTarget ?? .english
        capturedAutomaticSpeech = UserDefaults.standard.boolPreference("automaticSpeechVoice", fallback: true)
        capturedLanguage = reversePair?.second ?? microphoneSource; capturedMode = UserDefaults.standard.string(forKey: "recordingMode") ?? "toggle"; message = nil
        capturedPreview = (Self.desktopSegments || (capturedPair == nil && reversePair == nil)) && microphone == nil &&
            UserDefaults.standard.boolPreference("recordingPreprocessing", fallback: true)
        capturedVerification = UserDefaults.standard.boolPreference("recordingPreviewVerification", fallback: !Self.desktopSegments)
        session.experimentalUltraPreviewOverlap = UserDefaults.standard.bool(forKey: "experimentalUltraPreviewOverlap")
        previewFallback = capturedPreview ? session.recordingPreviewUnavailable(source: capturedLanguage, desktopSegments: Self.desktopSegments) : nil
        previewHint = nil
        if capturedPreview, previewFallback == nil, [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) { previewFallback = "thermal" }
        interactionID += 1; let id = interactionID
        do {
            let silenceSeconds = UserDefaults.standard.object(forKey: "recordingSilenceSeconds") == nil
                ? SilenceMonitor.defaultTimeout : UserDefaults.standard.double(forKey: "recordingSilenceSeconds")
            RecordingStopTrace.mark("start.silenceSeconds=\(silenceSeconds)")
            let limitMinutes = UserDefaults.standard.object(forKey: "recordingLimitMinutes") as? Double ?? RecordingPolicy.defaultMinutes
            guard id == interactionID, recordingStart.isCurrent(request), !Task.isCancelled else { throw CancellationError() }
            // Voice preparation already loaded ASR. The tap path only starts capture.
            try await recorder.start(silenceSeconds: silenceSeconds, limitMinutes: limitMinutes)
            if !recordingStart.settle(request, succeeded: true) || id != interactionID || Task.isCancelled { recorder.cancel(); return }
            captureStarted = true
            previewHint = RecordingPreviewHint.forCapture(fallback: previewFallback,
                seen: UserDefaults.standard.bool(forKey: Self.afterStopHintKey))
            // Capture owns the audio session now. Never hold up the microphone for a voice.
            prepareMicrophoneCapture(microphone, target: capturedTarget, speakResult: capturedAutomaticSpeech)
            #if os(iOS)
            // A fresh capture successfully reactivated AVAudioSession; an old interruption no longer applies.
            recordingInterrupted = false
            #endif
            RecordingStopTrace.mark("preview.begin.enabled=\(capturedPreview).fallback=\(previewFallback ?? "none")")
            if capturedPreview, previewFallback == nil, let snapshot = recorder.previewSnapshot {
                if !session.beginRecordingPreview(source: capturedLanguage, target: capturedTarget, speakResult: capturedAutomaticSpeech,
                        snapshot: snapshot, trace: { RecordingStopTrace.mark($0) }, desktopSegments: Self.desktopSegments,
                        pair: capturedPair) { previewFallback = "busy" }
            }
            peakRecordingFootprint = 0; peakRecordingResident = 0
            recordingResources = Task { [weak self] in
                let monitor = ResourceMonitor()
                while !Task.isCancelled {
                    guard let self else { return }
                    monitor.sample()
                    self.peakRecordingFootprint = max(self.peakRecordingFootprint, monitor.footprint ?? 0)
                    self.peakRecordingResident = max(self.peakRecordingResident, monitor.residentMemory ?? 0)
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
            }
        } catch is CancellationError { recordingStart.settle(request, succeeded: false) }
        catch { recordingStart.settle(request, succeeded: false); if id == interactionID { message = error.localizedDescription } }
    }
    /// A recording stopped by backgrounding, a call or Siri. GPU inference is unavailable in the background, so it
    /// is recognized and translated when the app is active again instead of being discarded (audit 22.10, iOS P1/P2).
    private struct DeferredRecording {
        let audio: CapturedAudio, speechEnd: Int, stoppedAt: Double, source: SpeechLanguage?, target: SpeechLanguage
        let speak: Bool, mode: String, preview: Bool, fallback: String?, verify: Bool
        let microphone: MicrophoneTranslation?
        let pair: LanguagePair?
    }
    private var deferredRecording: DeferredRecording?
    // Capture can still be draining after isRecording becomes false. Keep that phase separate
    // from translation so backgrounding cannot invalidate audio before it is retained.
    private var stoppingRecording = false
    private var deferStoppedRecording = false
    private var recordingInterrupted = false
    private func recordingBecameActive() {
        #if os(iOS)
        // iOS may omit interruption-ended while the process is suspended. A new foreground
        // activation is also a recovery boundary; an idle retry without activation is not.
        recordingInterrupted = false
        scheduleDeferredRecording()
        #endif
    }
    private func observeDeferredRecording() {
        #if os(iOS)
        deferredRecordingRetry = session.$isBusy.removeDuplicates().sink { [weak self] busy in
            if !busy { self?.scheduleDeferredRecording() }
        }
        #endif
    }
    private func scheduleDeferredRecording() {
        #if os(iOS)
        guard deferredRecording != nil else { return }
        // Published emits before the property is set. Run after the current actor turn;
        // processDeferredRecording rechecks both activity and ownership before consuming audio.
        Task { [weak self] in await self?.processDeferredRecording() }
        #endif
    }
    func processDeferredRecording() async {
        #if os(iOS)
        guard AppPlatform.isActive, !recordingInterrupted else { return }
        #endif
        guard let recording = deferredRecording, !isShuttingDown, !finishing, !recorder.isRecording, !recorder.starting,
              !session.isBusy, !importingAudio, !usingCamera else { return }
        deferredRecording = nil
        finishing = true; interactionID += 1; let id = interactionID
        defer { finishing = false }
        await refreshVoiceFiles(); await history.applyRecordingSettings()
        guard id == interactionID else { return }
        await session.runRecording(audio: recording.audio, speechEnd: recording.speechEnd, source: recording.source, target: recording.target,
            speakResult: recording.speak, inputMode: recording.mode, thermal: Self.thermalState, stoppedAt: recording.stoppedAt,
            requestedPreview: recording.preview, fallbackReason: recording.fallback ?? "background", verifyPreview: false,
            microphone: recording.microphone, pair: recording.pair)
        await history.refresh()
        if id == interactionID, inputMode == .voice { await synchronizeRecognition() }
    }
    func finishRecording(deferProcessing: Bool = false) async {
        guard !isShuttingDown else { return }
        RecordingStopTrace.mark("finish.request")
        recordingStart.cancel()
        guard !finishing else { return }
        guard recorder.isRecording else { if recorder.starting { recorder.cancel() }; return }
        finishing = true; let id = interactionID
        stoppingRecording = true
        deferStoppedRecording = deferProcessing
        #if os(iOS)
        deferStoppedRecording = deferStoppedRecording || !AppPlatform.isActive
        #endif
        defer {
            if session.isRecordingPreview { session.cancel() }
            stoppingRecording = false
            finishing = false; recordingResources?.cancel(); recordingResources = nil
            scheduleDeferredRecording()
        }
        let stoppedAt = ProcessInfo.processInfo.systemUptime
        previewHint = nil
        do {
            let audio = try await recorder.stop()
            RecordingStopTrace.mark("finish.audioReady")
            guard id == interactionID else { return }
            guard audio.durationSeconds >= 0.25 else { message = L10n.text("Запись слишком короткая. Попробуйте ещё раз."); return }
            if deferStoppedRecording {
                deferredRecording = DeferredRecording(audio: audio, speechEnd: recorder.finalSpeechEnd, stoppedAt: stoppedAt,
                    source: capturedLanguage, target: capturedTarget, speak: capturedAutomaticSpeech, mode: capturedMode,
                    preview: capturedPreview, fallback: previewFallback, verify: capturedVerification, microphone: capturedMicrophone, pair: capturedPair)
                return
            }
            stoppingRecording = false
            await refreshVoiceFiles()
            await history.applyRecordingSettings()
            guard id == interactionID, !usingCamera else { return }
            await session.runRecording(audio: audio, speechEnd: recorder.finalSpeechEnd, source: capturedLanguage, target: capturedTarget,
                speakResult: capturedAutomaticSpeech, inputMode: capturedMode, thermal: Self.thermalState, stoppedAt: stoppedAt,
                requestedPreview: capturedPreview, fallbackReason: previewFallback, verifyPreview: capturedVerification,
                microphone: capturedMicrophone, pair: capturedPair,
                adaptiveRecognition: adaptiveRecognition(for: capturedLanguage))
            if id == interactionID { session.finishRecordingTelemetry(footprint: peakRecordingFootprint, resident: peakRecordingResident, thermal: Self.thermalState) }
            await history.refresh()
            // Memory-saving recognition may have been released after ASR. Restore it
            // during preparation, before the next microphone is exposed.
            if id == interactionID, inputMode == .voice { await synchronizeRecognition() }
        } catch is CancellationError {} catch { if id == interactionID { message = error.localizedDescription } }
    }
    #if os(iOS)
    func importSharedRecording(_ recording: SharedRecording) async {
        defer { withExtendedLifetime(recording) {} }
        if let issue = languageIssue ?? voiceLanguageIssue { message = issue; return }
        guard pairTranslationReady, packages.accepts(pairTranslation) else {
            message = PlanFailure.noLocalModel.localizedDescription
            return
        }
        // Use the same explicit import path; it owns preparation and cancellation
        // from the first await even when the file arrived through an intent.
        await importAudioFile(recording.url)
    }
    #endif
    var fileDirectionRetry: AudioFileDirectionRetry? {
        guard let retry = session.voiceFields.fileDirectionRetry,
              voicePair?.other(than: retry.source) == retry.target else { return nil }
        return retry
    }
    private func invalidatePendingAudioImport() {
        guard importingAudio else { return }
        // A -> B -> A during an awaited load is still a new request. Keep the
        // old import's busy ownership until its defer drains; do not reopen it.
        interactionID += 1
        audioFileTask?.cancel()
        session.cancel()
    }
    func importAudioFile(_ url: URL, retry: AudioFileDirectionRetry? = nil) async {
        guard !isShuttingDown, inputMode == .voice, !usingCamera, !importingAudio, !preparingRecording, !finishing,
              !recorder.isRecording, !recorder.starting, !session.isBusy, !changingTranslation else { return }
        if let issue = languageIssue ?? voiceLanguageIssue { message = issue; return }
        guard languages.isAvailable, retry == nil || fileDirectionRetry == retry else { return }
        let selection = languages
        let requestedRecognition = recognitionPreference
        let requestedOnline = onlineVoice
        interactionID += 1; let id = interactionID
        let request = UUID(); audioImportID = request
        importingAudio = true; message = nil
        history.stopPlayback(); voicePreview.stop()
        defer {
            if audioImportID == request { importingAudio = false; audioFileTask = nil; audioImportID = nil }
        }
        // Reserve the selection before either of the preparation awaits. A late
        // loader result may not reopen a cancelled import or use a different pair.
        func current() -> Bool {
            id == interactionID && audioImportID == request && !isShuttingDown && !usingCamera &&
            inputMode == .voice && languages == selection && recognitionPreference == requestedRecognition &&
            onlineVoice == requestedOnline && !Task.isCancelled && (retry == nil || fileDirectionRetry == retry)
        }
        await drainAdaptiveRecognitionCalibration()
        let preparation = await AudioImportPreparation.ensureReady(isCurrent: current,
            isReady: { session.isReady && !session.preparedForOnlineVoice && !session.isBusy },
            canPrepare: { packages.restored && !showLanguageSetup && pairTranslationReady && packages.accepts(pairTranslation) },
            prepare: { await load(resultMode: .voice, localImport: true) })
        guard preparation != .cancelled else { return }
        guard preparation == .ready else {
            message = session.recognitionPreparationError ?? session.voiceFields.error ?? PlanFailure.noLocalModel.localizedDescription
            return
        }
        let source = retry?.source ?? microphoneSource
        let pair = retry == nil ? voicePair : nil
        let target = retry?.target ?? selection.runtimeTarget
        let defaults = UserDefaults.standard
        let speak = defaults.object(forKey: "automaticSpeechVoice") == nil || defaults.bool(forKey: "automaticSpeechVoice")
        do {
            // File imports are always local; AudioFileImport owns the security-scoped URL.
            let task = Task.detached(priority: .userInitiated) { try AudioFileImport.read(url) }
            audioFileTask = task
            let audio = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            guard current(), session.isReady, !session.preparedForOnlineVoice else { return }
            await refreshVoiceFiles()
            guard current(), session.isReady, !session.preparedForOnlineVoice else { return }
            await history.applyRecordingSettings()
            guard current(), session.isReady, !session.preparedForOnlineVoice, !session.isBusy else { return }
            // From here the pipeline owns busy/cancellation state, including playback.
            // Do not keep the import overlay over the completed text during speech.
            importingAudio = false; audioFileTask = nil
            session.experimentalIndex9BFileRecords = defaults.bool(forKey: "experimentalIndex9BFileRecords")
            let adaptive = retry == nil ? adaptiveRecognition(for: source) : nil
            await session.run(audio: audio, source: source, target: target, speakResult: speak,
                              inputMode: "audio-file", thermal: Self.thermalState, pair: pair, adaptiveRecognition: adaptive)
            await history.refresh()
            #if os(iOS)
            if id == interactionID, inputMode == .voice { await synchronizeRecognition() }
            #else
            if adaptive != nil, id == interactionID, inputMode == .voice { await synchronizeRecognition() }
            #endif
        } catch is CancellationError {} catch { if current() { message = error.localizedDescription } }
    }
    private func allowsConversationWork(_ mode: ConversationMode) -> Bool {
        guard usingCamera else { return true }
        #if os(macOS)
        return mode == .quick && externalOperation && !importingScreenImage &&
            camera.canYieldToQuickTranslation && !camera.translation.ready
        #else
        return false
        #endif
    }

    func translateText(_ text: String, forceSource: SpeechLanguage? = nil,
                       resultMode: ConversationMode = .text,
                       quickSelection: LanguageSelection? = nil, quickSpeak: Bool? = nil,
                       quickError: (String) -> Void = { _ in },
                       quickDirection: @escaping @MainActor () -> Void = {}) async {
        await drainAdaptiveRecognitionCalibration()
        let quick = resultMode == .quick
        let selection = quick ? (quickSelection ?? languages) : languages
        func fail(_ value: String) {
            if quick { quickError(value) } else { message = value }
        }
        func direction() {
            if quick { quickDirection() } else { textLanguageChoice = text }
        }
        guard !isShuttingDown else { return }
        guard allowsConversationWork(resultMode), selection.runtimeSource != nil, !recorder.isRecording, !recorder.starting, !finishing, !importingAudio else { return }
        guard !session.isBusy else { return }
        if !quick { textLanguageChoice = nil }
        let router = chatAccount.router
        let onlinePair = router.enabled && forceSource == nil ? selection.pair : nil
        var source: SpeechLanguage?, target: SpeechLanguage?
        if let pair = onlinePair {
            source = nil
            target = pair.second
        } else if let pair = selection.pair {
            guard let from = forceSource ?? pair.detect(text), let to = pair.other(than: from) else {
                if !quick { message = nil }
                session.clearFields(in: resultMode)
                direction()
                return
            }
            source = from
            target = to
        } else {
            source = selection.automaticActive(in: .text) ? nil : selection.runtimeSource
            target = selection.runtimeTarget
        }
        let speak = (quick ? quickSpeak : nil) ?? UserDefaults.standard.bool(forKey: "automaticSpeechText")
        interactionID += 1; let id = interactionID
        history.stopPlayback(); if !quick { message = nil }
        if router.enabled {
            guard let initial = target else { fail(PipelineError.modelLanguageUnavailable.localizedDescription); return }
            let generation = router.generation
            if speak, packages.canSpeak(initial) || onlinePair.map({ packages.canSpeak($0.first) }) == true {
                await prepareTextVoice(resultMode: resultMode)
            }
            guard id == interactionID, allowsConversationWork(resultMode), generation == router.generation, !Task.isCancelled else { return }
            await history.applyRecordingSettings()
            guard id == interactionID, allowsConversationWork(resultMode), generation == router.generation, !Task.isCancelled else { return }
            if await session.runPlanText(text, source: source, target: initial, router: router, speakResult: speak,
                                         pair: onlinePair, resultMode: resultMode, chooseDirection: { [weak self] in
                guard let self, self.interactionID == id, (quick ? selection : self.languages).pair == onlinePair else { return }
                if quick { quickDirection() } else { self.textLanguageChoice = text }
            }) {
                await history.refresh()
                return
            }
            guard id == interactionID, !isShuttingDown, allowsConversationWork(resultMode), generation == router.generation, !Task.isCancelled else { return }
            if let pair = onlinePair {
                guard let from = pair.detect(text), let to = pair.other(than: from) else {
                    direction()
                    return
                }
                source = from
                target = to
            }
            guard translationReady(for: selection) else { fail(PlanFailure.noLocalModel.localizedDescription); return }
        }
        if let issue = languageIssue(for: selection) { fail(issue); return }
        // A real Translate action prepares the installed local model exactly
        // as on iOS, including after an intentional unload or memory warning.
        if !session.isReady || session.preparedForOnlineVoice {
            #if os(macOS)
            // Only a submitted text needs this. An idle warm-up should still
            // prepare the default model while the user is typing.
            await load(resultMode: resultMode, quickSelection: quickSelection, detectingTextLanguage: source == nil)
            #else
            await load(resultMode: resultMode, quickSelection: quickSelection)
            #endif
        }
        guard id == interactionID, !isShuttingDown, allowsConversationWork(resultMode),
              session.isReady, !session.preparedForOnlineVoice, !Task.isCancelled else {
            if id == interactionID, !Task.isCancelled {
                fail(session.fields(for: resultMode).error ?? L10n.text("Не удалось подготовить перевод."))
            }
            return
        }
        await refreshVoiceFiles(quick: quick)
        await history.applyRecordingSettings()
        guard id == interactionID, allowsConversationWork(resultMode) else { return }
        await session.run(audio: nil, text: text, source: source, target: target, speakResult: speak, inputMode: quick ? "selection" : "text", thermal: Self.thermalState, resultMode: resultMode)
        await history.refresh()
    }
    #if os(macOS)
    /// The recorder is already running. Loading must not block Stop, and a
    /// cancelled opener must never claim a replacement window's session.
    func beginQuickRecordingPreview(source: SpeechLanguage?, target: SpeechLanguage, selection: LanguageSelection?,
                                    snapshot: @escaping RecordingPreviewCoordinator.Snapshot) async -> Bool {
        func allowed() -> Bool {
            !Task.isCancelled && !isShuttingDown && externalOperation && allowsConversationWork(.quick) &&
                !onlineVoice && !recorder.isRecording && !recorder.starting && !finishing && !importingAudio &&
                ![.serious, .critical].contains(ProcessInfo.processInfo.thermalState) &&
                UserDefaults.standard.boolPreference("recordingPreprocessing", fallback: true)
        }
        guard allowed(), !recoverWithLessMemory, !UserDefaults.standard.bool(forKey: "memorySaving") else { return false }
        if session.isPreparingRecognition { await session.setRecognitionNeeded(true, source: source) }
        guard allowed(), !session.isBusy else { return false }
        await load(resultMode: .quick, quickMicrophone: true, quickSelection: selection)
        guard allowed(), session.isReady, !session.preparedForOnlineVoice, !session.isBusy else { return false }
        await session.setRecognitionNeeded(true, source: source)
        guard allowed(), session.recognitionIsReady(for: source, preference: recognitionPreference) else { return false }
        return session.beginRecordingPreview(source: source, target: target, speakResult: false, snapshot: snapshot,
            trace: { RecordingStopTrace.mark($0) }, resultMode: .quick, desktopSegments: true)
    }

    /// Explicit compact-window audio capture. Reuse the selected recognizer,
    /// language direction, model route and approved online transcript path,
    /// but leave the main Voice/Text result and original recording untouched.
    func translateQuickSpeech(_ audio: CapturedAudio, source: SpeechLanguage?, target: SpeechLanguage,
                              pair: LanguagePair?, microphone: MicrophoneTranslation?,
                              selection: LanguageSelection? = nil, speakResult: Bool, speechEnd: Int? = nil,
                              failure: (String) -> Void) async {
        guard !isShuttingDown, allowsConversationWork(.quick), !recorder.isRecording, !recorder.starting, !finishing, !importingAudio,
              onlineVoice == (microphone != nil), microphone?.isCurrent != false else { return }
        if session.isRecordingPreview {
            guard session.activeMode == .quick, microphone == nil, !Task.isCancelled else { return }
            let stoppedAt = ProcessInfo.processInfo.systemUptime
            await history.applyRecordingSettings()
            guard !Task.isCancelled, !isShuttingDown, allowsConversationWork(.quick), session.isRecordingPreview,
                  session.activeMode == .quick else { return }
            await session.runRecording(audio: audio, speechEnd: speechEnd ?? audio.samples.count,
                source: source, target: target, speakResult: speakResult, inputMode: "quick-dictation",
                thermal: Self.thermalState, stoppedAt: stoppedAt, requestedPreview: true, fallbackReason: nil,
                verifyPreview: UserDefaults.standard.boolPreference("recordingPreviewVerification", fallback: false),
                pair: pair, resultMode: .quick)
            await history.refresh()
            return
        }
        if let microphone {
            guard chatAccount.voiceApproved, chatAccount.connected, microphone.isCurrent else { return }
        }
        if session.isPreparingRecognition { await session.setRecognitionNeeded(true, source: source) }
        guard !Task.isCancelled, !session.isBusy, !isShuttingDown, allowsConversationWork(.quick) else { return }
        if !session.isReady || session.preparedForOnlineVoice != (microphone != nil) {
            await load(resultMode: .quick, quickMicrophone: true, quickSelection: selection)
        }
        guard !Task.isCancelled, !isShuttingDown, allowsConversationWork(.quick), session.isReady,
              session.preparedForOnlineVoice == (microphone != nil), microphone?.isCurrent != false else {
            if !Task.isCancelled { failure(session.quickFields.error ?? L10n.text("Не удалось подготовить перевод.")) }
            return
        }
        await refreshVoiceFiles(quick: true)
        await session.setRecognitionNeeded(true, source: source)
        guard !Task.isCancelled, !isShuttingDown, allowsConversationWork(.quick),
              session.recognitionIsReady(for: source, preference: recognitionPreference), microphone?.isCurrent != false else {
            if !Task.isCancelled { failure(session.recognitionPreparationError ?? PipelineError.recognitionUnavailable.localizedDescription) }
            return
        }
        await history.applyRecordingSettings()
        guard !Task.isCancelled, !isShuttingDown, allowsConversationWork(.quick), microphone?.isCurrent != false else { return }
        await session.run(audio: audio, source: source, target: target, speakResult: speakResult,
                          inputMode: "quick-dictation", thermal: Self.thermalState,
                          resultMode: .quick, originalRecording: audio, microphone: microphone, pair: pair)
        await history.refresh()
    }
    #endif

    /// Reading the original or speaking an online result needs only a voice.
    private func prepareTextVoice(resultMode: ConversationMode = .text) async {
        if !session.isReady {
            let files = PipelineFiles(asr: nil, translation: nil, voices: packages.selectedVoiceDirectories,
                                      voiceModelIDs: packages.selectedVoiceModelIDs)
            await session.prepare(files, memorySaving: recoverWithLessMemory || UserDefaults.standard.bool(forKey: "memorySaving"), resultMode: resultMode)
        } else {
            await session.updateVoices(packages.selectedVoiceDirectories, modelIDs: packages.selectedVoiceModelIDs)
        }
    }

    func readText(_ text: String, language: SpeechLanguage, isTranslation: Bool, mode: ConversationMode = .text) async {
        guard !isShuttingDown else { return }
        guard !usingCamera, !session.isBusy, !recorder.isRecording, !recorder.starting, !finishing, !importingAudio else { return }
        interactionID += 1; let id = interactionID
        history.stopPlayback(); voicePreview.stop(); message = nil
        #if os(iOS)
        // A cold replay needs neither a translator nor a microphone.
        // readAloud picks the actual tab after voice-only preparation.
        // Translate upgrades the session if a local model is needed.
        await prepareTextVoice()
        #else
        if chatAccount.router.enabled {
            await prepareTextVoice()
        } else {
            if !session.isReady { await load(resultMode: .text) }
            await refreshVoiceFiles()
        }
        #endif
        guard id == interactionID, !usingCamera, session.isReady, !Task.isCancelled else { return }
        await history.applyRecordingSettings()
        guard id == interactionID, !usingCamera, !Task.isCancelled else { return }
        await session.readAloud(text, language: language, mode: mode, archiveOriginal: !isTranslation)
        await history.refresh()
    }
    func openCamera() async {
        await drainAdaptiveRecognitionCalibration()
        guard !isShuttingDown else { return }
        inputMode = nil
        #if os(iOS)
        if !usingCamera { restoreConversationAfterCamera = restoreConversationAfterCamera || session.isReady }
        #endif
        cameraSwitch += 1; let id = cameraSwitch; usingCamera = true
        await session.setRecognitionNeeded(false)
        guard id == cameraSwitch, !isShuttingDown, !Task.isCancelled else { return }
        #if os(iOS)
        // Camera has its own translator. Drain Voice before allocating it, but
        // remember readiness so returning to Voice/Text needs no preparation tap.
        automaticPreparation.suppress()
        cancel()
        let unloading = Task { await session.unload() }
        cameraConversationUnload = unloading
        await unloading.value
        #endif
        await packages.restore()
        guard !isShuttingDown, id == cameraSwitch, !Task.isCancelled else { return }
        #if os(macOS)
        guard languages.runtimeSource != nil else { return }
        let changed = camera.configure(languages)
        #else
        guard let source = languages.runtimeSource else { return }
        let automatic = languages.automaticActive(in: .camera), target = languages.runtimeTarget ?? .russian
        let pair = languages.pair
        let changed = camera.pair != pair || camera.automaticSource != automatic ||
            (pair == nil && (camera.target != target || (!automatic && camera.source != source)))
        camera.pair = pair
        camera.automaticSource = automatic
        if changed || !camera.hasResult {
            if !automatic { camera.source = source }
            camera.target = target
        }
        #endif
        await camera.open(modelURL: packages.translationURL(for: pairTranslation))
        #if os(iOS)
        if camera.isSharedScreen {
            if id == cameraSwitch, !Task.isCancelled { await camera.translatePendingScreen() }
            return
        }
        #endif
        if changed && camera.hasResult && !chatAccount.router.enabled {
            #if os(macOS)
            if !importingScreenImage { camera.recognize() }
            #else
            await camera.changedOptions()
            #endif
        }
    }
    func closeCamera(resumingConversation: Bool = false) async {
        #if os(iOS)
        // Backgrounding, changing/removing a model and memory warnings close
        // without resuming. Explicit unload must keep its usual meaning too.
        if !resumingConversation { restoreConversationAfterCamera = false }
        #endif
        if usingCamera {
            cameraSwitch += 1; let id = cameraSwitch
            await camera.close()
            #if os(iOS)
            // The user can leave before openCamera finishes draining Voice.
            await cameraConversationUnload?.value
            #endif
            guard id == cameraSwitch else { return }
            usingCamera = false
            #if os(iOS)
            cameraConversationUnload = nil
            #endif
        }
        #if os(iOS)
        if resumingConversation, !usingCamera { camera.discardScreen() }
        guard resumingConversation, restoreConversationAfterCamera, !usingCamera,
              !isShuttingDown, !Task.isCancelled, AppPlatform.isActive,
              !changingTranslation, !session.isBusy else { return }
        let id = cameraSwitch
        await load()
        if id == cameraSwitch { restoreConversationAfterCamera = false }
        #endif
    }
    func cancel() {
        cancelAdaptiveRecognitionCalibration()
        previewHint = nil
        #if os(macOS)
        integration.cancel()
        #endif
        audioFileTask?.cancel(); recordingResources?.cancel(); recordingResources = nil; voicePreview.stop(); history.stopPlayback(); interactionID += 1; recordingStart.cancel(); recorder.cancel(); session.cancel() }
    #if os(macOS)
    /// AppKit defers process exit until every native inference queue is drained.
    /// A terminal state: pending UI/startup tasks must never start another load.
    func shutdown() async {
        if let shutdownTask { await shutdownTask.value; return }
        isShuttingDown = true
        integration.stop(); screenImageTask?.cancel()
        automaticPreparation.suppress()
        cameraSwitch += 1
        cancel()
        let task = Task {
            await camera.close()
            usingCamera = false
            await drainAdaptiveRecognitionCalibration()
            await session.unload()
            // The download queue may be awaiting package installation (hashing gigabytes).
            await packages.indexMLX.cancelAssembly()
            await packages.pauseAll()
            clearTemporaryAudio()
        }
        shutdownTask = task
        await task.value
    }
    #endif
    func clearTemporaryAudio() {
        session.clearTemporarySpeech()
        TemporarySpeechFiles.removeExports()
    }
    func background() {
        #if os(iOS)
        if stoppingRecording {
            deferStoppedRecording = true
            session.cancel()
            return
        }
        // Keep an ongoing recording: stop capture with background time and process it on return.
        if recorder.isRecording, !finishing {
            session.cancel() // recording preview inference must not run on the GPU in the background
            let work = DownloadBackgroundWork()
            Task { await finishRecording(deferProcessing: true); work.end() }
            return
        }
        #endif
        cancel()
    }
    #if os(iOS)
    private func pauseSpeechForAudioChange() {
        voicePreview.stop(); history.stopPlayback()
        if session.isSpeaking && !session.isSpeechPaused { session.toggleSpeechPause() }
    }
    #endif
    func unload() async {
        await drainAdaptiveRecognitionCalibration()
        #if os(iOS)
        restoreConversationAfterCamera = false
        #endif
        automaticPreparation.suppress(); cancel(); await session.unload()
    }
    func removeModel(_ item: ModelDownloader) async {
        #if os(macOS)
        await closeCamera()
        #endif
        await unload(); await packages.remove(item)
    }
    func memoryWarning() async {
        await drainAdaptiveRecognitionCalibration()
        if !session.isBusy { session.discardDirectionRetry() }
        // Never discard a recording in progress: release what the pipeline can and keep capturing.
        if recorder.isRecording || recorder.starting {
            if session.isRecordingPreview {
                session.suspendRecordingPreview(reason: "memory-warning")
                message = L10n.text("Предварительная обработка приостановлена. Запись продолжается.")
            }
            _ = await session.relieveMemoryPressure()
            return
        }
        if !usingCamera, await session.relieveMemoryPressure() { return }
        // Nothing loaded (for example during a download): there is nothing to unload or report.
        guard session.isReady || usingCamera else { return }
        recoverWithLessMemory = true
        message = L10n.text("Модели выгружены из памяти. При повторной подготовке Kat снизит расход памяти.")
        await closeCamera(); await unload()
    }
    func export() {
        do {
            var system = utsname(); uname(&system)
            let capacity = MemoryLayout.size(ofValue: system.machine)
            let machine = withUnsafePointer(to: &system.machine) { $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(cString: $0) } }
            let data = try PipelineBenchmark.export(session.samples, device: machine, osVersion: ProcessInfo.processInfo.operatingSystemVersionString)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("translation-benchmarks.json")
            try data.write(to: url, options: [.atomic, .completeFileProtection]); exportURL = url
        } catch { message = error.localizedDescription }
    }
    static var thermalState: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}
