import Foundation
import Combine
@MainActor public protocol SpeechPlayback: AnyObject {
    func play(_ pcm: SpeechPCM) async throws
    func play(file: URL) async throws
    func stop()
    func pause()
    func resume()
    func setRate(_ rate: Float)
}
public struct TranslationInstallation: Sendable {
    public let model: TranslationModel
    public let url: URL
    public init(model: TranslationModel, url: URL) { self.model = model; self.url = url }
}
public typealias TranslationResolver = @MainActor @Sendable (SpeechLanguage, SpeechLanguage) throws -> TranslationInstallation
public struct PipelineFiles: Sendable {
    public let translationResolver: TranslationResolver?
    public func replacingTranslation(_ value: TranslationInstallation) -> PipelineFiles {
        PipelineFiles(asr: asr, translation: value.url, voices: voices, voiceModelIDs: voiceModelIDs,
            translationModel: value.model, omnilingual: omnilingual, ultra: ultra,
            recognitionPreference: recognitionPreference, compactASR: compactASR, translationResolver: translationResolver)
    }
    public let asr: URL?
    /// nil prepares only local ASR and speech synthesis for an online microphone.
    public let translation: URL?
    fileprivate func localTranslation() throws -> URL {
        guard let translation else { throw PlanFailure.noLocalModel }
        return translation
    }
    public let omnilingual: URL?
    public let ultra: URL?
    public let compactASR: [String: URL]
    public let recognitionPreference: RecognitionPreference
    public func recognitionURL(for language: SpeechLanguage?) throws -> URL {
        switch recognitionPreference {
        case .tinyASR:
            if let language, TinyASRPack.pack(for: language) != nil {
                if let url = TinyASRPack.installedURL(for: language, in: compactASR) { return url }
                throw RecognitionError.downloadRequired
            }
            // Unsupported languages and automatic detection follow the classic route.
        case .automatic: break
        case .whisper:
            guard language == nil || language?.whisperCode != nil else { throw PipelineError.recognitionUnavailable }
            guard let asr, asr.lastPathComponent == ModelDescriptor.turbo.id + ".bin" else { throw RecognitionError.downloadRequired }
            return asr
        case .ultra:
            guard RecognitionCatalog.prefersUltra(language) else { throw PipelineError.recognitionUnavailable }
            guard let ultra else { throw RecognitionError.downloadRequired }
            return ultra
        case .psy2Metal, .psy2Split:
            guard RecognitionCatalog.supportsPsy2(language) else { throw PipelineError.recognitionUnavailable }
            guard let asr, asr.lastPathComponent == recognitionPreference.psy2PackageID else { throw RecognitionError.localPackageRequired }
            return asr
        }
        guard let language, language.whisperCode == nil else {
            guard let asr else { throw RecognitionError.downloadRequired }
            return asr
        }
        guard RecognitionCatalog.omnilingualCodes[language.rawValue] != nil else { throw PipelineError.recognitionUnavailable }
        guard let omnilingual else { throw RecognitionError.downloadRequired }
        return omnilingual
    }
    /// The package to download when recognition of `language` needs one; nil when ready or unsupported.
    public func missingRecognitionPackage(for language: SpeechLanguage?) -> RecognitionPackageKind? {
        do { _ = try recognitionURL(for: language); return nil }
        catch RecognitionError.downloadRequired { return RecognitionCatalog.package(for: language, preference: recognitionPreference) }
        catch RecognitionError.localPackageRequired { return RecognitionCatalog.package(for: language, preference: recognitionPreference) }
        catch { return nil }
    }
    public let translationModel: TranslationModel
    public let voices: [SpeechLanguage: URL]
    public let voiceModelIDs: [SpeechLanguage: String]
    public var russianVoice: URL? { voices[.russian] }
    public var englishVoice: URL? { voices[.english] }
    public func voice(_ language: SpeechLanguage) -> URL? { voices[language] }
    public init(asr: URL?, translation: URL?, voices: [SpeechLanguage: URL], voiceModelIDs: [SpeechLanguage: String] = [:], translationModel: TranslationModel = .index9B, omnilingual: URL? = nil, ultra: URL? = nil, recognitionPreference: RecognitionPreference = .automatic, compactASR: [String: URL] = [:], translationResolver: TranslationResolver? = nil) {
        self.compactASR = compactASR
        self.translationResolver = translationResolver
        self.recognitionPreference = recognitionPreference
        self.ultra = ultra; self.omnilingual = omnilingual; self.translationModel = translationModel; self.asr = asr; self.translation = translation; self.voices = voices; self.voiceModelIDs = voiceModelIDs
    }
    public init(asr: URL?, translation: URL?, russianVoice: URL?, englishVoice: URL?) {
        self.init(asr: asr, translation: translation, voices: [.russian: russianVoice, .english: englishVoice].compactMapValues { $0 })
    }
}
public enum ConversationMode: Sendable, Hashable { case voice, text, quick }
/// Completed engine work for this result, excluding model loading, recording and speech playback.
public struct TranslationTiming: Sendable, Equatable {
    public let recognitionSeconds: Double?
    public let translationSeconds: Double
    public let recognitionEngineID: String?
    public let networkTiming: PlanNetworkTiming?
    init(recognitionSeconds: Double?, translationSeconds: Double, recognitionEngineID: String? = nil,
         networkTiming: PlanNetworkTiming? = nil) {
        self.recognitionSeconds = recognitionSeconds
        self.translationSeconds = translationSeconds
        self.recognitionEngineID = recognitionEngineID
        self.networkTiming = networkTiming
    }
    public var recognitionName: String? {
        guard let id = recognitionEngineID else { return nil }
        if TinyASRPack.allCases.contains(where: { $0.id == id }) { return "TinyASR" }
        if id == ModelDescriptor.turbo.id { return "Whisper" }
        if id == RecognitionCatalog.ultraID { return "Parakeet Ultra" }
        return nil
    }
    public var totalSeconds: Double { (recognitionSeconds ?? 0) + translationSeconds }
}
/// One-shot language choice for explicitly reopening an imported file.
/// No file URL, recording or translation is retained by this request.
public struct AudioFileDirectionRetry: Equatable, Sendable {
    public let id: UUID
    public let source: SpeechLanguage
    public let target: SpeechLanguage
}

/// Approximate input work size, not the user-facing grapheme count. Match the
/// Android code-point gate, including supplementary and combining characters.
public enum LocalTextPreviewPolicy {
    public static let minimumScalars = 250
    public static func accepts(_ text: String) -> Bool {
        text.unicodeScalars.prefix(minimumScalars).count == minimumScalars
    }
}

public struct ConversationFields: Sendable {
    public var sourceText = ""
    public var translatedText = ""
    public var partialTranslation: String?
    public var isOnlinePreview = false
    public var isLocalTextPreview = false
    public var isProvisionalText: Bool { isOnlinePreview || isLocalTextPreview }
    public var displayedTranslation: String { partialTranslation ?? translatedText }
    public var resolvedSource: SpeechLanguage?
    public var resolvedTarget: SpeechLanguage?
    public var lastHistoryID: UUID?
    public var speechNotice: String?
    public var review: [VoxReview] = []
    public var fileDirectionRetry: AudioFileDirectionRetry?
    public var archiveWarning: String?
    public var error: String?
    public var timing: TranslationTiming?
    // Monotonic request order, not an additional retained copy of the translated text.
    fileprivate var completionOrder: Int?
    /// A final result, not a streaming prefix or an unresolved language.
    public var isCompletedTranslation: Bool {
        completionOrder != nil && resolvedTarget != nil &&
            !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    public init() {}
}
@MainActor public final class ConversationPipeline: ObservableObject {
    @Published public private(set) var voiceFields = ConversationFields()
    @Published public private(set) var textFields = ConversationFields()
    @Published public private(set) var quickFields = ConversationFields()
    @Published public private(set) var activeMode: ConversationMode = .voice
    public func fields(for mode: ConversationMode) -> ConversationFields {
        switch mode { case .voice: voiceFields; case .text: textFields; case .quick: quickFields }
    }
    /// Latest still-present completed text/voice result. Never select preview,
    /// partial, cancelled or cleared fields; do not read persisted history.
    public var latestCompletedTranslationMode: ConversationMode? {
        [ConversationMode.voice, .text].compactMap { mode -> (ConversationMode, Int)? in
            let result = fields(for: mode)
            guard let order = result.completionOrder, result.resolvedTarget != nil,
                  !result.translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (mode, order)
        }.max { $0.1 < $1.1 }?.0
    }

    private var currentFields: ConversationFields {
        get { fields(for: activeMode) }
        set {
            switch activeMode { case .voice: voiceFields = newValue; case .text: textFields = newValue; case .quick: quickFields = newValue }
        }
    }
    public private(set) var sourceText: String { get { currentFields.sourceText } set { currentFields.sourceText = newValue } }
    public private(set) var translatedText: String { get { currentFields.translatedText } set { currentFields.translatedText = newValue } }
    public private(set) var resolvedSource: SpeechLanguage? { get { currentFields.resolvedSource } set { currentFields.resolvedSource = newValue } }
    public private(set) var resolvedTarget: SpeechLanguage? { get { currentFields.resolvedTarget } set { currentFields.resolvedTarget = newValue } }
    public private(set) var speechNotice: String? { get { currentFields.speechNotice } set { currentFields.speechNotice = newValue } }
    public private(set) var archiveWarning: String? { get { currentFields.archiveWarning } set { currentFields.archiveWarning = newValue } }
    public private(set) var lastHistoryID: UUID? { get { currentFields.lastHistoryID } set { currentFields.lastHistoryID = newValue } }
    public private(set) var error: String? { get { currentFields.error } set { currentFields.error = newValue } }
    @Published public private(set) var stage = ""
    @Published public private(set) var translationProgress: TranslationProgress?
    /// Partial-display request from translation load through completion; excludes initial ASR.
    @Published public private(set) var usesPartialTranslationPresentation = false
    @Published public private(set) var isBusy = false
    @Published public private(set) var isSpeaking = false
    @Published public private(set) var isWaitingForSpeech = false
    @Published public private(set) var isSpeechPaused = false
    @Published public private(set) var hasOriginalRecording = false
    @Published public private(set) var isPlayingOriginalRecording = false
    @Published public private(set) var playbackSpeed = PlaybackSpeed.normal
    public func toggleSpeechPause() {
        guard isSpeaking else { return }
        isSpeechPaused.toggle()
        if isSpeechPaused { player.pause() } else { player.resume() }
    }
    public func setPlaybackSpeed(_ speed: PlaybackSpeed) {
        playbackSpeed = speed
        player.setRate(Float(speed.rawValue))
    }
    @Published public private(set) var isReady = false
    @Published public private(set) var directionRetry: LanguagePair?
    @Published public private(set) var alternateVoiceSource: SpeechLanguage?
    /// The clip is held only for the current two-way turn and never persisted here.
    private var correctRecording: (@MainActor (Bool?) async -> Void)?
    private var retryRecording: (@MainActor (SpeechLanguage, SpeechLanguage) async -> Void)?

    public func discardDirectionRetry() {
        directionRetry = nil
        alternateVoiceSource = nil
        retryRecording = nil
        correctRecording = nil
    }
    public func correctDirection(speak: Bool? = nil) async {
        guard isReady, !isBusy, unloading == nil, let correctRecording else { return }
        await correctRecording(speak)
    }

    public struct Correction: Sendable {
        let recording: UUID?
        let translation: UUID?
    }

    public func retryDirection(_ source: SpeechLanguage) async {
        guard !isBusy, let target = directionRetry?.other(than: source), let retryRecording else { return }
        discardDirectionRetry()
        await retryRecording(source, target)
    }
    @Published public private(set) var isRecognitionReady = false
    @Published public private(set) var isPreparingRecognition = false
    @Published public private(set) var recognitionPreparationError: String?
    @Published public private(set) var samples: [PipelineBenchmark] = []
    @Published public private(set) var preparationSeconds: Double?
    private let asr: any ASRBackend
    private let translator: any TranslationBackend
    private let speech: any SpeechSynthesisBackend
    private let player: any SpeechPlayback
    private let archive: (any TranslationArchive)?
    private struct ArchivedSpeech: Equatable {
        let historyID: UUID
        let text: String
        let language: SpeechLanguage
        let voice: URL?
        let voiceModelID: String?
    }
    private let textSpeechShareCache = TextSpeechShareCache()
    private let voiceSpeechShareCache = TextSpeechShareCache()
    private var activeSpeechCache: TextSpeechShareCache? {
        switch activeMode {
        case .voice: voiceSpeechShareCache
        case .text: textSpeechShareCache
        case .quick: nil
        }
    }
    private var recordsSpeech: Bool {
        get async {
            if let history = archive as? TranslationHistory { return await history.recordsAudio }
            return archive != nil
        }
    }
    private let voiceRecording = VoiceRecordingCache()
    private var archivedSpeech: [ConversationMode: ArchivedSpeech] = [:]
    private var archivedOriginalSpeech: [ConversationMode: ArchivedSpeech] = [:]
    private func speechIdentity(text: String, language: SpeechLanguage, files: PipelineFiles) -> ArchivedSpeech? {
        guard let historyID = lastHistoryID, resolvedTarget == language,
              translatedText.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return nil }
        return ArchivedSpeech(historyID: historyID, text: text, language: language,
                              voice: files.voice(language), voiceModelID: files.voiceModelIDs[language])
    }
    private var recordingPreview: RecordingPreviewCoordinator?
    private var voiceBeforePreview: ConversationFields?
    @Published public private(set) var isRecordingPreview = false
    private var nextSpeech: Task<PreparedSpeech?, Error>?
    private var files: PipelineFiles? { didSet { refreshRecognitionReadiness() } }
    public var showsTranslationPartials = false
    /// Internal opt-in until live microphone and lower-memory device acceptance.
    public var experimentalUltraPreviewOverlap = false
    /// Research only. No effect on live speech, typed text or automatic playback.
    public var experimentalIndex9BFileRecords = false
    private var partialRequest: UUID?
    private var memorySaving = false
    private var recognitionReleasePending = false
    private var recognitionNeeded = true
    private var recognitionSource: SpeechLanguage?
    private var recognitionSelection = 0
    private var asrLoaded = false { didSet { refreshRecognitionReadiness() } }
    private var mtLoaded = false
    // Keep an identity only for the two recognizers backed by a single file.
    // Package refreshes can replace a file without changing its URL.
    private var loadedASRStamp: VerifiedFileStamp?
    private var loadedASRFile: URL? {
        guard let url = loadedASRURL else { return nil }
        if url.lastPathComponent == ModelDescriptor.turbo.id + ".bin" { return url }
        guard files?.compactASR[url.lastPathComponent] == url else { return nil }
        return url.appendingPathComponent("model.tzf.gz", isDirectory: false)
    }
    private var loadedASRURL: URL? {
        didSet {
            loadedASRStamp = loadedASRFile.flatMap { try? VerifiedFileStamp($0) }
            refreshRecognitionReadiness()
        }
    }
    private var voiceLoaded: SpeechLanguage?
    private var voicePreparation: Task<Void, Never>?

    /// Load only the selected local voice. No synthesizer or player runs until
    /// translation has finished. The backend has one context shared by all modes.
    public func prepareMicrophoneVoice(target: SpeechLanguage, speakResult: Bool, pair: LanguagePair? = nil) {
        guard isReady, isRecognitionReady, speakResult, !memorySaving, !isBusy, unloading == nil else { return }
        if let pair {
            // In a conversation speakers often alternate. Warm just one lightweight
            // voice. Only recognition chooses the actual direction and ensureVoice
            // checks it again before any playback, including consecutive same-language turns.
            let previous = voiceFields.resolvedSource
            let likely = previous.flatMap { pair.other(than: $0) == voiceFields.resolvedTarget ? $0 : nil } ?? target
            guard let url = files?.voice(likely),
                  (files?.voiceModelIDs[likely] ?? url.lastPathComponent).hasPrefix("vits-piper-") else { return }
            startVoicePreparation(likely)
        } else { startVoicePreparation(target) }
    }

    private func startVoicePreparation(_ target: SpeechLanguage) {
        guard !Task.isCancelled, voicePreparation == nil, voiceLoaded != target,
              let voice = files?.voice(target) else { return }
        let modelID = files?.voiceModelIDs[target]
        voiceLoaded = nil
        voicePreparation = Task { [weak self, speech] in
            defer { self?.voicePreparation = nil }
            do {
                try Task.checkCancellation()
                try await speech.load(directory: voice, language: target)
                try Task.checkCancellation()
                guard self?.files?.voice(target) == voice, self?.files?.voiceModelIDs[target] == modelID else {
                    await speech.unload()
                    return
                }
                self?.voiceLoaded = target
            } catch {
                // Optional warmup must not prevent translation. Playback can load on demand.
                await speech.unload()
            }
        }
    }

    // A short recording can end before the single speech context has finished loading.
    // Preview and streamed sentences use the same in-flight load as regular playback.
    private func ensureVoice(_ target: SpeechLanguage, directory: URL, id: Int) async throws {
        try check(id)
        if let job = voicePreparation {
            await job.value
            try check(id)
        }
        guard voiceLoaded != target else { return }
        voiceLoaded = nil
        try await speech.load(directory: directory, language: target)
        try check(id)
        voiceLoaded = target
    }

    private func drainVoicePreparation() async {
        guard let job = voicePreparation else { return }
        job.cancel()
        await job.value
    }
    private var generation = 0
    private var active: Task<Void, Never>?
    private var unloading: Task<Void, Never>?
    public init(asr: any ASRBackend, translator: any TranslationBackend, speech: any SpeechSynthesisBackend, player: any SpeechPlayback, archive: (any TranslationArchive)? = nil) {
        self.asr = asr; self.translator = translator; self.speech = speech; self.player = player; self.archive = archive
    }
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private func check(_ id: Int) throws { try Task.checkCancellation(); if id != generation { throw CancellationError() } }
    public var preparedForOnlineVoice: Bool { isReady && files?.translation == nil }
    public func recognitionIsReady(for source: SpeechLanguage?, preference: RecognitionPreference? = nil) -> Bool {
        guard recognitionNeeded, asrLoaded, let files,
              preference == nil || preference == files.recognitionPreference,
              let url = try? files.recognitionURL(for: source) else { return false }
        return loadedASRURL == url
    }
    private func refreshRecognitionReadiness() {
        isRecognitionReady = recognitionIsReady(for: recognitionSource)
    }
    /// The input tab owns recognition residency independently of the last result's mode.
    /// Wait for native work before switching; only the latest tab request may proceed.
    public func setRecognitionNeeded(_ needed: Bool, source: SpeechLanguage? = nil) async {
        recognitionSelection += 1; let selection = recognitionSelection
        defer { if selection == recognitionSelection { isPreparingRecognition = false } }
        recognitionNeeded = needed; recognitionSource = source
        recognitionPreparationError = nil; refreshRecognitionReadiness()
        let work = active, preview = recordingPreview, teardown = unloading
        await work?.value; await preview?.waitForIdle(); await teardown?.value
        guard selection == recognitionSelection, !Task.isCancelled, unloading == nil else { return }
        guard !isBusy else { return }
        if needed {
            guard isReady else { return }
            isPreparingRecognition = true
            await preloadRecognition(source: source)
        } else if asrLoaded {
            isBusy = true
            let job = Task {
                defer { isBusy = false; active = nil }
                await asr.unload(); asrLoaded = false; loadedASRURL = nil
            }
            active = job; await job.value
        }
    }
    // Only the two compact backends may overlap. On failure neither half can be reused.
    private func loadVoxAndTinyASR(translation: URL, recognition: URL, id: Int) async throws {
        do {
            async let mt: Void = translator.load(modelURL: translation, model: .voxNexus)
            async let input: Void = asr.load(modelURL: recognition)
            _ = try await (mt, input)
            try check(id)
        } catch {
            await asr.unload()
            await translator.unload()
            throw error
        }
        mtLoaded = true
        asrLoaded = true
        loadedASRURL = recognition
    }

    public func prepare(_ files: PipelineFiles, memorySaving: Bool, recognitionLanguage: SpeechLanguage? = nil,
                        resultMode: ConversationMode? = nil, deferUntilTextDetection: Bool = false) async {
        guard !isBusy, unloading == nil else { return }
        if let resultMode { activeMode = resultMode }
        recognitionNeeded = resultMode == nil || resultMode == .voice
        recognitionSource = recognitionLanguage; recognitionPreparationError = nil
        generation += 1; let id = generation; isBusy = true; isReady = false; error = nil
        let previousFiles = self.files
        self.files = files; self.memorySaving = memorySaving
        let job = Task {
            let start = now
            defer { isBusy = false; stage = ""; active = nil }
            do {
                await drainVoicePreparation()
                try check(id)
                if let language = voiceLoaded,
                   previousFiles?.voice(language) != files.voice(language) || previousFiles?.voiceModelIDs[language] != files.voiceModelIDs[language] {
                    voiceLoaded = nil
                    await speech.unload()
                    try check(id)
                }
                if mtLoaded, memorySaving || previousFiles?.translation != files.translation || previousFiles?.translationModel != files.translationModel { await translator.unload(); mtLoaded = false }
                try check(id)
                // App callers pass the current input mode. Voice preparation includes every
                // selected recognizer; text preparation never allocates speech recognition.
                let initialASR = resultMode == .voice ? try files.recognitionURL(for: recognitionLanguage)
                    : (resultMode == nil ? try? files.recognitionURL(for: recognitionLanguage) : nil)
                if asrLoaded, loadedASRURL != initialASR { await asr.unload(); asrLoaded = false; loadedASRURL = nil }
                if resultMode == .voice, !memorySaving, !mtLoaded, !asrLoaded,
                   files.translationModel == .voxNexus, let translation = files.translation,
                   files.recognitionPreference == .tinyASR, let initialASR,
                   TinyASRPack.allCases.contains(where: { $0.id == initialASR.lastPathComponent }) {
                    try check(id)
                    stage = L10n.text("Загружаю перевод…")
                    try await loadVoxAndTinyASR(translation: translation, recognition: initialASR, id: id)
                }
                // Large translation loading has a higher transient footprint. Finish it
                // before adding recognition; memory saving still defers MT to its stage.
                if resultMode == .voice, files.translation != nil, !memorySaving, !mtLoaded {
                    if asrLoaded { await asr.unload(); asrLoaded = false; loadedASRURL = nil }
                    stage = L10n.text("Загружаю перевод…")
                    try await translator.load(modelURL: files.localTranslation(), model: files.translationModel); mtLoaded = true
                    try check(id)
                }
                // MT loading yields to tab/language changes; honor the current Voice
                // requirement before allocating recognition, not its initial snapshot.
                let selectedASR = recognitionNeeded
                    ? (resultMode == .voice ? try files.recognitionURL(for: recognitionSource) : initialASR) : nil
                if asrLoaded, loadedASRURL != selectedASR {
                    await asr.unload(); asrLoaded = false; loadedASRURL = nil
                    try check(id)
                }
                if let selectedASR, resultMode == .voice || !files.translationModel.defersRecognitionLoading || (!memorySaving && selectedASR.lastPathComponent == RecognitionCatalog.ultraID) {
                    if !asrLoaded { stage = L10n.text("Загружаю распознавание…"); try await asr.load(modelURL: selectedASR); asrLoaded = true; loadedASRURL = selectedASR }
                }
                try check(id)
                // With a pending automatic text request the seed only reflects
                // the target. run() loads the resolved model after detection.
                let pendingDetection = deferUntilTextDetection && files.translationResolver != nil &&
                    (resultMode == .text || resultMode == .quick)
                if files.translation != nil, !memorySaving, !mtLoaded, !pendingDetection {
                    stage = L10n.text("Загружаю перевод…")
                    try await translator.load(modelURL: files.localTranslation(), model: files.translationModel)
                    mtLoaded = true
                }
                await releaseRecognitionIfRequested()
                try check(id); preparationSeconds = now - start; isReady = true
            } catch is CancellationError {} catch { if id == generation { self.error = error.localizedDescription } }
        }
        active = job; await job.value
    }
    public func updateTranslationResolver(_ resolver: TranslationResolver?) {
        guard !isBusy, let old = files else { return }
        files = PipelineFiles(asr: old.asr, translation: old.translation, voices: old.voices,
            voiceModelIDs: old.voiceModelIDs, translationModel: old.translationModel, omnilingual: old.omnilingual,
            ultra: old.ultra, recognitionPreference: old.recognitionPreference, compactASR: old.compactASR, translationResolver: resolver)
    }
    private func resolveTranslation(_ current: PipelineFiles, source: SpeechLanguage, target: SpeechLanguage, generation id: Int) async throws -> PipelineFiles {
        guard source != target, let resolve = current.translationResolver else { return current }
        let installation = try resolve(source, target)
        guard installation.model != current.translationModel || installation.url != current.translation else { return current }
        if mtLoaded { await translator.unload(); mtLoaded = false }
        try check(id)
        let updated = current.replacingTranslation(installation)
        files = updated
        return updated
    }
    public func updateVoices(russian: URL?, english: URL?) async {
        await updateVoices([.russian: russian, .english: english].compactMapValues { $0 })
    }
    public func updateVoices(_ voices: [SpeechLanguage: URL], modelIDs: [SpeechLanguage: String] = [:]) async {
        guard !isBusy, unloading == nil, let old = files, (old.voices != voices || old.voiceModelIDs != modelIDs) else { return }
        generation += 1; let id = generation
        isBusy = true; stage = L10n.text("Меняю голос…")
        let job = Task {
            defer { isBusy = false; stage = ""; active = nil }
            await drainVoicePreparation()
            await speech.unload(); voiceLoaded = nil
            guard id == generation, !Task.isCancelled else { return }
            files = PipelineFiles(asr: old.asr, translation: old.translation, voices: voices, voiceModelIDs: modelIDs, translationModel: old.translationModel, omnilingual: old.omnilingual, ultra: old.ultra, recognitionPreference: old.recognitionPreference, compactASR: old.compactASR, translationResolver: old.translationResolver)
        }
        active = job; await job.value
    }
    public func updateRecognitionPackage(_ url: URL?) async {
        guard let old = files else { return }
        await updateRecognitionFiles(asr: old.asr, ultra: old.ultra, omnilingual: url, preference: old.recognitionPreference)
    }
    public func updateRecognitionFiles(asr primary: URL?, ultra: URL?, omnilingual: URL?, preference: RecognitionPreference? = nil, compactASR: [String: URL]? = nil) async {
        guard !isBusy, unloading == nil, !Task.isCancelled, let old = files else { return }
        let changed = old.asr != primary || (compactASR != nil && compactASR != old.compactASR) ||
            old.ultra != ultra || old.omnilingual != omnilingual || (preference != nil && preference != old.recognitionPreference)
        let replaced = asrLoaded && loadedASRStamp != nil &&
            loadedASRFile.flatMap { try? VerifiedFileStamp($0) } != loadedASRStamp
        guard changed || replaced else { return }
        let updated = PipelineFiles(asr: primary, translation: old.translation, voices: old.voices,
            voiceModelIDs: old.voiceModelIDs, translationModel: old.translationModel, omnilingual: omnilingual,
            ultra: ultra, recognitionPreference: preference ?? old.recognitionPreference,
            compactASR: compactASR ?? old.compactASR, translationResolver: old.translationResolver)
        // Updating an unrelated language must not evict a ready microphone.
        if isReady, isRecognitionReady, !recognitionReleasePending, !replaced, loadedASRStamp != nil,
           updated.recognitionPreference == old.recognitionPreference,
           let next = try? updated.recognitionURL(for: recognitionSource), next == loadedASRURL {
            files = updated
            return
        }
        generation += 1; let id = generation
        isBusy = true
        let job = Task {
            defer { isBusy = false; active = nil }
            if asrLoaded { await asr.unload(); asrLoaded = false; loadedASRURL = nil }
            guard id == generation, !Task.isCancelled else { return }
            files = updated
        }
        active = job; await job.value
    }
    /// Warm recognition during voice preparation, before presenting the microphone.
    public func preloadRecognition(source: SpeechLanguage?) async {
        guard isReady, !isBusy, unloading == nil, let files else { return }
        generation += 1; let id = generation
        isBusy = true; recognitionPreparationError = nil
        let job = Task {
            defer { isBusy = false; stage = ""; active = nil }
            do {
                let url = try files.recognitionURL(for: source)
                if asrLoaded, loadedASRURL != url { await asr.unload(); asrLoaded = false; loadedASRURL = nil }
                try check(id)
                if !asrLoaded {
                    // Respect the existing low-memory policy when warming before capture.
                    if memorySaving, mtLoaded { await translator.unload(); mtLoaded = false }
                    if memorySaving, voiceLoaded != nil { await speech.unload(); voiceLoaded = nil }
                    stage = L10n.text("Загружаю распознавание…")
                    try await asr.load(modelURL: url); asrLoaded = true; loadedASRURL = url
                }
                try check(id)
            } catch is CancellationError {} catch { if id == generation { recognitionPreparationError = error.localizedDescription } }
            // Native loading can finish after cancellation invalidates a waiting tab
            // request. Its owning job must still release a context no longer needed.
            if !recognitionNeeded, asrLoaded {
                await asr.unload(); asrLoaded = false; loadedASRURL = nil
            }
        }
        active = job; await job.value
    }

    /// Keyboard input only. Recordings retain the voice result and history path.
    /// False means the caller should run its existing local translation path.
    public func runPlanText(_ text: String, source: SpeechLanguage?, target: SpeechLanguage,
                            router: PlanRouter, speakResult: Bool = false, pair: LanguagePair? = nil,
                            resultMode: ConversationMode = .text,
                            chooseDirection: @escaping @MainActor () -> Void = {}) async -> Bool {
        guard router.enabled else { return false }
        guard !isBusy, unloading == nil, !Task.isCancelled else { return true }
        generation += 1
        let id = generation, request = router.generation
        activeMode = resultMode
        isBusy = true; stage = "ChatGPT"; player.stop()
        usesPartialTranslationPresentation = true
        currentFields = ConversationFields()
        sourceText = text
        var fallback = false
        let job = Task { [self] in
            defer {
                currentFields.partialTranslation = nil; currentFields.isOnlinePreview = false
                usesPartialTranslationPresentation = false
                isBusy = false; stage = ""; active = nil
            }
            let start = now
            do {
                let input = pair.map { PlanInput.pairedText(text, $0) } ?? .text(text)
                let preview: PlanRouter.Preview = { [weak self] value in
                    guard let self, self.generation == id, request == router.generation,
                          self.activeMode == resultMode, !Task.isCancelled else { return }
                    self.currentFields.partialTranslation = value
                    self.currentFields.isOnlinePreview = value != nil
                }
                let response = try await router.run(input, source: source, target: target, preview: preview)
                currentFields.partialTranslation = nil; currentFields.isOnlinePreview = false
                usesPartialTranslationPresentation = false
                guard let answer = response else {
                    try check(id)
                    fallback = true
                    return
                }
                try check(id)
                guard request == router.generation else { throw CancellationError() }
                let destination: SpeechLanguage
                if let pair {
                    guard let other = pair.other(than: answer.language) else { throw PipelineError.textNeedsLanguage }
                    destination = other
                } else { destination = target }
                translatedText = answer.translated
                resolvedSource = answer.language; resolvedTarget = destination
                currentFields.timing = TranslationTiming(recognitionSeconds: nil, translationSeconds: now - start, networkTiming: answer.networkTiming)
                currentFields.completionOrder = id
                if let archive {
                    do {
                        let entry = try await archive.save(original: text, translation: translatedText, source: answer.language, target: destination)
                        try check(id); lastHistoryID = entry
                    } catch is CancellationError { throw CancellationError() }
                    catch { if id == generation { archiveWarning = L10n.text("Не удалось сохранить историю: ") + error.localizedDescription } }
                }
                try check(id)
                if speakResult, let files, files.voice(destination) != nil {
                    var metric = PipelineBenchmark(source: answer.language, inputKind: "text", inputMode: "text",
                        audioSeconds: nil, thermalState: "unknown", memorySaving: memorySaving)
                    try await speak(translatedText, target: destination, id: id, files: files, metric: &metric, start: start, historyID: lastHistoryID)
                }
            } catch is CancellationError { }
            catch PipelineError.textNeedsLanguage where pair != nil {
                if id == generation && request == router.generation && !Task.isCancelled { chooseDirection() }
            }
            catch { if id == generation { self.error = error.localizedDescription } }
        }
        active = job
        await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
        return !fallback || generation != id || request != router.generation || Task.isCancelled
    }
    public func run(audio: CapturedAudio?, text: String = "", source requestedSource: SpeechLanguage?, target requestedTarget: SpeechLanguage? = nil, speakResult: Bool = true, inputMode: String, thermal: String, preview: RecordingPreviewResult? = nil, stoppedAt: Double? = nil, recordedSeconds: Double? = nil, processingMode: String = "after-stop", fallbackReason: String? = nil, verifyPreview: Bool = false, resultMode: ConversationMode? = nil, originalRecording: CapturedAudio? = nil,
                    microphone: MicrophoneTranslation? = nil, pair: LanguagePair? = nil, correcting: Correction? = nil, adaptiveRecognition: AdaptiveASREngine? = nil) async {
        guard isReady, !isBusy, unloading == nil, let files else { return }
        generation += 1; let id = generation
        if correcting == nil, resultMode != .quick { discardDirectionRetry() }
        if let pair {
            guard audio != nil, requestedSource == nil, microphone?.isCurrent != false else { return }
            if let preview, preview.blocks > 0 {
                guard let language = preview.source, let other = pair.other(than: language),
                      preview.target == other else { return }
            }
        }
        let longKeyboardPreview = audio == nil && (resultMode ?? .text) != .voice && LocalTextPreviewPolicy.accepts(text)
        let displayParts = microphone == nil && (longKeyboardPreview || (showsTranslationPartials && files.translationModel == .index9B))
        activeMode = resultMode ?? (audio == nil ? .text : .voice)
        let useFileRecords = experimentalIndex9BFileRecords && inputMode == "audio-file" &&
            activeMode == .voice && audio != nil && preview == nil && !verifyPreview && !speakResult
        if activeMode == .voice {
            if correcting == nil { voiceRecording.clear(); hasOriginalRecording = false }
            voiceSpeechShareCache.clear()
        }
        currentFields.review = []
        currentFields.fileDirectionRetry = nil
        currentFields.timing = nil; currentFields.completionOrder = nil; currentFields.partialTranslation = nil; currentFields.isLocalTextPreview = false
        isBusy = true; error = nil; resolvedSource = nil; resolvedTarget = nil; speechNotice = nil; sourceText = ""; translatedText = ""; lastHistoryID = nil; archiveWarning = nil; player.stop()
        let job = Task { [self] in
            var files = files
            var source = verifyPreview ? requestedSource : (preview?.source ?? requestedSource)
            var metric = PipelineBenchmark(source: requestedSource, inputKind: audio == nil ? "text" : "speech", inputMode: inputMode,
                audioSeconds: recordedSeconds ?? audio?.durationSeconds, thermalState: thermal, memorySaving: memorySaving)
            metric.translationModelID = microphone == nil ? files.translationModel.rawValue : "ChatGPT"
            metric.processingMode = processingMode; metric.fallbackReason = preview?.fallbackReason ?? fallbackReason
            metric.preprocessingSeconds = preview?.processingSeconds
            metric.previewBlocks = preview?.blocks
            metric.recognitionModelID = preview?.recognitionEngineID
            metric.asrSeconds = preview?.asrSeconds; metric.mtSeconds = preview?.mtSeconds
            let start = stoppedAt ?? now
            var earlyPlayback: Task<Void, Error>?
            var earlySpeech: RecordingPreviewSpeech?
            var streamedStart: StreamedSpeechStart?
            var earlyAudioHistoryID: UUID?
            var recordingHistoryID: UUID?
            var newText = ""
            var validatedSpeech = verifyPreview ? nil : preview?.firstSpeech
            sourceText = verifyPreview ? "" : (preview?.sourceText ?? ""); translatedText = verifyPreview ? "" : (preview?.translatedText ?? "")
            defer { usesPartialTranslationPresentation = false; partialRequest = nil; currentFields.partialTranslation = nil; currentFields.isLocalTextPreview = false; earlyPlayback?.cancel(); streamedStart?.cancel(); isSpeaking = false; isSpeechPaused = false; translationProgress = nil; player.stop(); metric.totalSeconds = now - start; samples.append(metric); isBusy = false; stage = ""; active = nil }
            do {
                if let microphone {
                    // The compact Mac microphone is an explicit capture too;
                    // retain the same transcript-only consent and generation
                    // contract, never permit imported or arbitrary quick text.
                    let explicitCapture = activeMode == .voice || (activeMode == .quick && inputMode == "quick-dictation")
                    guard microphone.isCurrent, explicitCapture, audio != nil, originalRecording != nil,
                          inputMode != "audio-file", preview == nil else { throw CancellationError() }
                } else if files.translation == nil {
                    throw PlanFailure.noLocalModel
                }
                if correcting == nil, activeMode == .voice, let recording = originalRecording {
                    do {
                        try await voiceRecording.replace(with: recording)
                        try check(id); hasOriginalRecording = true
                    } catch is CancellationError { throw CancellationError() }
                    catch { archiveWarning = L10n.text("Не удалось сохранить запись оригинала: ") + error.localizedDescription }
                }
                if !verifyPreview, speakResult, let prepared = preview?.firstSpeech,
                   let target = preview?.target, voiceLoaded == target,
                   translatedText.hasPrefix(prepared.text) {
                    earlySpeech = prepared; isSpeaking = true; isSpeechPaused = false
                    player.setRate(Float(playbackSpeed.rawValue))
                    metric.playbackScheduledSeconds = now - start
                    metric.ttsSeconds += prepared.seconds
                    metric.spokenSeconds += Double(prepared.pcm.samples.count) / Double(prepared.pcm.sampleRate)
                    metric.ttsFragments += 1
                    earlyPlayback = Task { try await player.play(prepared.pcm) }
                }
                if memorySaving, voiceLoaded != nil { await speech.unload(); voiceLoaded = nil }
                try check(id)
                if let audio, !audio.samples.isEmpty {
                    if memorySaving, mtLoaded { await translator.unload(); mtLoaded = false }
                    try check(id)
                    let baselineURL = try files.recognitionURL(for: source)
                    // The owner supplies a qualified, cached hint only for its
                    // requested Auto mode. Recheck the entire request boundary here.
                    let hint: AdaptiveASREngine? = AdaptiveASRPolicy.qualifiesForShortAudio(language: requestedSource,
                        duration: originalRecording?.durationSeconds ?? audio.durationSeconds,
                        fixedSingleDirection: pair == nil && activeMode == .voice && correcting == nil,
                        local: microphone == nil, hasPreview: preview != nil || verifyPreview) ? adaptiveRecognition : nil
                    let candidateURL: URL? = hint.flatMap {
                        switch $0 {
                        case .tinyEast: return files.compactASR[TinyASRPack.east.id]
                        case .whisper: return files.asr
                        }
                    }
                    let selectedURL = hint.flatMap { engine in candidateURL.flatMap { engine.matches($0) ? $0 : nil } } ?? baselineURL
                    var verificationStart = now
                    @MainActor func decode(_ url: URL, qualified: AdaptiveASREngine?) async throws -> ASRResult {
                        if asrLoaded && loadedASRURL != url { await asr.unload(); asrLoaded = false; loadedASRURL = nil }
                        try check(id)
                        if !asrLoaded {
                            let t = now; stage = L10n.text("Загружаю распознавание…")
                            try await asr.load(modelURL: url); asrLoaded = true; loadedASRURL = url
                            metric.asrLoadSeconds = (metric.asrLoadSeconds ?? 0) + now - t
                        }
                        try check(id)
                        stage = requestedSource == nil ? L10n.text("Определяю язык и распознаю…") : L10n.text("Распознаю речь…")
                        if verifyPreview { stage = L10n.text("Проверяю распознанный текст…") }
                        verificationStart = now
                        let result = try await asr.transcribe(audio, language: source)
                        try check(id)
                        if let qualified, let source {
                            guard result.engineID == qualified.modelID, result.language == source,
                                  AdaptiveASRPolicy.usable(result.text, language: source) else { throw PipelineError.noSpeech }
                        }
                        return result
                    }
                    let result: ASRResult
                    do {
                        result = try await decode(selectedURL, qualified: hint.flatMap { $0.matches(selectedURL) ? $0 : nil })
                    } catch PipelineError.unsupportedLanguage where pair != nil {
                        throw PipelineError.textNeedsLanguage
                    } catch {
                        try check(id)
                        // No cross-route retries for ordinary/manual requests or
                        // cancellation. A qualified short-audio route may retry
                        // only the other already-installed exact baseline once.
                        if case PipelineError.cancelled = error { throw error }
                        guard !(error is CancellationError), hint != nil, selectedURL != baselineURL,
                              let baseline = AdaptiveASREngine.allCases.first(where: { $0.matches(baselineURL) }) else { throw error }
                        await asr.unload() // partial native load can retain state
                        asrLoaded = false; loadedASRURL = nil
                        try check(id)
                        metric.fallbackReason = "adaptive-recognition-fallback"
                        result = try await decode(baselineURL, qualified: baseline)
                    }
                    metric.recognitionModelID = result.engineID
                    try check(id)
                    source = source ?? result.language
                    newText = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    sourceText = verifyPreview ? newText : [sourceText, newText].filter { !$0.isEmpty }.joined(separator: " ")
                    if verifyPreview { metric.verificationSeconds = now - verificationStart }
                    metric.asrSeconds = (metric.asrSeconds ?? 0) + result.processingSeconds
                } else if audio == nil {
                    newText = text.trimmingCharacters(in: .whitespacesAndNewlines); sourceText = newText
                    if requestedSource == nil { source = TextLanguageDetection.detect(sourceText) }
                }
                guard let source else { throw PipelineError.textNeedsLanguage }
                let target: SpeechLanguage
                if let pair {
                    guard let other = pair.other(than: source) else { throw PipelineError.textNeedsLanguage }
                    target = other
                } else {
                    guard requestedTarget != nil || [SpeechLanguage.russian, .english].contains(source) else { throw PipelineError.textNeedsLanguage }
                    target = requestedTarget ?? source.opposite
                }
                guard source.isEnabled, target.isEnabled else { throw PipelineError.modelLanguageUnavailable }
                resolvedSource = source; metric.source = source
                resolvedTarget = target; metric.target = target
                // Silence must fail before Auto can swap (unload) the warm model, and a recognized recording is
                // archived even when no installed model covers the detected pair.
                guard !sourceText.isEmpty else { throw PipelineError.noSpeech }
                if pair != nil, speakResult, !memorySaving, thermal == "nominal" || thermal == "fair" {
                    startVoicePreparation(target)
                }
                if correcting == nil, activeMode == .voice, let recording = voiceRecording.url, let archive {
                    do { recordingHistoryID = try await archive.saveOriginalRecording(recording, text: sourceText, language: source) }
                    catch { archiveWarning = L10n.text("Не удалось сохранить запись оригинала: ") + error.localizedDescription }
                    try check(id)
                }
                if microphone == nil {
                    files = try await resolveTranslation(files, source: source, target: target, generation: id)
                    metric.translationModelID = files.translationModel.rawValue
                    guard source == target || files.translationModel.supports(source: source, target: target) else { throw PipelineError.modelLanguageUnavailable }
                }
                metric.voiceModelID = files.voiceModelIDs[target] ?? files.voice(target)?.lastPathComponent
                await releaseRecognitionIfRequested()
                if memorySaving, asrLoaded { await asr.unload(); asrLoaded = false }
                try check(id)
                // Send the final, non-empty transcript exactly once. Audio, previews and
                // imported files never enter PlanRouter. Reuse local voice history and TTS.
                if let microphone {
                    // On memory-saving devices wait until ASR has released its model.
                    if memorySaving, speakResult, thermal == "nominal" || thermal == "fair" {
                        startVoicePreparation(target)
                    }
                    stage = "ChatGPT"
                    let started = now
                    let answer = try await microphone.translate(sourceText, from: source, to: target)
                    try check(id)
                    guard microphone.isCurrent else { throw CancellationError() }
                    translatedText = answer
                    metric.mtSeconds = now - started
                    metric.mtFragments = 1
                }
                let reconciliation = verifyPreview ? RecordingReconciliation(finalText: sourceText,
                    blocks: preview?.source == source && preview?.target == target ? (preview?.translations ?? []) : []) : nil
                if let reconciliation {
                    metric.reusedPreviewBlocks = reconciliation.reusedBlocks
                    metric.retranslatedParts = reconciliation.parts.filter { $0.translation == nil }.count
                    if let cached = preview?.firstSpeech, !cached.text.isEmpty, reconciliation.confirmedPrefix.hasPrefix(cached.text) {
                        validatedSpeech = cached
                    }
                }
                let parts = reconciliation?.parts ?? (microphone != nil || newText.isEmpty ? [] : [RecordingReconciliation.Part(source: newText, translation: nil)])
                for part in parts {
                    try check(id)
                    if source == target {
                        translatedText = [translatedText, part.source].filter { !$0.isEmpty }.joined(separator: " ")
                        continue
                    }
                    if let cached = part.translation {
                        translatedText = [translatedText, cached].filter { !$0.isEmpty }.joined(separator: " ")
                        continue
                    }
                usesPartialTranslationPresentation = displayParts
                if !mtLoaded { let t = now; stage = L10n.text("Загружаю перевод…"); try await translator.load(modelURL: files.localTranslation(), model: files.translationModel); mtLoaded = true; metric.mtLoadSeconds = now - t }
                try check(id); stage = L10n.text("Перевожу…")
                let paragraphText = audio == nil && (activeMode == .text || activeMode == .quick)
                let hasParagraphs = paragraphText && ParagraphTranslation(part.source) != nil
                translationProgress = displayParts || part.source.count >= 1000 || hasParagraphs ? TranslationWork(pieces: [part.source]).progress : nil
                // The first finished sentence is spoken while the rest is generated; the text itself is unchanged.
                if !longKeyboardPreview, !hasParagraphs, files.translationModel != .voxNexus, streamedStart == nil, speakResult, !memorySaving,
                       earlySpeech == nil, translatedText.isEmpty, files.voice(target) != nil {
                    streamedStart = StreamedSpeechStart()
                    #if os(macOS)
                    // Overlap loading the selected lightweight voice with
                    // decoding. Synthesis still waits for a complete sentence.
                    if audio == nil, thermal == "nominal" || thermal == "fair",
                       let voice = files.voice(target),
                       (files.voiceModelIDs[target] ?? voice.lastPathComponent).hasPrefix("vits-piper-") {
                        startVoicePreparation(target)
                    }
                    #endif
                }
                let streaming = translatedText.isEmpty ? streamedStart : nil
                let previousTranslation = translatedText, requestID = UUID()
                partialRequest = requestID
                let reportProgress: @Sendable (TranslationProgress) -> Void = { [weak self] update in
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == id, self.partialRequest == requestID,
                              let current = self.translationProgress,
                              update.totalCharacters == current.totalCharacters,
                              update.revision >= current.revision,
                              update.completedCharacters >= current.completedCharacters else { return }
                        self.translationProgress = update
                    }
                }
                let reportPartial: @Sendable (String) -> Void = { [weak self] text in
                    Task { @MainActor [weak self] in
                        // A translation callback can reach the main actor during final playback
                        // or a later part of the same turn. It must not start another voice.
                        guard let self, self.generation == id, self.partialRequest == requestID else { return }
                        if displayParts {
                            let value = [previousTranslation, text].filter { !$0.isEmpty }.joined(separator: " ")
                            self.currentFields.partialTranslation = value.isEmpty ? nil : value
                            self.currentFields.isLocalTextPreview = longKeyboardPreview && !value.isEmpty
                        }
                        guard let streaming else { return }
                        streaming.offer(text, prepare: { sentence in
                            guard let voice = files.voice(target) else { return nil }
                            try await self.ensureVoice(target, directory: voice, id: id)
                            let producer = try SpeechPreparation(text: sentence, speech: self.speech)
                            var samples: [Float] = [], rate = 0, seconds = 0.0
                            // SpeechPreparation can split even a single sentence (including a
                            // smaller first fragment). Retain every piece before claiming it.
                            while let part = try await producer.next() {
                                try self.check(id)
                                guard rate == 0 || rate == part.pcm.sampleRate else { throw PipelineError.invalidAudio }
                                rate = part.pcm.sampleRate; samples += part.pcm.samples; seconds += part.synthesisSeconds
                            }
                            guard !samples.isEmpty else { return nil }
                            return RecordingPreviewSpeech(text: sentence, pcm: SpeechPCM(samples: samples, sampleRate: rate), seconds: seconds)
                        }, play: { prepared in
                            self.isSpeaking = true; self.isSpeechPaused = false
                            self.player.setRate(Float(self.playbackSpeed.rawValue))
                            return Task { try await self.player.play(prepared.pcm) }
                        })
                    }
                }
                let result: TranslationResult
                if useFileRecords, files.translationModel == .index9B,
                          source == .english, target == .russian,
                          let pieces = FileRecordPlan.split(part.source) {
                    result = try await translateFileRecords(pieces, source: source, target: target, id: id,
                                                            displayParts: displayParts, metric: &metric)
                } else if hasParagraphs {
                    result = try await translator.translateParagraphs(text: part.source, source: source, target: target,
                        provisional: longKeyboardPreview, progress: reportProgress, partial: reportPartial)
                } else if longKeyboardPreview {
                    result = try await translator.translateProvisional(text: part.source, source: source, target: target,
                        progress: reportProgress, partial: reportPartial)
                } else {
                    result = try await translator.translate(text: part.source, source: source, target: target,
                        progress: reportProgress, partial: reportPartial)
                }
                partialRequest = nil; currentFields.partialTranslation = nil; currentFields.isLocalTextPreview = false
                translationProgress = nil
                try check(id)
                guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PipelineError.inference }
                translatedText = [translatedText, result.text].filter { !$0.isEmpty }.joined(separator: " ")
                metric.mtSeconds = (metric.mtSeconds ?? 0) + result.processingSeconds; metric.firstTokenSeconds = result.firstTokenSeconds; metric.mtFragments += result.fragments
                }
                guard !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PipelineError.inference }
                // Freeze timings with the completed result, before history I/O or automatic speech.
                currentFields.timing = TranslationTiming(recognitionSeconds: metric.asrSeconds, translationSeconds: metric.mtSeconds ?? 0,
                    recognitionEngineID: metric.recognitionModelID)
                currentFields.completionOrder = id
                if let archive {
                    do {
                        let entry: UUID?
                    if let correcting, let history = archive as? TranslationHistory {
                        entry = try await history.correctTurn(originalID: correcting.recording, translationID: correcting.translation,
                            original: sourceText, translation: translatedText, source: source, target: target)
                    } else {
                        entry = try await archive.save(original: sourceText, translation: translatedText, source: source, target: target)
                    }
                        try check(id); lastHistoryID = entry
                    } catch is CancellationError { throw CancellationError() }
                    catch { if id == generation { archiveWarning = L10n.text("Не удалось сохранить историю: ") + error.localizedDescription } }
                }
                try check(id)
                await releaseRecognitionIfRequested()
                if memorySaving, mtLoaded { await translator.unload(); mtLoaded = false }
                try check(id)
                if files.voice(target) == nil { speechNotice = target.hasVoice ? L10n.text("Скачайте голос в настройках, чтобы озвучить перевод.") : L10n.text("Для этого языка пока доступен перевод без озвучки.") }
                if metric.fallbackReason == "adaptive-recognition-fallback" {
                    speechNotice = [speechNotice, L10n.text("Авто: использована резервная модель распознавания.")].compactMap { $0 }.joined(separator: "\n")
                }
                if microphone == nil, files.translationModel == .voxNexus {
                    let findings = try await VoxReview.checkResponsive(sourceText, translation: translatedText,
                        source: source, target: target)
                    try check(id)
                    currentFields.review = findings
                }
                if correcting != nil { discardDirectionRetry() }
                if pair != nil, activeMode == .voice, inputMode == "audio-file" {
                    currentFields.fileDirectionRetry = AudioFileDirectionRetry(id: UUID(), source: target, target: source)
                }
                if pair != nil, activeMode == .voice, inputMode != "audio-file", let originalRecording {
                    let prior = Correction(recording: recordingHistoryID, translation: lastHistoryID)
                    alternateVoiceSource = target
                    correctRecording = { [weak self] speak in
                        guard let self, microphone?.isCurrent != false else { return }
                        let previous = self.voiceFields
                        await self.run(audio: originalRecording, source: target, target: source, speakResult: speak ?? speakResult,
                            inputMode: inputMode, thermal: thermal, originalRecording: originalRecording,
                            microphone: microphone, correcting: prior)
                        if self.alternateVoiceSource != nil {
                            let failure = self.voiceFields.error
                            self.voiceFields = previous
                            self.voiceFields.error = failure
                        }
                    }
                }
                if let streamedStart, streamedStart.started {
                    await streamedStart.finish(); try check(id)
                    if let prepared = streamedStart.speech {
                        if translatedText.hasPrefix(prepared.text) {
                            earlySpeech = prepared
                            metric.playbackScheduledSeconds = streamedStart.startedAt.map { $0 - start }
                            metric.ttsSeconds += prepared.seconds; metric.ttsFragments += 1
                            metric.spokenSeconds += Double(prepared.pcm.samples.count) / Double(prepared.pcm.sampleRate)
                        } else { player.stop() } // A retried translation changed the start: speak it in full.
                    }
                }
                if let earlyPlayback { try await earlyPlayback.value; try check(id) }
                if let earlySpeech, let archive, let entry = lastHistoryID {
                    earlyAudioHistoryID = entry
                    do { try await archive.appendAudio(earlySpeech.pcm, to: entry) }
                    catch { await archive.abortAudio(entry); lastHistoryID = nil; archiveWarning = L10n.text("Озвучка не сохранена: ") + error.localizedDescription }
                }
                if speakResult, currentFields.review.isEmpty, files.voice(target) != nil {
                    let remaining = earlySpeech.map { String(translatedText.dropFirst($0.text.count)).trimmingCharacters(in: .whitespacesAndNewlines) } ?? translatedText
                    try await speak(remaining, target: target, id: id, files: files, metric: &metric, start: start, historyID: lastHistoryID,
                        cached: earlySpeech == nil ? validatedSpeech : nil, continuingPlayback: earlySpeech != nil, completedPrefix: earlySpeech?.pcm)
                }
                metric.status = "completed"
            } catch is CancellationError {
                if let archive, let entry = earlyAudioHistoryID { await archive.abortAudio(entry) }
                metric.status = "cancelled"
            } catch {
                if let archive, let entry = earlyAudioHistoryID { await archive.abortAudio(entry) }
                metric.status = id == generation ? "failed" : "cancelled"
                if id == generation {
                    if activeMode == .voice, case PipelineError.textNeedsLanguage = error, let pair, let clip = originalRecording ?? audio {
                        // Retain a single local recording for an explicit choice. Never send
                        // an unrecognized language or an obsolete request to the network.
                        directionRetry = pair
                        retryRecording = { [weak self] from, to in
                            guard microphone?.isCurrent != false else { return }
                            await self?.run(audio: clip, source: from, target: to, speakResult: speakResult,
                                inputMode: inputMode, thermal: thermal, originalRecording: originalRecording, microphone: microphone)
                        }
                    } else { self.error = error.localizedDescription }
                }
            }
            if !recognitionNeeded { recognitionReleasePending = true }
            await releaseRecognitionIfRequested()
        }
        active = job; await job.value
    }
    /// Keep a single result and history entry. Commit only after every record succeeds.
    private func translateFileRecords(_ pieces: [String], source: SpeechLanguage, target: SpeechLanguage,
                                      id: Int, displayParts: Bool, metric: inout PipelineBenchmark) async throws -> TranslationResult {
        var work = TranslationWork(pieces: pieces)
        var joined = TranslationJoiner()
        var review = FileRecordReview()
        // The entire cache is scoped to this request, language pair and loaded model.
        var translations: [Data: String] = [:]
        var seconds = 0.0, fragments = 0, reused = 0
        var firstToken: Double?
        translationProgress = work.progress
        metric.processingMode = "file-records"
        for units in FileRecordPlan.translationUnits(for: pieces) {
            guard let piece = work.current else { throw PipelineError.inference }
            var record = TranslationJoiner()
            for unit in units {
                try check(id)
                let key = FileRecordPlan.key(unit)
                if let cached = translations[key] {
                    record.append(cached, for: unit)
                    reused += 1
                    continue
                }
                let input = unit.trimmingCharacters(in: .whitespacesAndNewlines)
                let result = try await translator.translate(text: input, source: source, target: target)
                try check(id)
                let output = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !output.isEmpty else { throw PipelineError.inference }
                if translations.isEmpty { firstToken = result.firstTokenSeconds }
                seconds += result.processingSeconds
                fragments += result.fragments
                translations[key] = output
                record.append(output, for: unit)
            }
            review.inspect(source: piece, translation: record.text)
            joined.append(record.text, for: piece)
            work.completeCurrent()
            translationProgress = work.progress
            if displayParts { currentFields.partialTranslation = joined.text }
        }
        metric.fileRecordCount = pieces.count
        metric.fileRecordReusedParts = reused
        metric.fileRecordNumberWarnings = review.numberWarnings
        metric.fileRecordDateWarnings = review.dateWarnings
        return TranslationResult(text: joined.text, firstTokenSeconds: firstToken,
                                 processingSeconds: seconds, fragments: fragments)
    }
    private func speak(_ text: String, target: SpeechLanguage, id: Int, files: PipelineFiles, metric: inout PipelineBenchmark, start: Double, historyID: UUID? = nil, cached: RecordingPreviewSpeech? = nil, continuingPlayback: Bool = false, completedPrefix: SpeechPCM? = nil, archiveOriginal: Bool = false) async throws {
        guard let voice = files.voice(target) else { throw PipelineError.voiceUnavailable }
        if !continuingPlayback { isSpeechPaused = false }
        player.setRate(Float(playbackSpeed.rawValue))
        isSpeaking = true; isWaitingForSpeech = !continuingPlayback
        defer { isSpeaking = false; isSpeechPaused = false; isWaitingForSpeech = false }
        if voicePreparation != nil || voiceLoaded != target {
            let t = now
            stage = L10n.text("Загружаю голос…")
            try await ensureVoice(target, directory: voice, id: id)
            metric.ttsLoadSeconds = (metric.ttsLoadSeconds ?? 0) + (now - t)
        }
        try check(id)
        let validCache = cached.flatMap { text.hasPrefix($0.text) ? $0 : nil }
        let remaining = validCache.map { String(text.dropFirst($0.text.count)).trimmingCharacters(in: .whitespacesAndNewlines) } ?? text
        let voiceID = files.voiceModelIDs[target] ?? voice.lastPathComponent
        // A preview or a streamed prefix has already been consumed. Only plan the unspoken tail.
        // At higher playback speeds the next long sentence may not be ready in time.
        let bySentence = voiceID == SharedModelAssets.supertonicVoice.id &&
            (remaining.utf16.count > 90 ? playbackSpeed.rawValue <= 1.25 : !continuingPlayback && validCache == nil)
        let producer = try SpeechPreparation(text: remaining, speech: speech, startWithSentence: bySentence)
        var savingID = historyID
        // A text-only history entry has an ID, but must never acquire a replay identity
        // for an older voice when audio recording is switched off.
        if savingID != nil, !(await recordsSpeech) { savingID = nil }
        try check(id)
        let shareCache = activeSpeechCache
        do {
            try shareCache?.begin(text: continuingPlayback ? translatedText : text, language: target, original: archiveOriginal,
                                  voice: voice, voiceModelID: files.voiceModelIDs[target])
            if let completedPrefix { try shareCache?.append(completedPrefix) }
        } catch {
            shareCache?.abort(); archiveWarning = L10n.text("Озвучка не сохранена: ") + error.localizedDescription
        }
        nextSpeech = Task {
            if let cache = validCache { return PreparedSpeech(text: cache.text, pcm: cache.pcm, synthesisSeconds: cache.seconds, removedSilenceSeconds: 0) }
            return try await producer.next()
        }
        do {
            while let pending = nextSpeech {
                isWaitingForSpeech = true
                stage = metric.ttsFragments == 0 ? L10n.text("Готовлю озвучку…") : L10n.text("Готовлю следующую часть…")
                let wait = now
                guard let part = try await pending.value else { nextSpeech = nil; break }
                metric.speechQueueWaitSeconds += now - wait
                try check(id)
                metric.ttsSeconds += part.synthesisSeconds; metric.removedSilenceSeconds += part.removedSilenceSeconds
                do { try shareCache?.append(part.pcm) }
                catch { shareCache?.abort(); archiveWarning = L10n.text("Озвучка не сохранена: ") + error.localizedDescription }
                if let archive, let entry = savingID {
                    do { try await archive.appendAudio(part.pcm, to: entry) }
                    catch { await archive.abortAudio(entry); savingID = nil; archiveWarning = L10n.text("Озвучка не сохранена: ") + error.localizedDescription }
                }
                try check(id)
                // A single look-ahead task: current playback and at most one prepared PCM.
                nextSpeech = Task { try await producer.next() }
                if metric.playbackScheduledSeconds == nil { metric.playbackScheduledSeconds = now - start }
                stage = L10n.text("Озвучиваю…")
                isWaitingForSpeech = false
                try await player.play(part.pcm); try check(id)
                metric.spokenSeconds += Double(part.pcm.samples.count) / Double(part.pcm.sampleRate); metric.ttsFragments += 1
            }
            try check(id)
            shareCache?.finish()
            if let archive, let entry = savingID {
                do {
                    try await archive.finishAudio(entry)
                    guard await recordsSpeech, id == generation else { return }
                    if archiveOriginal {
                        archivedOriginalSpeech[activeMode] = ArchivedSpeech(historyID: entry, text: text, language: target,
                            voice: files.voice(target), voiceModelID: files.voiceModelIDs[target])
                    } else {
                        archivedSpeech[activeMode] = speechIdentity(text: translatedText.trimmingCharacters(in: .whitespacesAndNewlines), language: target, files: files)
                    }
                }
                catch { await archive.abortAudio(entry); archiveWarning = L10n.text("Озвучка не сохранена: ") + error.localizedDescription }
            }
        } catch {
            nextSpeech?.cancel(); speech.cancel(); _ = await nextSpeech?.result; nextSpeech = nil
            shareCache?.abort()
            if let archive, let entry = savingID { await archive.abortAudio(entry) }
            throw error
        }
    }
    /// Return a private copy only when completed audio matches this exact field.
    /// Never synthesizes speech as a side effect of sharing.
    public func copyTextSpeechForSharing(text: String, language: SpeechLanguage, original: Bool, into directory: URL) async throws -> URL? {
        if let copy = try textSpeechShareCache.copy(text: text, language: language, original: original, into: directory) { return copy }
        let cached = original ? archivedOriginalSpeech[.text] : archivedSpeech[.text]
        guard let cached, cached.text == text.trimmingCharacters(in: .whitespacesAndNewlines), cached.language == language, let archive else { return nil }
        do { return try await archive.copyAudio(cached.historyID, into: directory) }
        catch HistoryError.missing { return nil }
    }
    public var hasVoiceTranslationSpeech: Bool {
        guard let language = voiceFields.resolvedTarget else { return false }
        return voiceSpeechShareCache.contains(text: voiceFields.translatedText, language: language, original: false)
    }
    /// Completed current Voice audio, independent of history and of the Text workspace.
    public func copyVoiceTranslationSpeech(into directory: URL) throws -> URL? {
        guard let language = voiceFields.resolvedTarget else { return nil }
        return try voiceSpeechShareCache.copy(text: voiceFields.translatedText, language: language, original: false, into: directory)
    }
    /// Call after cancellation/draining on exit; never removes recordings saved in history.
    public func clearTemporarySpeech() { discardDirectionRetry(); textSpeechShareCache.clear(); voiceSpeechShareCache.clear(); voiceRecording.clear(); hasOriginalRecording = false }
    public func copyOriginalRecording(into directory: URL) throws -> URL? { try voiceRecording.copy(into: directory) }
    public func playOriginalRecording() async {
        guard !isBusy, unloading == nil, hasOriginalRecording else { return }
        activeMode = .voice
        generation += 1; let id = generation
        isBusy = true; isSpeaking = true; isPlayingOriginalRecording = true; isSpeechPaused = false
        error = nil; stage = L10n.text("Воспроизвожу запись…")
        let job = Task {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KatSpeechReplay").appendingPathComponent(UUID().uuidString)
            defer {
                player.stop(); isBusy = false; isSpeaking = false; isPlayingOriginalRecording = false
                isSpeechPaused = false; stage = ""; active = nil
                try? FileManager.default.removeItem(at: directory)
            }
            do {
                guard let file = try voiceRecording.copy(into: directory) else { throw HistoryError.missing }
                try check(id); player.setRate(Float(playbackSpeed.rawValue))
                try await player.play(file: file); try check(id)
            } catch is CancellationError {} catch { if id == generation { self.error = error.localizedDescription } }
        }
        active = job; await job.value
    }
    public func replay(mode: ConversationMode? = nil) async {
        let selectedMode = mode ?? activeMode
        let result = fields(for: selectedMode)
        guard let target = result.resolvedTarget else { return }
        await readAloud(result.translatedText, language: target, mode: selectedMode)
    }
    private func playCompletedSpeech(_ audio: URL, id: Int) async throws {
        try check(id)
        stage = L10n.text("Озвучиваю…")
        player.setRate(Float(playbackSpeed.rawValue))
        try await player.play(file: audio)
        await releaseRecognitionIfRequested()
        try check(id)
    }
    /// Reuse complete translated audio; first manual playback can attach audio to its existing history entry.
    /// Original speech has a separate history entry and never replaces translated audio.
    public func readAloud(_ text: String, language: SpeechLanguage, mode: ConversationMode? = nil, archiveOriginal: Bool = false) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isBusy, unloading == nil, let files, !text.isEmpty else { return }
        if let mode { activeMode = mode }
        generation += 1; let id = generation
        isBusy = true; error = nil; isSpeaking = true; isSpeechPaused = false; isWaitingForSpeech = false
        let job = Task {
            var metric = PipelineBenchmark(source: language.opposite, inputKind: "replay", inputMode: "replay", audioSeconds: nil, thermalState: "unknown", memorySaving: memorySaving)
            let start = now
            var originalEntry: UUID?
            defer { player.stop(); isSpeaking = false; isSpeechPaused = false; isWaitingForSpeech = false; isBusy = false; stage = ""; active = nil }
            do {
                try TranslationPrompt.validate(text)
                // No archive write is due. Stream the already finalized file in its own workspace,
                // without loading the synthesizer or copying its audio into memory.
                if let cache = activeSpeechCache, let voice = files.voice(language), !(await recordsSpeech),
                   let audio = cache.playbackFile(text: text, language: language, original: archiveOriginal,
                                                  voice: voice, voiceModelID: files.voiceModelIDs[language]) {
                    try await playCompletedSpeech(audio, id: id)
                    return
                }
                try check(id)
                let identity: ArchivedSpeech?
                if archiveOriginal {
                    identity = archivedOriginalSpeech[activeMode].flatMap {
                        $0.text == text && $0.language == language && $0.voice == files.voice(language)
                            && $0.voiceModelID == files.voiceModelIDs[language] ? $0 : nil
                    }
                } else { identity = speechIdentity(text: text, language: language, files: files) }
                let cached = archiveOriginal ? archivedOriginalSpeech[activeMode] : archivedSpeech[activeMode]
                if let identity, cached == identity, let archive {
                    // A private copy survives retention/deletion and is removed after playback or cancellation.
                    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("KatSpeechReplay").appendingPathComponent(UUID().uuidString)
                    defer { try? FileManager.default.removeItem(at: directory) }
                    let audio = try? await archive.copyAudio(identity.historyID, into: directory)
                    try check(id)
                    if let audio {
                        try await playCompletedSpeech(audio, id: id)
                        return
                    }
                }
                try check(id)
                if archiveOriginal, let archive {
                    do { originalEntry = try await archive.saveOriginalSpeech(text: text, language: language) }
                    catch { archiveWarning = L10n.text("Озвучка не сохранена: ") + error.localizedDescription }
                    try check(id)
                }
                try await speak(text, target: language, id: id, files: files, metric: &metric, start: start,
                    historyID: archiveOriginal ? originalEntry : identity?.historyID, archiveOriginal: archiveOriginal)
            }
            catch {
                if let archive, let entry = originalEntry { await archive.abortAudio(entry) }
                if !(error is CancellationError), id == generation { self.error = error.localizedDescription }
            }
            await releaseRecognitionIfRequested()
        }
        active = job; await job.value
    }
    public func cancel() {
        // An online preview is never a completed turn and disappears on cancel.
        if currentFields.isProvisionalText {
            currentFields.partialTranslation = nil; currentFields.isOnlinePreview = false; currentFields.isLocalTextPreview = false
        }
        // Stopping speech or cancelling a correction leaves the completed turn available.
        if activeMode != .quick, alternateVoiceSource == nil { discardDirectionRetry() }
        translationProgress = nil
        isSpeechPaused = false
        generation += 1
        if isPreparingRecognition {
            recognitionSelection += 1; recognitionNeeded = false
            isPreparingRecognition = false
            refreshRecognitionReadiness()
        }
        if let preview = recordingPreview {
            preview.cancel()
            if let voiceBeforePreview {
                voiceFields = voiceBeforePreview
                self.voiceBeforePreview = nil
            }
            Task {
                await preview.waitForIdle()
                if recordingPreview === preview { recordingPreview = nil; isRecordingPreview = false; isBusy = false; stage = "" }
            }
        }
        voicePreparation?.cancel()
        active?.cancel(); nextSpeech?.cancel(); player.stop(); asr.cancel(); translator.cancel(); speech.cancel()
        if isBusy { stage = L10n.text("Останавливаю…") }
    }
    /// Clear both fields of one tab without touching the other tab, history or loaded models.
    public func clearFields(in mode: ConversationMode) {
        if mode == .voice { discardDirectionRetry() }
        if activeMode == mode { cancel() }
        archivedSpeech[mode] = nil; archivedOriginalSpeech[mode] = nil
        switch mode {
        case .voice: voiceFields = ConversationFields(); voiceSpeechShareCache.clear(); voiceRecording.clear(); hasOriginalRecording = false
        case .text: textFields = ConversationFields(); textSpeechShareCache.clear()
        case .quick: quickFields = ConversationFields()
        }
    }
    /// Reclaim an inactive recognizer alongside a large translator without cancelling the turn.
    /// A busy backend is released only at the next safe pipeline boundary.
    public func relieveMemoryPressure() async -> Bool {
        voicePreparation?.cancel()
        if recognitionReleasePending { return true }
        guard unloading == nil, !isRecordingPreview,
              files?.translationModel.defersRecognitionLoading == true, asrLoaded else { return false }
        recognitionReleasePending = true
        if !isBusy {
            isBusy = true
            defer { isBusy = false }
            await releaseRecognitionIfRequested()
        }
        return true
    }
    private func releaseRecognitionIfRequested() async {
        guard recognitionReleasePending, unloading == nil else { return }
        // Keep isBusy and the request set across the await so another turn or warning
        // cannot race model teardown. Index and synthesized/shared audio stay intact.
        if asrLoaded {
            await asr.unload()
            asrLoaded = false; loadedASRURL = nil
        }
        recognitionReleasePending = false
    }

    public func unload() async {
        discardDirectionRetry()
        recognitionReleasePending = false
        if let unloading { await unloading.value; return }
        cancel(); isReady = false
        let work = active, preview = recordingPreview
        let job = Task {
            await preview?.waitForIdle()
            await work?.value
            await drainVoicePreparation()
            isBusy = true; stage = L10n.text("Освобождаю память…")
            await asr.unload(); await translator.unload(); await speech.unload()
            asrLoaded = false; loadedASRURL = nil; mtLoaded = false; voiceLoaded = nil; isBusy = false; stage = ""; unloading = nil
        }
        unloading = job; await job.value
    }
}


public extension ConversationPipeline {
    func finishRecordingTelemetry(footprint: UInt64, resident: UInt64, thermal: String) {
        guard !samples.isEmpty else { return }
        samples[samples.count - 1].peakFootprintBytes = footprint
        samples[samples.count - 1].peakResidentBytes = resident
        samples[samples.count - 1].endThermalState = thermal
    }
    private func permitsUltraPreviewOverlap(_ files: PipelineFiles, source: SpeechLanguage?) -> Bool {
        experimentalUltraPreviewOverlap && !memorySaving && files.translationModel == .index2B &&
            files.translationResolver == nil && files.recognitionPreference == .ultra &&
            source != nil && RecognitionCatalog.prefersUltra(source) &&
            (try? files.recognitionURL(for: source))?.lastPathComponent == RecognitionCatalog.ultraID
    }
    func recordingPreviewUnavailable(source: SpeechLanguage?, desktopSegments: Bool = false) -> String? {
        if preparedForOnlineVoice { return "online" }
        guard let files, !files.recognitionPreference.experimentalPsy2,
              [.index9B, .qwen9B].contains(files.translationModel) || (desktopSegments && files.translationModel == .voxNexus)
              || permitsUltraPreviewOverlap(files, source: source) else { return "model" }
        if memorySaving { return "memory-saving" }
        if let source, source.whisperCode == nil { return "recognizer" }
        return nil
    }
    func beginRecordingPreview(source: SpeechLanguage?, target: SpeechLanguage, speakResult: Bool,
                               snapshot: @escaping RecordingPreviewCoordinator.Snapshot,
                               trace: @escaping @MainActor (String) -> Void = { _ in },
                               resultMode: ConversationMode = .voice, desktopSegments: Bool = false,
                               pair: LanguagePair? = nil) -> Bool {
        guard resultMode == .voice || (desktopSegments && resultMode == .quick),
              pair == nil || (desktopSegments && source == nil),
              isReady, !isBusy, unloading == nil,
              recordingPreviewUnavailable(source: source, desktopSegments: desktopSegments) == nil, let files else { return false }
        let whisper = (try? files.recognitionURL(for: source))?.lastPathComponent == ModelDescriptor.turbo.id + ".bin"
        generation += 1; let id = generation
        voiceBeforePreview = desktopSegments && resultMode == .voice ? voiceFields : nil
        isBusy = true; isRecordingPreview = true; activeMode = resultMode
        currentFields = ConversationFields() // Capture is already active; do not deactivate its audio session.
        let prepareAudio: (@MainActor (String, SpeechLanguage) async throws -> RecordingPreviewSpeech?)?
        if speakResult && !desktopSegments { prepareAudio = { [weak self] text, target in
                guard let self, let voice = files.voice(target) else { return nil }
                try await self.ensureVoice(target, directory: voice, id: id)
                let producer = try SpeechPreparation(text: text, speech: self.speech)
                guard let part = try await producer.next() else { return nil }
                try self.check(id)
                return RecordingPreviewSpeech(text: part.text, pcm: part.pcm, seconds: part.synthesisSeconds)
            } } else { prepareAudio = nil }
        recordingPreview = RecordingPreviewCoordinator(source: source, target: target, snapshot: snapshot,
            recognize: { [weak self] audio, language in
                guard let self else { throw CancellationError() }
                try self.check(id)
                let recognitionURL = try files.recognitionURL(for: language)
                if self.asrLoaded, self.loadedASRURL != recognitionURL { await self.asr.unload(); self.asrLoaded = false }
                try self.check(id)
                if !self.asrLoaded { try await self.asr.load(modelURL: recognitionURL); self.asrLoaded = true; self.loadedASRURL = recognitionURL }
                try self.check(id)
                return try await self.asr.transcribe(audio, language: language)
            }, translate: { [weak self] text, source, target in
                guard let self else { throw CancellationError() }
                try self.check(id)
                if source == target { return TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1) }
                let resolved = try await self.resolveTranslation(self.files ?? files, source: source, target: target, generation: id)
                if !self.mtLoaded { try await self.translator.load(modelURL: resolved.localTranslation(), model: resolved.translationModel); self.mtLoaded = true }
                try self.check(id)
                let result = try await self.translator.translate(text: text, source: source, target: target)
                try self.check(id)
                return result
            }, prepareSpeech: prepareAudio, publish: { [weak self] result in
                guard let self, self.generation == id, self.activeMode == resultMode else { return }
                var fields = self.currentFields
                fields.sourceText = result.sourceText
                fields.translatedText = result.translatedText
                fields.resolvedSource = result.source
                fields.resolvedTarget = result.target
                self.currentFields = fields
            }, trace: trace, allowIndependentOverlap: !desktopSegments && permitsUltraPreviewOverlap(files, source: source),
            segmentMinimum: desktopSegments ? (whisper ? 12 : 6) : nil, pair: pair)
        return true
    }
    func offerRecordingBoundary(_ end: Int, endsInSilence: Bool = true) { recordingPreview?.offer(end: end, endsInSilence: endsInSilence) }
    func suspendRecordingPreview(reason: String) { recordingPreview?.suspend(reason: reason) }
    func runRecording(audio: CapturedAudio, speechEnd: Int, source: SpeechLanguage?, target: SpeechLanguage,
                      speakResult: Bool, inputMode: String, thermal: String, stoppedAt: Double,
                      requestedPreview: Bool, fallbackReason: String?, verifyPreview: Bool = false,
                      microphone: MicrophoneTranslation? = nil, pair: LanguagePair? = nil, adaptiveRecognition: AdaptiveASREngine? = nil,
                      resultMode: ConversationMode = .voice) async {
        guard recordingPreview == nil || activeMode == resultMode else { return }
        let id = generation
        if let microphone, !microphone.isCurrent || recordingPreview != nil {
            if recordingPreview != nil { cancel() }
            return
        }
        let preview = recordingPreview
        let prepared = await preview?.finish(end: verifyPreview ? nil : audio.samples.count, speechEnd: speechEnd)
        guard id == generation else { return }
        if Task.isCancelled {
            if preview != nil { cancel() }
            return
        }
        if preview != nil {
            recordingPreview = nil
            voiceBeforePreview = nil
            isRecordingPreview = false
            isBusy = false
        }
        let committed = (prepared?.blocks ?? 0) > 0 ? min(audio.samples.count, prepared?.committedSamples ?? 0) : 0
        // No tail ASR on the silence that follows the final committed phrase.
        let tail = committed > 0 && speechEnd <= committed ? [] : Array(audio.samples.dropFirst(committed))
        let verifying = verifyPreview && (prepared?.blocks ?? 0) > 0
        await run(audio: verifying ? audio : CapturedAudio(samples: tail), source: source, target: target, speakResult: speakResult,
                  inputMode: inputMode, thermal: thermal, preview: prepared, stoppedAt: stoppedAt,
                  recordedSeconds: audio.durationSeconds, processingMode: preview == nil ? (requestedPreview ? "preview-fallback" : "after-stop") : (verifying ? "during-recording-verified" : "during-recording"),
                  fallbackReason: fallbackReason, verifyPreview: verifying, resultMode: resultMode, originalRecording: audio, microphone: microphone, pair: pair, adaptiveRecognition: preview == nil ? adaptiveRecognition : nil)
    }
}

/// Speaks finished sentences of a translation that is still being generated, in order.
/// The translation text is unchanged; only the moment speech starts moves earlier.
@MainActor final class StreamedSpeechStart {
    private(set) var startedAt: Double?
    private(set) var spokenText = ""
    private var pcm: [Float] = []
    private var sampleRate = 0
    private var synthesisSeconds = 0.0
    private struct Sentence: Sendable {
        let text: String
        // Exact source prefix, including whitespace between sentences. This is
        // also the boundary from which the final, unspoken remainder is taken.
        let prefix: String
    }
    private var chunks: [Sentence] = []
    private var claimed = 0
    private var claimedPrefix = ""
    private var closed = false
    private var invalidated = false
    private var waiting: CheckedContinuation<Void, Never>?
    private var worker: Task<Void, Never>?
    var started: Bool { worker != nil }
    var speech: RecordingPreviewSpeech? {
        spokenText.isEmpty ? nil : RecordingPreviewSpeech(text: spokenText, pcm: SpeechPCM(samples: pcm, sampleRate: sampleRate), seconds: synthesisSeconds)
    }
    /// Finished sentences of `text` (each followed by more text), grouped to at least 12 characters.
    nonisolated private static func sentences(in text: String, from offset: Int = 0) -> (chunks: [Sentence], end: Int) {
        let characters = Array(text)
        var chunks: [Sentence] = [], start = offset, end = offset
        guard offset < characters.count else { return ([], offset) }
        for index in offset..<max(offset, characters.count - 1) where ".!?…".contains(characters[index]) && characters[index + 1].isWhitespace {
            let candidate = String(characters[start...index]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.count > 180 { break }
            if candidate.count >= 12 {
                chunks.append(Sentence(text: candidate, prefix: String(characters[...index])))
                start = index + 1; end = index + 1
            }
        }
        return (chunks, end)
    }
    nonisolated static func firstSentence(of text: String) -> String? { sentences(in: text).chunks.first?.text }
    func offer(_ partial: String, prepare: @escaping @MainActor (String) async throws -> RecordingPreviewSpeech?,
               play: @escaping @MainActor (RecordingPreviewSpeech) -> Task<Void, Error>) {
        guard !closed else { return }
        // A retry may replace the generated prefix. Never apply old offsets to
        // different text; the final authoritative result handles that fallback.
        guard partial.hasPrefix(claimedPrefix) else { invalidated = true; close(); chunks.removeAll(); return }
        let found = Self.sentences(in: partial, from: claimed)
        guard !found.chunks.isEmpty else { return }
        claimed = found.end; claimedPrefix = found.chunks.last!.prefix; chunks += found.chunks
        if let waiting { self.waiting = nil; waiting.resume() }
        if worker == nil { worker = Task { [weak self] in await self?.run(prepare: prepare, play: play) } }
    }
    private func next() async -> Sentence? {
        while chunks.isEmpty && !closed { await withCheckedContinuation { waiting = $0 } }
        return chunks.isEmpty ? nil : chunks.removeFirst()
    }
    private func run(prepare: @escaping @MainActor (String) async throws -> RecordingPreviewSpeech?,
                     play: @escaping @MainActor (RecordingPreviewSpeech) -> Task<Void, Error>) async {
        var playing: Task<Void, Error>?
        // The next sentence is synthesized while the previous one plays.
        while let chunk = await next(), !Task.isCancelled {
            guard let prepared = try? await prepare(chunk.text), !Task.isCancelled, !invalidated else { break }
            if let playing { guard (try? await playing.value) != nil else { return } }
            guard !Task.isCancelled, !invalidated else { break }
            guard sampleRate == 0 || sampleRate == prepared.pcm.sampleRate else { break }
            if startedAt == nil { startedAt = ProcessInfo.processInfo.systemUptime }
            sampleRate = prepared.pcm.sampleRate; pcm += prepared.pcm.samples; synthesisSeconds += prepared.seconds
            spokenText = chunk.prefix
            playing = play(prepared)
        }
        _ = try? await playing?.value
    }
    /// Stops taking new sentences and waits until the queued ones have been spoken.
    func finish() async {
        close()
        await worker?.value
    }
    private func close() { closed = true; waiting?.resume(); waiting = nil }
    func cancel() { close(); worker?.cancel() }
}
