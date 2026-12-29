import XCTest
import AVFoundation
@testable import OfflineCore
private actor Calls {
    var items: [String] = []
    func add(_ value: String) { items.append(value) }
    func reset() { items = [] }
}
private actor TestASR: ASRBackend {
    var continuation: CheckedContinuation<Void, Never>?
    var delayed = false
    var sampleCounts: [Int] = []
    func delay() { delayed = true }
    var waiting: Bool { continuation != nil }
    func resolve() { continuation?.resume(); continuation = nil }
    var text = "Не добавляйте сахар"
    func setText(_ value: String) { text = value }
    var detected: SpeechLanguage = .russian
    var detectionError = false
    func detect(_ language: SpeechLanguage) { detected = language }
    func failDetection() { detectionError = true }
    let calls: Calls
    init(_ calls: Calls) { self.calls = calls }
    var loadedURLs: [URL] = []
    private var adaptiveTexts: [AdaptiveASREngine: String] = [:]
    func configureAdaptive(tiny: String, whisper: String) {
        adaptiveTexts = [.tinyEast: tiny, .whisper: whisper]
    }
    var loadingContinuation: CheckedContinuation<Void, Never>?
    var delayLoading = false, failLoading = false
    var loading: Bool { loadingContinuation != nil }
    func configureLoad(delay: Bool = false, fail: Bool = false) { delayLoading = delay; failLoading = fail }
    func resolveLoad() { loadingContinuation?.resume(); loadingContinuation = nil; delayLoading = false }
    func load(modelURL: URL) async throws {
        loadedURLs.append(modelURL); await calls.add("loadASR")
        if delayLoading { await withCheckedContinuation { loadingContinuation = $0 } }
        if failLoading { throw PipelineError.modelLoad }
    }
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        await calls.add(language == nil ? "ASR:auto" : "ASR")
        sampleCounts.append(audio.samples.count)
        if delayed { await withCheckedContinuation { continuation = $0 } }
        if detectionError { throw PipelineError.inference }
        if let url = loadedURLs.last, let engine = AdaptiveASREngine.allCases.first(where: { $0.matches(url) }),
           let adaptive = adaptiveTexts[engine] {
            return ASRResult(text: adaptive, language: language ?? detected, processingSeconds: 0.1, engineID: engine.modelID)
        }
        return ASRResult(text: text, language: language ?? detected, processingSeconds: 0.1)
    }
    nonisolated func cancel() {}
    func unload() async { await calls.add("unloadASR") }
}
private actor TestMT: TranslationBackend {
    var partialCallback: (@Sendable (String) -> Void)?
    func emitPartial(_ text: String) { partialCallback?(text) }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        partialCallback = partial
        return try await translate(text: text, source: source, target: target, progress: progress)
    }
    var readyInputs: [[String]] = []
    func translateReady(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                        progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                        completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult {
        readyInputs.append(texts)
        return try await translateReadySequentially(texts: texts, source: source, target: target, progress: progress, completed: completed)
    }
    var translatedInputs: [String] = []
    var progressCallback: (@Sendable (TranslationProgress) -> Void)?
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        progressCallback = progress
        return try await translate(text: text, source: source, target: target)
    }
    func emitProgress(_ value: TranslationProgress) { progressCallback?(value) }
    var directions: [String] = []
    var loadedModels: [TranslationModel] = []
    private var failNextLoad = false
    func rejectNextLoad() { failNextLoad = true }
    var customText: String?
    func setText(_ text: String) { customText = text }
    let calls: Calls
    var delayed = false
    var continuation: CheckedContinuation<TranslationResult, Error>?
    var delayLoading = false
    var loadingContinuation: CheckedContinuation<Void, Never>?
    var loading: Bool { loadingContinuation != nil }
    func delayLoad() { delayLoading = true }
    func resolveLoad() { loadingContinuation?.resume(); loadingContinuation = nil; delayLoading = false }
    init(_ calls: Calls) { self.calls = calls }
    func load(modelURL: URL) async throws {
        await calls.add("loadMT")
        if failNextLoad { failNextLoad = false; throw PipelineError.modelLoad }
        if delayLoading { await withCheckedContinuation { loadingContinuation = $0 } }
    }
    func load(modelURL: URL, model: TranslationModel) async throws { loadedModels.append(model); try await load(modelURL: modelURL) }
    func delay() { delayed = true }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        translatedInputs.append(text)
        directions.append(source.rawValue + "-" + target.rawValue)
        await calls.add("MT"); if delayed { return try await withCheckedThrowingContinuation { continuation = $0 } }
        if let customText { return TranslationResult(text: customText, firstTokenSeconds: 0.1, processingSeconds: 0.2, fragments: 1) }
        return Self.result
    }
    static var result: TranslationResult { TranslationResult(text: "Do not add sugar", firstTokenSeconds: 0.1, processingSeconds: 0.2, fragments: 1) }
    func resolve() { continuation?.resume(returning: Self.result); continuation = nil }
    var waiting: Bool { continuation != nil }
    nonisolated func cancel() {}
    func unload() async { await calls.add("unloadMT") }
}
private actor TestTTS: SpeechSynthesisBackend {
    var texts: [String] = []
    var delaySecond = false
    var delayFirst = false
    func enableFirstDelay() { delayFirst = true }
    var delayed: CheckedContinuation<SpeechPCM, Error>?
    func enableDelay() { delaySecond = true }
    var waiting: Bool { delayed != nil }
    func resolveDelayed() { delayed?.resume(returning: SpeechPCM(samples: [0.2], sampleRate: 22050)); delayed = nil }
    var second: XCTestExpectation?
    func expectSecond(_ value: XCTestExpectation) { second = value }
    private var loadStarted: XCTestExpectation?
    private var loadGate: CheckedContinuation<Void, Never>?
    func pauseNextLoad(_ started: XCTestExpectation) { loadStarted = started }
    func completeLoad() { loadGate?.resume(); loadGate = nil }
    var failingLanguage: SpeechLanguage?
    func fail(_ language: SpeechLanguage?) { failingLanguage = language }
    let calls: Calls
    init(_ calls: Calls) { self.calls = calls }
    func load(directory: URL, language: SpeechLanguage) async throws {
        await calls.add("loadTTS:" + language.rawValue)
        if let started = loadStarted {
            loadStarted = nil
            await withCheckedContinuation { loadGate = $0; started.fulfill() }
        }
        if language == failingLanguage { throw PipelineError.modelLoad }
    }
    func synthesize(text: String) async throws -> SpeechPCM {
        texts.append(text); if texts.count == 2 { second?.fulfill() }
        await calls.add("TTS:" + text)
        if (delaySecond && texts.count == 2) || (delayFirst && texts.count == 1) { return try await withCheckedThrowingContinuation { delayed = $0 } }
        return SpeechPCM(samples: [0.1], sampleRate: 22050)
    }
    nonisolated func cancel() {}
    func unload() async { await calls.add("unloadTTS") }
}
private actor BlockingPreviewArchive: TranslationArchive {
    func saveOriginalRecording(_ audio: URL, text: String, language: SpeechLanguage) -> UUID? { nil }
    func saveOriginalSpeech(text: String, language: SpeechLanguage) -> UUID? { nil }
    let id = UUID()
    var shouldBlock = false
    var continuation: CheckedContinuation<Void, Never>?
    var aborted = false
    var waiting: Bool { continuation != nil }
    func block() { shouldBlock = true }
    func save(original: String, translation: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> UUID? { id }
    func appendAudio(_ pcm: SpeechPCM, to id: UUID) async throws {
        if shouldBlock { await withCheckedContinuation { continuation = $0 } }
    }
    func release() { continuation?.resume(); continuation = nil }
    func finishAudio(_ id: UUID) async throws {}
    func abortAudio(_ id: UUID) async { aborted = true }
    func copyAudio(_ id: UUID, into directory: URL) async throws -> URL { throw HistoryError.missing }
}
@MainActor private final class TestPlayer: SpeechPlayback {
    let calls: Calls
    init(_ calls: Calls) { self.calls = calls }
    func play(_ pcm: SpeechPCM) async throws { await calls.add("play") }
    func play(file: URL) async throws {
        let audio = try AVAudioFile(forReading: file)
        XCTAssertGreaterThan(audio.length, 0)
        await calls.add("playFile")
    }
    func stop() {}
    func pause() {}
    func resume() {}
    func setRate(_ rate: Float) {}
}
@MainActor private final class BlockingPlayer: SpeechPlayback {
    var continuation: CheckedContinuation<Void, Error>?
    var count = 0
    var pauses = 0, resumes = 0
    var rate: Float = 1
    var lastFile: URL?
    func play(file: URL) async throws {
        lastFile = file
        count = 0
        try await play(SpeechPCM(samples: [0.1], sampleRate: 22050))
    }
    func pause() { pauses += 1 }
    func resume() { resumes += 1 }
    func setRate(_ rate: Float) { self.rate = rate }
    func play(_ pcm: SpeechPCM) async throws {
        count += 1
        if count == 1 { try await withCheckedThrowingContinuation { continuation = $0 } }
    }
    func release() { let c = continuation; continuation = nil; c?.resume() }
    func stop() { let c = continuation; continuation = nil; c?.resume(throwing: CancellationError()) }
}
/// Emits a partial translation, then finishes only after the first sentence has been synthesized.
private actor StreamingMT: TranslationBackend {
    let calls: Calls
    let full: String, partialText: String, spokenBeforeFinish: Int
    init(_ calls: Calls, full: String, partial: String = "First sentence is ready. Second", spokenBeforeFinish: Int = 1) {
        self.calls = calls; self.full = full; partialText = partial; self.spokenBeforeFinish = spokenBeforeFinish
    }
    func load(modelURL: URL) async throws {}
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        TranslationResult(text: full, firstTokenSeconds: 0.1, processingSeconds: 0.2, fragments: 1)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        partial(partialText)
        for _ in 0..<200 where await calls.items.filter({ $0.hasPrefix("TTS:") }).count < spokenBeforeFinish { try await Task.sleep(nanoseconds: 5_000_000) }
        await calls.add("MT-done")
        return TranslationResult(text: full, firstTokenSeconds: 0.1, processingSeconds: 0.2, fragments: 1)
    }
    nonisolated func cancel() {}
    func unload() async {}
}
@MainActor final class ConversationPipelineTests: XCTestCase {
    func testAdaptiveShortLocalRouteAndOneVisibleFallback() async {
        let calls = Calls(), asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let tiny = URL(fileURLWithPath: "/models/" + TinyASRPack.east.id, isDirectory: true)
        let whisper = URL(fileURLWithPath: "/models/" + ModelDescriptor.turbo.id + ".bin")
        let files = PipelineFiles(asr: whisper, translation: URL(fileURLWithPath: "/mt"), voices: [:],
                                  recognitionPreference: .tinyASR, compactASR: [TinyASRPack.east.id: tiny])
        let audio = CapturedAudio(samples: Array(repeating: 0.1, count: 16000))
        await pipeline.prepare(files, memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        await asr.configureAdaptive(tiny: "Не добавляйте сахар", whisper: "Не добавляйте сахар")
        await pipeline.run(audio: audio, source: .russian, target: .english, speakResult: false,
                           inputMode: "audio-file", thermal: "nominal", adaptiveRecognition: .whisper)
        XCTAssertEqual(pipeline.samples.last?.recognitionModelID, ModelDescriptor.turbo.id)
        XCTAssertEqual(pipeline.sourceText, "Не добавляйте сахар")
        let long = CapturedAudio(samples: Array(repeating: 0.1, count: 31 * 16000))
        await pipeline.run(audio: long, source: .russian, target: .english, speakResult: false,
                           inputMode: "audio-file", thermal: "nominal", adaptiveRecognition: .whisper)
        XCTAssertEqual(pipeline.samples.last?.recognitionModelID, TinyASRPack.east.id)
        // Explicit/manual request carries no adaptive hint.
        await pipeline.run(audio: audio, source: .russian, target: .english, speakResult: false,
                           inputMode: "audio-file", thermal: "nominal")
        XCTAssertEqual(pipeline.samples.last?.recognitionModelID, TinyASRPack.east.id)
        await asr.configureAdaptive(tiny: "Не добавляйте сахар", whisper: "<unk>")
        await pipeline.run(audio: audio, source: .russian, target: .english, speakResult: false,
                           inputMode: "audio-file", thermal: "nominal", adaptiveRecognition: .whisper)
        XCTAssertEqual(pipeline.samples.last?.recognitionModelID, TinyASRPack.east.id)
        XCTAssertEqual(pipeline.samples.last?.fallbackReason, "adaptive-recognition-fallback")
        XCTAssertEqual(pipeline.sourceText, "Не добавляйте сахар")
        XCTAssertTrue(pipeline.speechNotice?.contains(L10n.text("Авто: использована резервная модель распознавания.")) == true)
        let urls = await asr.loadedURLs
        XCTAssertEqual(Array(urls.suffix(2)), [whisper, tiny])
    }

    func testVoicePreparationLoadsRecognitionBeforeReadyAndTextKeepsTranslation() async {
        let calls = Calls(), asr = TestASR(Calls())
        await asr.configureLoad(delay: true)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let work = Task { await pipeline.prepare(files, memorySaving: false, resultMode: .voice) }
        while !(await asr.loading) { await Task.yield() }
        XCTAssertFalse(pipeline.isReady); XCTAssertFalse(pipeline.isRecognitionReady)
        await asr.resolveLoad(); await work.value
        XCTAssertTrue(pipeline.isReady); XCTAssertTrue(pipeline.isRecognitionReady)
        await pipeline.setRecognitionNeeded(false)
        XCTAssertTrue(pipeline.isReady); XCTAssertFalse(pipeline.isRecognitionReady)
        let mtCalls = await calls.items
        XCTAssertEqual(mtCalls, ["loadMT"])
        await pipeline.setRecognitionNeeded(true, source: .russian)
        XCTAssertTrue(pipeline.isRecognitionReady)
        let asrCalls = await asr.calls.items
        XCTAssertEqual(asrCalls, ["loadASR", "unloadASR", "loadASR"])
    }

    func testTextPreparationNeverLoadsRecognitionEvenWithSmallModel() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: nil, translation: files.translation, voices: [:], translationModel: .index2B), memorySaving: false, resultMode: .text)
        XCTAssertTrue(pipeline.isReady); XCTAssertFalse(pipeline.isRecognitionReady)
        let events = await calls.items
        XCTAssertEqual(events, ["loadMT"])
    }

    func testLeavingVoiceDuringInitialTranslationLoadDoesNotAllocateRecognition() async {
        let calls = Calls(), mt = TestMT(Calls())
        await mt.delayLoad()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let prepare = Task { await pipeline.prepare(files, memorySaving: false, resultMode: .voice) }
        while !(await mt.loading) { await Task.yield() }
        let selectedText = expectation(description: "Text selected during MT load")
        let text = Task {
            selectedText.fulfill()
            await pipeline.setRecognitionNeeded(false)
        }
        await fulfillment(of: [selectedText], timeout: 1)
        await mt.resolveLoad(); await prepare.value; await text.value
        XCTAssertTrue(pipeline.isReady); XCTAssertFalse(pipeline.isRecognitionReady)
        let events = await calls.items
        XCTAssertEqual(events, [], "Leaving Voice before recognition starts must avoid allocating it")
    }

    func testLatestTabSelectionWaitsForLoadingBeforeReleaseAndReturn() async {
        let calls = Calls(), asr = TestASR(Calls())
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false, resultMode: .text)
        await asr.configureLoad(delay: true)
        let voice = Task { await pipeline.setRecognitionNeeded(true, source: .russian) }
        while !(await asr.loading) { await Task.yield() }
        let text = Task { await pipeline.setRecognitionNeeded(false) }
        await Task.yield()
        XCTAssertFalse(pipeline.isRecognitionReady)
        let before = await asr.calls.items
        XCTAssertEqual(before, ["loadASR"], "Never free a loading context")
        await asr.resolveLoad(); await voice.value; await text.value
        XCTAssertFalse(pipeline.isRecognitionReady); XCTAssertFalse(pipeline.isBusy)
        await pipeline.setRecognitionNeeded(true, source: .english)
        XCTAssertTrue(pipeline.isRecognitionReady)
        let after = await asr.calls.items
        XCTAssertEqual(after, ["loadASR", "unloadASR", "loadASR"])
    }

    func testRecognitionLoadFailureLeavesTextReadyAndCanRetry() async {
        let calls = Calls(), asr = TestASR(Calls())
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false, resultMode: .text)
        await asr.configureLoad(fail: true)
        await pipeline.setRecognitionNeeded(true, source: .russian)
        XCTAssertTrue(pipeline.isReady); XCTAssertFalse(pipeline.isRecognitionReady)
        XCTAssertNotNil(pipeline.recognitionPreparationError)
        await asr.configureLoad()
        await pipeline.setRecognitionNeeded(true, source: .russian)
        XCTAssertTrue(pipeline.isRecognitionReady); XCTAssertNil(pipeline.recognitionPreparationError)
    }

    func testMemorySavingVoicePreparesRecognitionAgainAfterTurn() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: true, resultMode: .voice)
        XCTAssertTrue(pipeline.isRecognitionReady)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english, speakResult: false, inputMode: "toggle", thermal: "nominal")
        XCTAssertFalse(pipeline.isRecognitionReady)
        await pipeline.setRecognitionNeeded(true, source: .russian)
        XCTAssertTrue(pipeline.isRecognitionReady)
        let events = await calls.items
        XCTAssertEqual(events.filter { $0 == "loadASR" }.count, 2)
    }

    func testLeavingVoiceWaitsForActiveRecognitionAndPreservesResult() async {
        let calls = Calls(), asr = TestASR(Calls())
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false, resultMode: .voice)
        await asr.delay()
        let run = Task { await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english, speakResult: false, inputMode: "toggle", thermal: "nominal") }
        while !(await asr.waiting) { await Task.yield() }
        let leave = Task { await pipeline.setRecognitionNeeded(false) }
        await Task.yield()
        let before = await asr.calls.items
        XCTAssertFalse(before.contains("unloadASR"))
        await asr.resolve(); await run.value; await leave.value
        XCTAssertFalse(pipeline.isRecognitionReady); XCTAssertTrue(pipeline.isReady)
        XCTAssertEqual(pipeline.voiceFields.translatedText, "Do not add sugar")
        let after = await asr.calls.items
        XCTAssertEqual(after.last, "unloadASR")
        let mtCalls = await calls.items
        XCTAssertFalse(mtCalls.contains("unloadMT")); XCTAssertFalse(mtCalls.contains("unloadTTS"))
    }

    func testRapidVoiceTextVoiceKeepsOnlyLatestRecognitionSelection() async {
        let calls = Calls(), asr = TestASR(Calls())
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false, resultMode: .text)
        await asr.configureLoad(delay: true)
        let first = Task { await pipeline.setRecognitionNeeded(true, source: .russian) }
        while !(await asr.loading) { await Task.yield() }
        let text = Task { await pipeline.setRecognitionNeeded(false) }
        await Task.yield()
        let last = Task { await pipeline.setRecognitionNeeded(true, source: .english) }
        await Task.yield()
        await asr.resolveLoad(); await first.value; await text.value; await last.value
        XCTAssertTrue(pipeline.isRecognitionReady)
        XCTAssertFalse(pipeline.isPreparingRecognition)
        let events = await asr.calls.items
        XCTAssertEqual(events, ["loadASR"], "Stale Text request must not free the latest Voice context")
    }

    func testFailedInitialVoicePreparationDoesNotExposeMicrophone() async {
        let calls = Calls(), asr = TestASR(Calls())
        await asr.configureLoad(fail: true)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false, resultMode: .voice)
        XCTAssertFalse(pipeline.isReady); XCTAssertFalse(pipeline.isRecognitionReady)
        XCTAssertNotNil(pipeline.voiceFields.error)
        await asr.configureLoad()
        await pipeline.prepare(files, memorySaving: false, resultMode: .voice)
        XCTAssertTrue(pipeline.isReady); XCTAssertTrue(pipeline.isRecognitionReady)
    }

    func testExplicitVoicePreparationUsesSelectedRecognizerForEveryRoute() async throws {
        let whisper = URL(fileURLWithPath: "/" + ModelDescriptor.turbo.id + ".bin")
        let ultra = URL(fileURLWithPath: "/" + RecognitionCatalog.ultraID)
        let omni = URL(fileURLWithPath: "/omnilingual")
        let nonWhisper = try XCTUnwrap(SpeechLanguage.allCases.first { $0.whisperCode == nil && RecognitionCatalog.omnilingualCodes[$0.rawValue] != nil })
        for (preference, language, expected) in [(RecognitionPreference.whisper, SpeechLanguage.russian, whisper), (.ultra, .english, ultra), (.automatic, nonWhisper, omni)] {
            let calls = Calls(), asr = TestASR(Calls())
            let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
            let selected = PipelineFiles(asr: whisper, translation: files.translation, voices: [:], translationModel: .index9B, omnilingual: omni, ultra: ultra, recognitionPreference: preference)
            await pipeline.prepare(selected, memorySaving: true, recognitionLanguage: language, resultMode: .voice)
            XCTAssertTrue(pipeline.recognitionIsReady(for: language, preference: preference))
            let urls = await asr.loadedURLs
            XCTAssertEqual(urls, [expected])
            let events = await calls.items
            XCTAssertTrue(events.isEmpty, "Memory saving must not load translation alongside prepared ASR")
        }
    }

    func testVoicePreparationLoadsLargeTranslationBeforeRecognition() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false, resultMode: .voice)
        let events = await calls.items
        XCTAssertEqual(events, ["loadMT", "loadASR"])
    }

    func testCancelledRecognitionPreparationCannotExposeLateLoadedMicrophone() async {
        let calls = Calls()
        let asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false, resultMode: .text)
        await asr.configureLoad(delay: true)
        let warm = Task { await pipeline.setRecognitionNeeded(true, source: .russian) }
        while !(await asr.loading) { await Task.yield() }
        let text = Task { await pipeline.setRecognitionNeeded(false) }
        while pipeline.isRecognitionReady { await Task.yield() }
        await Task.yield()
        pipeline.cancel()
        await asr.resolveLoad(); await warm.value; await text.value
        XCTAssertFalse(pipeline.isRecognitionReady); XCTAssertFalse(pipeline.isPreparingRecognition)
        let events = await calls.items
        XCTAssertEqual(events, ["loadMT", "loadASR", "unloadASR"])
        await pipeline.setRecognitionNeeded(true, source: .russian)
        XCTAssertTrue(pipeline.isRecognitionReady)
    }

    func testAudioProcessedWhileTextSelectedReleasesRecognitionAtCompletion() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false, resultMode: .text)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english, speakResult: false, inputMode: "file", thermal: "nominal")
        let events = await calls.items
        XCTAssertEqual(events, ["loadMT", "loadASR", "ASR", "MT", "unloadASR"])
        XCTAssertFalse(pipeline.isRecognitionReady); XCTAssertTrue(pipeline.isReady)
    }

    func testMemoryPressureInvalidatesMicrophoneWithoutReloadingRecognition() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false, resultMode: .voice)
        await calls.reset()
        let handled = await pipeline.relieveMemoryPressure()
        XCTAssertTrue(handled); XCTAssertTrue(pipeline.isReady)
        XCTAssertFalse(pipeline.isRecognitionReady); XCTAssertFalse(pipeline.isPreparingRecognition)
        let events = await calls.items
        XCTAssertEqual(events, ["unloadASR"])
    }
    #if os(macOS)
    func testIndexTextOverlapsPiperLoadWithoutSpeakingUnfinishedText() async throws {
        for thermal in ["nominal", "serious"] {
            let calls = Calls(), mt = TestMT(calls), tts = TestTTS(calls)
            let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: TestPlayer(calls))
            let files = PipelineFiles(asr: nil, translation: URL(fileURLWithPath: "/index"),
                voices: [.english: URL(fileURLWithPath: "/voices/vits-piper-en_US-lessac-medium")],
                translationModel: .index9B)
            await pipeline.prepare(files, memorySaving: false, resultMode: .text)
            await mt.delay()
            let run = Task {
                await pipeline.run(audio: nil, text: "Не добавляйте сахар", source: .russian, target: .english,
                    speakResult: true, inputMode: "text", thermal: thermal, resultMode: .text)
            }
            for _ in 0..<400 {
                let ready = await mt.waiting
                let warm = await calls.items.contains("loadTTS:en")
                if ready && (thermal == "serious" || warm) { break }
                try await Task.sleep(for: .milliseconds(5))
            }
            let waiting = await mt.waiting
            let before = await calls.items
            XCTAssertTrue(waiting)
            XCTAssertEqual(before.contains("loadTTS:en"), thermal == "nominal")
            XCTAssertFalse(before.contains(where: { $0.hasPrefix("TTS:") }))
            await mt.resolve()
            await run.value
            let after = await calls.items
            XCTAssertEqual(after.filter { $0 == "loadTTS:en" }.count, 1)
            XCTAssertEqual(after.filter { $0.hasPrefix("TTS:") }, ["TTS:" + TestMT.result.text])
            await pipeline.unload()
        }
    }
    #endif

    func testLatePartialCannotSpeakOverFinalPlayback() async throws {
        let calls = Calls(), mt = TestMT(calls), tts = TestTTS(calls), player = BlockingPlayer()
        let duplicate = expectation(description: "No further synthesis during final playback")
        duplicate.isInverted = true
        await tts.expectSecond(duplicate)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: player)
        await pipeline.prepare(files, memorySaving: false)
        let run = Task {
            await pipeline.run(audio: nil, text: "Не добавляйте сахар", source: .russian, target: .english,
                               speakResult: true, inputMode: "text", thermal: "nominal")
        }
        // Keep this generation active after the translation has finished.
        for _ in 0..<200 where player.continuation == nil && pipeline.error == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        guard player.continuation != nil else {
            pipeline.cancel()
            await run.value
            XCTFail("Final playback never started")
            return
        }
        XCTAssertEqual(pipeline.translatedText, TestMT.result.text)
        await mt.emitPartial("An outdated sentence. More")
        await fulfillment(of: [duplicate], timeout: 0.2)
        player.release()
        await run.value
        let spoken = await tts.texts
        XCTAssertEqual(spoken, [TestMT.result.text])
        XCTAssertEqual(player.count, 1)
        XCTAssertNil(pipeline.error)
        await pipeline.unload()
    }

    func testStreamingRetainsWholeLongSentence() async throws {
        let calls = Calls(), tts = TestTTS(calls)
        let first = "Please confirm that the hotel reservation includes breakfast for every guest and a quiet room with a beautiful view of the city."
        let full = first + " The second sentence is here. The third one comes last."
        let mt = StreamingMT(calls, full: full, partial: first + " The second sentence is here. The", spokenBeforeFinish: 2)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "Три предложения.", source: .russian, target: .english, speakResult: true, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        let spoken = await tts.texts
        XCTAssertEqual(spoken.joined(separator: " "), full)
    }

    func testStreamingNewlinesDoNotRepeatSentences() async throws {
        let calls = Calls(), tts = TestTTS(calls)
        let full = "The first sentence is here.\n\tThe second sentence is here.  The third one comes last."
        let mt = StreamingMT(calls, full: full, partial: "The first sentence is here.\n\tThe second sentence is here.  The", spokenBeforeFinish: 2)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "Три предложения.", source: .russian, target: .english, speakResult: true, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        let spoken = await tts.texts
        XCTAssertEqual(spoken, ["The first sentence is here.", "The second sentence is here.", "The third one comes last."])
    }

    func testFirstTranslatedSentenceIsSpokenBeforeTranslationFinishes() async throws {
        let calls = Calls(), tts = TestTTS(calls)
        let full = "First sentence is ready. Second sentence follows it."
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: StreamingMT(calls, full: full), speech: tts, player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "Первое предложение готово. Второе следует за ним.", source: .russian, target: .english,
                           speakResult: true, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.translatedText, full)
        let spoken = await tts.texts
        XCTAssertEqual(spoken, ["First sentence is ready.", "Second sentence follows it."])
        let order = await calls.items
        let firstSpeech = try XCTUnwrap(order.firstIndex(of: "TTS:First sentence is ready."))
        let finished = try XCTUnwrap(order.firstIndex(of: "MT-done"))
        XCTAssertLessThan(firstSpeech, finished, "The first sentence must be synthesized while translation is still running")
        XCTAssertEqual(order.filter { $0 == "play" }.count, 2)
    }
    func testFinishedSentencesAreSpokenInOrderDuringTranslation() async throws {
        let calls = Calls(), tts = TestTTS(calls)
        let full = "The first sentence is here. The second sentence is here. The third one comes last."
        let mt = StreamingMT(calls, full: full, partial: "The first sentence is here. The second sentence is here. The", spokenBeforeFinish: 2)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "Три предложения.", source: .russian, target: .english, speakResult: true, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        let spoken = await tts.texts
        XCTAssertEqual(spoken, ["The first sentence is here.", "The second sentence is here.", "The third one comes last."])
        let order = await calls.items
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: "TTS:The second sentence is here.")), try XCTUnwrap(order.firstIndex(of: "MT-done")))
        XCTAssertEqual(order.filter { $0 == "play" }.count, 3)
    }
    func testFirstSentenceNeedsFollowingText() {
        XCTAssertNil(StreamedSpeechStart.firstSentence(of: "Only one sentence so far."))
        XCTAssertNil(StreamedSpeechStart.firstSentence(of: "Mr. Smith"))
        XCTAssertEqual(StreamedSpeechStart.firstSentence(of: "Please wait here. The"), "Please wait here.")
        XCTAssertEqual(StreamedSpeechStart.firstSentence(of: "Price 2.5 euros now. Next"), "Price 2.5 euros now.")
    }
    private func onlineFiles() -> PipelineFiles {
        let east = TinyASRPack.east
        return PipelineFiles(asr: files.asr, translation: nil, voices: files.voices,
            translationModel: .voxNexus, recognitionPreference: .tinyASR,
            compactASR: [east.id: URL(fileURLWithPath: "/packs/" + east.id)],
            translationResolver: { _, _ in XCTFail("Unexpected local translation"); throw PlanFailure.noLocalModel })
    }

    private func microphoneRun(_ pipeline: ConversationPipeline, plan: MicrophoneTranslation?,
                               source: SpeechLanguage? = .russian, target: SpeechLanguage = .english) async {
        let audio = CapturedAudio(samples: Array(repeating: 0.1, count: 16000))
        await pipeline.runRecording(audio: audio, speechEnd: audio.samples.count, source: source, target: target,
            speakResult: true, inputMode: "toggle", thermal: "nominal", stoppedAt: ProcessInfo.processInfo.systemUptime,
            requestedPreview: false, fallbackReason: nil, microphone: plan)
    }

    func testMicrophoneVoiceDoesNotBlockRecognitionOrTranslation() async throws {
        let calls = Calls(), tts = TestTTS(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: tts, player: TestPlayer(calls))
        let load = expectation(description: "voice load started")
        let answer = expectation(description: "translation received while voice is loading")
        let router = PlanRouter(access: .online) { _,_,_ in
            answer.fulfill()
            return PlanTranslation(language: .russian, blocks: [.init(original: "Текст", translation: "No sugar.",
                box: .init(x: 0, y: 0, width: 1, height: 1))])
        }
        await pipeline.prepare(onlineFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        await tts.pauseNextLoad(load)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: true)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: true)
        await fulfillment(of: [load], timeout: 2)
        XCTAssertFalse(pipeline.isBusy)
        let task = Task { await microphoneRun(pipeline, plan: MicrophoneTranslation(router: router)) }
        await fulfillment(of: [answer], timeout: 2)
        let before = await calls.items
        XCTAssertFalse(before.contains("play"))
        await tts.completeLoad()
        await task.value
        XCTAssertNil(pipeline.error)
        let after = await calls.items
        XCTAssertEqual(after.filter { $0 == "loadTTS:en" }.count, 1)
        XCTAssertEqual(after.filter { $0 == "play" }.count, 1)
    }

    private func voxFiles() -> PipelineFiles {
        PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices,
            translationModel: .voxNexus, recognitionPreference: .tinyASR, compactASR: onlineFiles().compactASR)
    }

    func testVoxAndTinyASRPrepareTogetherAndRespectTabChange() async {
        let calls = Calls(), mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await mt.delayLoad()
        let prepare = Task { await pipeline.prepare(voxFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice) }
        for _ in 0..<200 {
            if await mt.loading, await calls.items.contains("loadASR") { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        let during = await calls.items
        XCTAssertEqual(during.sorted(), ["loadASR", "loadMT"])
        XCTAssertFalse(pipeline.isReady)
        let switchTab = Task { await pipeline.setRecognitionNeeded(false) }
        await Task.yield()
        await mt.resolveLoad()
        await prepare.value
        await switchTab.value
        XCTAssertTrue(pipeline.isReady)
        XCTAssertFalse(pipeline.isRecognitionReady)
        let after = await calls.items
        XCTAssertEqual(after.filter { $0 == "unloadASR" }.count, 1)
    }

    func testFailedCompactPairReleasesBothBackendsBeforeRetry() async {
        let calls = Calls(), asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await asr.configureLoad(fail: true)
        await pipeline.prepare(voxFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        XCTAssertFalse(pipeline.isReady)
        XCTAssertFalse(pipeline.isRecognitionReady)
        let failed = await calls.items
        XCTAssertEqual(Array(failed.suffix(2)), ["unloadASR", "unloadMT"])
        await asr.configureLoad()
        await pipeline.prepare(voxFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        XCTAssertTrue(pipeline.isReady)
        XCTAssertTrue(pipeline.isRecognitionReady)
        let after = await calls.items
        XCTAssertEqual(after.filter { $0 == "loadMT" }.count, 2)
        XCTAssertEqual(after.filter { $0 == "loadASR" }.count, 2)
    }

    func testOfflineVoiceLoadsDuringCaptureAndShortRecordingReusesIt() async {
        let calls = Calls(), tts = TestTTS(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: tts, player: TestPlayer(calls))
        await pipeline.prepare(voxFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        await calls.reset()
        let started = expectation(description: "offline voice started")
        await tts.pauseNextLoad(started)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: true)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: true)
        await fulfillment(of: [started], timeout: 2)
        XCTAssertFalse(pipeline.isBusy)
        let run = Task { await microphoneRun(pipeline, plan: nil) }
        for _ in 0..<200 where !(await calls.items.contains("MT")) { try? await Task.sleep(for: .milliseconds(5)) }
        let during = await calls.items
        XCTAssertEqual(during, ["loadTTS:en", "ASR", "MT"])
        await tts.completeLoad()
        await run.value
        XCTAssertNil(pipeline.error)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: true)
        await microphoneRun(pipeline, plan: nil)
        let after = await calls.items
        XCTAssertEqual(after.filter { $0 == "loadTTS:en" }.count, 1)
        XCTAssertEqual(after.filter { $0 == "play" }.count, 2)
    }

    func testMicrophoneVoiceSkipsTextDisabledMissingAndMemorySaving() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(voxFiles(), memorySaving: false, resultMode: .text)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: true)
        await Task.yield()
        await pipeline.prepare(voxFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: false)
        pipeline.prepareMicrophoneVoice(target: .japanese, speakResult: true)
        await Task.yield()
        await pipeline.prepare(voxFiles(), memorySaving: true, recognitionLanguage: .russian, resultMode: .voice)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: true)
        await Task.yield()
        await pipeline.prepare(onlineFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: false)
        pipeline.prepareMicrophoneVoice(target: .japanese, speakResult: true)
        await pipeline.prepare(onlineFiles(), memorySaving: true, recognitionLanguage: .russian, resultMode: .voice)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: true)
        await pipeline.unload()
        let events = await calls.items
        XCTAssertFalse(events.contains(where: { $0.hasPrefix("loadTTS:") }))
    }

    func testCancelledVoicePreparationDoesNotSurviveVoiceChange() async throws {
        let calls = Calls(), tts = TestTTS(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: tts, player: TestPlayer(calls))
        let started = expectation(description: "voice load")
        let router = PlanRouter(access: .online) { _,_,_ in
            PlanTranslation(language: .russian, blocks: [.init(original: "Да", translation: "Yes.",
                box: .init(x: 0, y: 0, width: 1, height: 1))])
        }
        await pipeline.prepare(onlineFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        await tts.pauseNextLoad(started)
        pipeline.prepareMicrophoneVoice(target: .english, speakResult: true)
        await fulfillment(of: [started], timeout: 2)
        pipeline.cancel()
        let change = Task { await pipeline.updateVoices([.english: URL(fileURLWithPath: "/new-voice")]) }
        await tts.completeLoad()
        await change.value
        await microphoneRun(pipeline, plan: MicrophoneTranslation(router: router))
        XCTAssertNil(pipeline.error)
        let log = await calls.items
        XCTAssertEqual(log.filter { $0 == "loadTTS:en" }.count, 2)
        XCTAssertEqual(log.filter { $0 == "play" }.count, 1)
    }

    func testOnlinePairedTextDrivesSpeechHistoryAndChoice() async throws {
        let calls = Calls()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls),
                                           speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        let files = PipelineFiles(asr: nil, translation: nil, voices: [.russian: URL(fileURLWithPath: "/vits-piper-ru")])
        await pipeline.prepare(files, memorySaving: false, resultMode: .text)
        let pair = try XCTUnwrap(LanguagePair(.russian, .english))
        let router = PlanRouter(access: .online) { input, source, _ in
            guard case .pairedText(let text, let selected) = input, selected == pair, source == nil else {
                throw PlanFailure.invalid
            }
            if text == "42" { throw PipelineError.textNeedsLanguage }
            return PlanTranslation(language: .english, blocks: [.init(original: text, translation: "Без сахара.",
                box: .init(x: 0, y: 0, width: 1, height: 1))])
        }
        let handled = await pipeline.runPlanText("No sugar.", source: nil, target: .english,
                                                 router: router, speakResult: true, pair: pair)
        XCTAssertTrue(handled)
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.resolvedSource, .english)
        XCTAssertEqual(pipeline.resolvedTarget, .russian)
        let events = await calls.items
        XCTAssertTrue(events.contains("loadTTS:ru"))
        var choose = false
        _ = await pipeline.runPlanText("42", source: nil, target: .english, router: router, pair: pair) { choose = true }
        XCTAssertTrue(choose)
        let entries = try await archive.list().filter { $0.kind == .translation }
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.target, .russian)
    }

    func testOnlineQuickTextDoesNotReplaceNormalText() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let timing = PlanNetworkTiming(model:"test-model",reasoningEffort:"low",preparationSeconds:0.1,catalogSeconds:0.2,
            firstTextSeconds:0.3,responseSeconds:2.5,decodeSeconds:0.01)
        let router = PlanRouter(access: .online) { input, _, _ in
            guard case .text(let text) = input else { throw PlanFailure.invalid }
            return PlanTranslation(language: .english, blocks: [.init(original: text, translation: "Перевод: " + text,
                box:.init(x: 0, y: 0, width: 1, height: 1))], networkTiming: timing)
        }
        let first = await pipeline.runPlanText("Main draft", source: .english, target: .russian, router: router)
        XCTAssertTrue(first)
        let main = pipeline.textFields
        let quick = await pipeline.runPlanText("Selection", source: .english, target: .russian, router: router, resultMode: .quick)
        XCTAssertTrue(quick)
        XCTAssertTrue(pipeline.quickFields.isCompletedTranslation)
        XCTAssertEqual(pipeline.quickFields.translatedText, "Перевод: Selection")
        XCTAssertEqual(pipeline.quickFields.timing?.networkTiming,timing)
        XCTAssertEqual(pipeline.textFields.translatedText, main.translatedText)
        XCTAssertEqual(pipeline.latestCompletedTranslationMode, .text)
    }

    func testOnlinePreviewNeverBecomesCompletedBeforeValidation() async throws {
        let calls = Calls()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls),
                                           speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        let router = PlanRouter(access: .online, sendWithPreview: { input, _, _, _, preview in
            guard case .text(let source) = input else { throw PlanFailure.invalid }
            await preview?("Предварительно")
            await MainActor.run {
                let mode: ConversationMode = source == "main" ? .text : .quick
                let fields=pipeline.fields(for:mode)
                XCTAssertEqual(fields.displayedTranslation,"Предварительно")
                XCTAssertTrue(fields.isOnlinePreview)
                XCTAssertFalse(fields.isCompletedTranslation)
                XCTAssertTrue(fields.translatedText.isEmpty)
                XCTAssertNil(fields.resolvedTarget)
            }
            let before = try await archive.list().filter { $0.kind == .translation }
            XCTAssertEqual(before.count, source=="main" ? 0 : 1)
            if source=="cancel" {
                await MainActor.run { pipeline.cancel() }
                await preview?("устаревший")
                throw CancellationError()
            }
            if source=="fail" { throw PlanFailure.invalid }
            return PlanTranslation(language:.english,blocks:[.init(original:source,translation:"Готово",box:.init(x:0,y:0,width:1,height:1))])
        })
        _ = await pipeline.runPlanText("main",source:.english,target:.russian,router:router)
        XCTAssertTrue(pipeline.textFields.isCompletedTranslation)
        XCTAssertFalse(pipeline.textFields.isOnlinePreview)
        for text in ["fail","cancel"] {
            _ = await pipeline.runPlanText(text,source:.english,target:.russian,router:router,resultMode:.quick)
            XCTAssertFalse(pipeline.quickFields.isCompletedTranslation)
            XCTAssertFalse(pipeline.quickFields.isOnlinePreview)
            XCTAssertTrue(pipeline.quickFields.displayedTranslation.isEmpty)
            XCTAssertEqual(pipeline.textFields.translatedText,"Готово")
        }
        let after = try await archive.list().filter { $0.kind == .translation }
        XCTAssertEqual(after.count,1)
    }

    func testCorrectionRespectsHistoryChangesSinceRecognition() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let history = TranslationHistory(root: root)
        let id = try await history.save(original: "First", translation: "Первый", source: .english, target: .russian)
        await history.setRecording(text: false, audio: true)
        let disabled = try await history.correctTurn(originalID: nil, translationID: id, original: "Второй",
            translation: "Second", source: .russian, target: .english)
        XCTAssertNil(disabled)
        let previous = try await history.list()
        XCTAssertEqual(previous.first?.text?.original, "First")
        try await history.removeAll()
        await history.setRecording(text: true, audio: true)
        let deleted = try await history.correctTurn(originalID: nil, translationID: id, original: "Второй",
            translation: "Second", source: .russian, target: .english)
        XCTAssertNil(deleted)
        let end = try await history.list()
        XCTAssertTrue(end.isEmpty)
    }

    func testVoxChecksDigitsTimeAddressesAndNegation() {
        func issues(_ a: String, _ b: String) -> [VoxReview] {
            VoxReview.check(a, translation: b, source: .russian, target: .english)
        }
        XCTAssertEqual(issues("Не раньше 09:30, 1 200,50 ₽", "Not before 9:30, 1,200.50 RUB"), [])
        XCTAssertEqual(issues("В 09:30", "At 10:30"), [.figures])
        XCTAssertEqual(issues("Два по 5 и 5", "Two for 5"), [.figures])
        XCTAssertEqual(issues("Вход B12", "Entrance C12"), [.address])
        XCTAssertEqual(issues("Не добавляйте сахар", "Add sugar"), [.negation])
        XCTAssertEqual(issues("Не берите", "Don’t take it"), [])
        XCTAssertEqual(VoxReview.check("Không có đường", translation: "С сахаром",
                                       source: .lang_vi, target: .russian), [.negation])
        XCTAssertEqual(issues("До дома 21", "To house 21"), [])
        XCTAssertEqual(issues("Комната 206", "Room 206"), [])
        XCTAssertEqual(issues("Дом 10А", "House 10A"), [])
        XCTAssertEqual(issues("Терминал B-12", "Terminal B12"), [])
        XCTAssertEqual(issues("1 200,5", "1,200.50"), [])
        XCTAssertEqual(issues("Цена $50", "Price €50"), [.figures])
        XCTAssertEqual(issues("Автобус 5", "Bus No. 5"), [])
        XCTAssertEqual(VoxReview.check("Có xe buýt không?", translation: "Есть автобус?", source: .lang_vi, target: .russian), [])
    }

    func testVoxPoliteRequestSpeaksButLostActionNegationDoesNot() async {
        let calls = Calls(), mt = TestMT(calls), tts = TestTTS(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: TestPlayer(calls))
        let files = PipelineFiles(asr: URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin"),
            translation: FileManager.default.temporaryDirectory, voices: [.english: URL(fileURLWithPath: "/vits-piper-en")],
            translationModel: .voxNexus, recognitionPreference: .whisper)
        await pipeline.prepare(files, memorySaving: false, resultMode: .text)
        let english = "Could you open the door?"
        await mt.setText(english)
        await pipeline.run(audio: nil, text: "Не могли бы вы открыть дверь?", source: .russian, target: .english,
            speakResult: true, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.textFields.review, [])
        let first = await tts.texts
        XCTAssertEqual(first, [english])
        await pipeline.run(audio: nil, text: "Вы не могли бы открыть дверь?", source: .russian, target: .english,
            speakResult: true, inputMode: "text", thermal: "nominal")
        XCTAssertEqual(pipeline.textFields.review, [])
        let afterVariant = await tts.texts
        XCTAssertEqual(afterVariant, [english, english])
        await pipeline.run(audio: nil, text: "Не могли бы вы не открывать дверь?", source: .russian, target: .english,
            speakResult: true, inputMode: "text", thermal: "nominal")
        XCTAssertEqual(pipeline.textFields.review, [.negation])
        let second = await tts.texts
        XCTAssertEqual(second, afterVariant)
        await pipeline.unload()
    }

    func testLongLocalReviewKeepsQuickResultSeparateAndSuppressesSpeechOnMismatch() async {
        let calls = Calls(), mt = TestMT(calls), tts = TestTTS(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: TestPlayer(calls))
        let files = PipelineFiles(asr: URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin"),
            translation: FileManager.default.temporaryDirectory, voices: [.russian: URL(fileURLWithPath: "/vits-piper-ru")],
            translationModel: .voxNexus, recognitionPreference: .whisper)
        await pipeline.prepare(files, memorySaving: false, resultMode: .text)
        let original = Array(repeating: "Room 205 costs 12.50 EUR.", count: 160).joined(separator: " ")
        let correct = Array(repeating: "\u{041D}\u{043E}\u{043C}\u{0435}\u{0440} 205 \u{0441}\u{0442}\u{043E}\u{0438}\u{0442} 12,50 EUR.", count: 160).joined(separator: " ")
        let wrong = correct.replacingOccurrences(of: "12,50", with: "1250")
        XCTAssertGreaterThan(original.utf16.count + correct.utf16.count, 4096)
        await mt.setText(correct)
        await pipeline.run(audio: nil, text: original, source: .english, target: .russian,
            speakResult: false, inputMode: "text", thermal: "nominal", resultMode: .text)
        XCTAssertTrue(pipeline.textFields.isCompletedTranslation)
        XCTAssertEqual(pipeline.textFields.translatedText, correct)
        XCTAssertEqual(pipeline.textFields.review, [])
        await mt.setText(wrong)
        await pipeline.run(audio: nil, text: original, source: .english, target: .russian,
            speakResult: true, inputMode: "selection", thermal: "nominal", resultMode: .quick)
        XCTAssertTrue(pipeline.quickFields.isCompletedTranslation)
        XCTAssertEqual(pipeline.quickFields.translatedText, wrong)
        XCTAssertEqual(pipeline.quickFields.review, [.figures])
        XCTAssertEqual(pipeline.textFields.translatedText, correct)
        XCTAssertEqual(pipeline.textFields.review, [])
        let spoken = await tts.texts
        XCTAssertTrue(spoken.isEmpty)
        await pipeline.unload()
    }

    func testAudioFileRetryOffersExplicitReverseWithoutRetainingRecording() async throws {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let pair = try XCTUnwrap(LanguagePair(.russian, .english))
        let files = PipelineFiles(asr: URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin"),
            translation: FileManager.default.temporaryDirectory, voices: [:],
            translationModel: .voxNexus, recognitionPreference: .whisper)
        await pipeline.prepare(files, memorySaving: false, recognitionLanguage: nil, resultMode: .voice)
        let audio = CapturedAudio(samples: Array(repeating: 0.1, count: 16_000))
        await asr.detect(.english)
        await asr.setText("Room 208")
        await pipeline.run(audio: audio, source: nil, target: .russian, speakResult: false,
            inputMode: "audio-file", thermal: "nominal", pair: pair)
        let retry = try XCTUnwrap(pipeline.voiceFields.fileDirectionRetry)
        XCTAssertEqual(retry.source, .russian)
        XCTAssertEqual(retry.target, .english)
        XCTAssertNil(pipeline.alternateVoiceSource)
        XCTAssertFalse(pipeline.hasOriginalRecording)
        // The user reopens a file explicitly with an alternate source, not a retained clip.
        await asr.setText("Комната 208")
        await pipeline.run(audio: audio, source: retry.source, target: retry.target, speakResult: false,
            inputMode: "audio-file", thermal: "nominal")
        XCTAssertEqual(pipeline.resolvedSource, .russian)
        XCTAssertEqual(pipeline.resolvedTarget, .english)
        XCTAssertNil(pipeline.voiceFields.fileDirectionRetry)
        XCTAssertFalse(pipeline.hasOriginalRecording)
        await pipeline.run(audio: audio, source: nil, target: .russian, speakResult: false,
            inputMode: "audio-file", thermal: "nominal", pair: pair)
        XCTAssertNotEqual(pipeline.voiceFields.fileDirectionRetry?.id, retry.id)
        XCTAssertNotNil(pipeline.voiceFields.fileDirectionRetry)
        pipeline.clearFields(in: .voice)
        XCTAssertNil(pipeline.voiceFields.fileDirectionRetry)
        let directions = await mt.directions
        XCTAssertEqual(directions, ["en-ru", "ru-en", "en-ru"])
        await pipeline.unload()
    }

    func testCompletedTurnCanBeCorrectedOnlyOnceAndKeepsHistoryIdentity() async throws {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        let pair = try XCTUnwrap(LanguagePair(.russian, .english))
        let files = PipelineFiles(asr: URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin"),
            translation: FileManager.default.temporaryDirectory,
            voices: [.russian: URL(fileURLWithPath: "/vits-piper-ru"), .english: URL(fileURLWithPath: "/vits-piper-en")],
            translationModel: .voxNexus, recognitionPreference: .whisper)
        await pipeline.prepare(files, memorySaving: false, recognitionLanguage: nil, resultMode: .voice)
        let audio = CapturedAudio(samples: Array(repeating: 0.1, count: 16_000))
        await asr.detect(.english)
        await asr.setText("Room 208")
        await mt.setText("Комната 82")
        await pipeline.run(audio: audio, source: nil, target: .english, speakResult: true,
            inputMode: "toggle", thermal: "nominal", originalRecording: audio, pair: pair)
        XCTAssertEqual(pipeline.alternateVoiceSource, .russian)
        XCTAssertNil(pipeline.directionRetry)
        XCTAssertEqual(pipeline.voiceFields.review, [.figures])
        XCTAssertEqual(pipeline.samples.last?.ttsFragments, 0)
        let previousID = pipeline.lastHistoryID
        XCTAssertNotNil(previousID)
        pipeline.cancel()
        XCTAssertEqual(pipeline.alternateVoiceSource, .russian)
        await asr.setText("Комната 208")
        await mt.setText("Room 208")
        await pipeline.correctDirection()
        XCTAssertNil(pipeline.alternateVoiceSource)
        XCTAssertEqual(pipeline.resolvedSource, .russian)
        XCTAssertEqual(pipeline.resolvedTarget, .english)
        XCTAssertEqual(pipeline.voiceFields.review, [])
        XCTAssertEqual(pipeline.lastHistoryID, previousID)
        let entries = try await archive.list()
        XCTAssertEqual(entries.filter { $0.kind == .translation }.count, 1)
        XCTAssertEqual(entries.first { $0.kind == .translation }?.source, .russian)
        await pipeline.correctDirection()
        let directions = await mt.directions
        XCTAssertEqual(directions, ["en-ru", "ru-en"])
        await pipeline.unload()
    }

    func testTwoWaySameSpeakerTwiceCorrectsSpeculativeVoiceAndArchivesDirection() async throws {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        let pair = try XCTUnwrap(LanguagePair(.russian, .english))
        let files = PipelineFiles(asr: URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin"),
            translation: FileManager.default.temporaryDirectory,
            voices: [.russian: URL(fileURLWithPath: "/vits-piper-ru"), .english: URL(fileURLWithPath: "/vits-piper-en")],
            translationModel: .voxNexus, recognitionPreference: .whisper)
        await pipeline.prepare(files, memorySaving: false, recognitionLanguage: nil, resultMode: .voice)
        let audio = CapturedAudio(samples: Array(repeating: 0.1, count: 16_000))
        for lang in [SpeechLanguage.english, .english, .russian] {
            await asr.detect(lang)
            await asr.setText(lang == .english ? "Do not add sugar" : "Не добавляйте сахар")
            pipeline.prepareMicrophoneVoice(target: .english, speakResult: true, pair: pair)
            await pipeline.runRecording(audio: audio, speechEnd: audio.samples.count, source: nil, target: .english,
                speakResult: true, inputMode: "toggle", thermal: "nominal", stoppedAt: ProcessInfo.processInfo.systemUptime,
                requestedPreview: false, fallbackReason: nil, pair: pair)
            XCTAssertNil(pipeline.error)
            XCTAssertEqual(pipeline.resolvedSource, lang)
            XCTAssertEqual(pipeline.resolvedTarget, pair.other(than: lang))
            let events = await calls.items
            XCTAssertEqual(events.last { $0.hasPrefix("loadTTS:") }, lang == .english ? "loadTTS:ru" : "loadTTS:en")
            let entries = try await archive.list().filter { $0.kind == .translation }
            XCTAssertEqual(entries.first?.source, lang)
            XCTAssertEqual(entries.first?.target, pair.other(than: lang))
        }
        let directions = await mt.directions
        XCTAssertEqual(directions, ["en-ru", "en-ru", "ru-en"])
        await pipeline.unload()
    }

    func testTwoWayVoiceDoesNotSendOutsidePairAndCanRetry() async throws {
        let calls = Calls(), asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let pair = try XCTUnwrap(LanguagePair(.russian, .english))
        let whisper = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
        let files = PipelineFiles(asr: whisper, translation: nil, voices: [.russian: URL(fileURLWithPath: "/ru")], recognitionPreference: .whisper)
        await pipeline.prepare(files, memorySaving: false, recognitionLanguage: nil, resultMode: .voice)
        let router = PlanRouter(access: .online) { input, source, target in
            guard case .transcript(let text) = input else { throw PlanFailure.invalid }
            XCTAssertEqual(source, .english)
            XCTAssertEqual(target, .russian)
            await calls.add("sent")
            return PlanTranslation(language: .english, blocks: [.init(original: text, translation: "Без сахара.",
                box: .init(x: 0, y: 0, width: 1, height: 1))])
        }
        let mic = try XCTUnwrap(MicrophoneTranslation(router: router))
        let audio = CapturedAudio(samples: Array(repeating: 0.1, count: 16_000))
        await asr.setText("No sugar")
        await asr.detect(.french)
        await pipeline.run(audio: audio, source: nil, target: .english, inputMode: "toggle", thermal: "nominal", originalRecording: audio, microphone: mic, pair: pair)
        XCTAssertEqual(pipeline.directionRetry, pair)
        await pipeline.retryDirection(.french)
        let before = await calls.items
        XCTAssertFalse(before.contains("sent"))
        await pipeline.retryDirection(.english)
        XCTAssertNil(pipeline.directionRetry)
        XCTAssertEqual(pipeline.resolvedTarget, .russian)
        await asr.detect(.english)
        await pipeline.run(audio: audio, source: nil, target: .english, inputMode: "toggle", thermal: "nominal", originalRecording: audio, microphone: mic, pair: pair)
        XCTAssertEqual(pipeline.resolvedTarget, .russian)
        XCTAssertEqual(pipeline.resolvedSource, .english)
        let after = await calls.items
        XCTAssertEqual(after.filter { $0 == "sent" }.count, 2)
        XCTAssertTrue(after.contains("loadTTS:ru"))
        XCTAssertFalse(after.contains("loadMT"))
        await pipeline.unload()
    }

    func testOnlineMicrophoneSwitchesFromTinyToExplicitWhisper() async throws {
        let calls = Calls(), asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let online = onlineFiles()
        let whisper = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
        let missing = PipelineFiles(asr: nil, translation: nil, voices: [:],
            recognitionPreference: .whisper, compactASR: online.compactASR)
        XCTAssertEqual(missing.missingRecognitionPackage(for: .russian), .whisper)
        await pipeline.prepare(online, memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        XCTAssertTrue(pipeline.recognitionIsReady(for: .russian, preference: .tinyASR))
        await pipeline.updateRecognitionFiles(asr: whisper, ultra: nil, omnilingual: nil, preference: .whisper)
        await pipeline.setRecognitionNeeded(true, source: .russian)
        XCTAssertTrue(pipeline.preparedForOnlineVoice)
        XCTAssertTrue(pipeline.recognitionIsReady(for: .russian, preference: .whisper))
        XCTAssertFalse(pipeline.recognitionIsReady(for: .russian, preference: .tinyASR))
        let router = PlanRouter(access: .online) { input, _, _ in
            guard case .transcript(let text) = input else { throw PlanFailure.invalid }
            return PlanTranslation(language: .russian, blocks: [.init(original: text, translation: "No sugar.",
                box: .init(x: 0, y: 0, width: 1, height: 1))])
        }
        await microphoneRun(pipeline, plan: try XCTUnwrap(MicrophoneTranslation(router: router)))
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.samples.last?.translationModelID, "ChatGPT")
        let loaded = await asr.loadedURLs
        XCTAssertEqual(loaded, [try XCTUnwrap(online.compactASR[TinyASRPack.east.id]), whisper])
        let events = await calls.items
        XCTAssertFalse(events.contains("loadMT"))
    }

    func testOnlineMicrophoneUsesOnlyFinalTextAndLocalSpeech() async throws {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        let router = PlanRouter(access: .online) { input, source, target in
            guard case .transcript(let text) = input else { XCTFail("Expected final text"); throw PlanFailure.invalid }
            XCTAssertEqual(text, "Не добавляйте сахар")
            XCTAssertEqual(source, .russian)
            XCTAssertEqual(target, .english)
            await calls.add("online")
            return PlanTranslation(language: .russian, blocks: [.init(original: text, translation: "No sugar.",
                box: .init(x: 0, y: 0, width: 1, height: 1))])
        }
        await pipeline.prepare(onlineFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        XCTAssertTrue(pipeline.preparedForOnlineVoice)
        XCTAssertEqual(pipeline.recordingPreviewUnavailable(source: .russian), "online")
        XCTAssertEqual(pipeline.recordingPreviewUnavailable(source: .russian, desktopSegments: true), "online")
        XCTAssertFalse(pipeline.beginRecordingPreview(source: .russian, target: .english, speakResult: false,
            snapshot: { _ in XCTFail("No online preview"); throw CancellationError() },
            resultMode: .quick, desktopSegments: true))
        let urls = await asr.loadedURLs
        XCTAssertEqual(urls.last?.lastPathComponent, TinyASRPack.east.id)
        await microphoneRun(pipeline, plan: try XCTUnwrap(MicrophoneTranslation(router: router)))
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.voiceFields.translatedText, "No sugar.")
        XCTAssertEqual(pipeline.samples.last?.translationModelID, "ChatGPT")
        let history = try await archive.list()
        XCTAssertEqual(history.filter { $0.kind == .translation }.count, 1)
        XCTAssertTrue(pipeline.hasOriginalRecording)
        let log = await calls.items
        XCTAssertEqual(log.filter { $0 == "online" }.count, 1)
        XCTAssertFalse(log.contains("loadMT"))
        XCTAssertTrue(log.contains("play"))
        XCTAssertTrue(log.contains("TTS:No sugar."))
        let local = await mt.translatedInputs
        XCTAssertTrue(local.isEmpty)
    }

    func testOnlineMicrophoneRejectsStaleCapturesAndSilence() async throws {
        let calls = Calls(), asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let router = PlanRouter { _,_,_ in XCTFail("Unexpected network request"); throw PlanFailure.invalid }
        XCTAssertNil(MicrophoneTranslation(router: router))
        router.select(.automatic)
        XCTAssertNil(MicrophoneTranslation(router: router))
        router.select(.online)
        let stale = try XCTUnwrap(MicrophoneTranslation(router: router))
        await pipeline.prepare(onlineFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        router.select(.offline)
        router.select(.online)
        await microphoneRun(pipeline, plan: stale)
        XCTAssertFalse(stale.isCurrent)
        await asr.setText("   ")
        await microphoneRun(pipeline, plan: try XCTUnwrap(MicrophoneTranslation(router: router)))
        XCTAssertEqual(pipeline.error, PipelineError.noSpeech.localizedDescription)
        await asr.setText("Два билета")
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english,
                           inputMode: "audio-file", thermal: "nominal", microphone: MicrophoneTranslation(router: router))
        XCTAssertEqual(pipeline.samples.last?.status, "cancelled")
        await pipeline.prepare(files, memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        XCTAssertFalse(pipeline.preparedForOnlineVoice)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english,
                           speakResult: false, inputMode: "audio-file", thermal: "nominal")
        XCTAssertEqual(pipeline.translatedText, TestMT.result.text)
    }

    func testOnlineMicrophoneChangeDuringRecognitionCancelsBeforeSending() async throws {
        let calls = Calls(), asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let router = PlanRouter(access: .online) { _,_,_ in XCTFail("Unexpected send"); throw PlanFailure.invalid }
        await pipeline.prepare(onlineFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
        let request = try XCTUnwrap(MicrophoneTranslation(router: router))
        await asr.delay()
        let task = Task { await self.microphoneRun(pipeline, plan: request) }
        for _ in 0..<300 {
            if await asr.waiting { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let waiting = await asr.waiting
        XCTAssertTrue(waiting)
        router.select(.offline)
        await asr.resolve()
        if !waiting { pipeline.cancel(); return }
        await task.value
        XCTAssertEqual(pipeline.samples.last?.status, "cancelled")
        XCTAssertTrue(pipeline.translatedText.isEmpty)
    }

    func testOnlineMicrophoneDoesNotUseLocalTranslatorOnLimit() async throws {
        let calls = Calls(), mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let router = PlanRouter(access: .online) { _,_,target in
            XCTAssertEqual(target, .japanese)
            throw PlanFailure.limit
        }
        await pipeline.prepare(onlineFiles(), memorySaving: true, recognitionLanguage: .russian, resultMode: .voice)
        await microphoneRun(pipeline, plan: try XCTUnwrap(MicrophoneTranslation(router: router)), target: .japanese)
        XCTAssertEqual(pipeline.error, PlanFailure.limit.localizedDescription)
        XCTAssertEqual(pipeline.sourceText, "Не добавляйте сахар")
        XCTAssertTrue(pipeline.translatedText.isEmpty)
        let models = await mt.loadedModels
        XCTAssertTrue(models.isEmpty)
    }

    func testVoiceRecordingIsArchivedWithoutSynthesizingOriginal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let calls = Calls(), tts = TestTTS(Calls())
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: tts,
                                            player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        let audio = CapturedAudio(samples: (0..<32000).map { sin(Float($0) * 0.05) * 0.2 })
        await pipeline.runRecording(audio: audio, speechEnd: 24000, source: .russian, target: .english,
                                    speakResult: false, inputMode: "toggle", thermal: "nominal",
                                    stoppedAt: ProcessInfo.processInfo.systemUptime,
                                    requestedPreview: false, fallbackReason: nil)
        let entries = try await TranslationHistory(root: root).list()
        XCTAssertTrue(pipeline.hasOriginalRecording, pipeline.voiceFields.archiveWarning ?? "Missing completed recording")
        XCTAssertNil(pipeline.voiceFields.archiveWarning)
        let original = try XCTUnwrap(entries.first { $0.kind.rawValue == "originalRecording" })
        XCTAssertTrue(original.hasAudio)
        XCTAssertEqual(original.text?.original, "Не добавляйте сахар")
        let url = try await archive.copyAudio(original.id, into: root.appendingPathComponent("share"))
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(Double(file.length) / file.processingFormat.sampleRate, 2, accuracy: 0.1)
        let synthesized = await tts.texts
        XCTAssertTrue(synthesized.isEmpty, "Sharing the original must use the captured voice, not TTS")
    }
    func testOriginalRecordingPlaysAndSharesWithAudioHistoryDisabled() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root.appendingPathComponent("history"))
        await archive.setRecording(text: false, audio: false)
        let calls = Calls(), tts = TestTTS(Calls()), player = BlockingPlayer()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: tts,
                                            player: player, archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english,
                           speakResult: false, inputMode: "toggle", thermal: "nominal",
                           originalRecording: CapturedAudio(samples: Array(repeating: 0.1, count: 32000)))
        XCTAssertTrue(pipeline.hasOriginalRecording)
        let entries = try await archive.list(); XCTAssertTrue(entries.isEmpty)
        let shared = try XCTUnwrap(pipeline.copyOriginalRecording(into: root.appendingPathComponent("share")))
        let data = try Data(contentsOf: shared)
        let audio = try AVAudioFile(forReading: shared)
        XCTAssertEqual(Double(audio.length) / audio.processingFormat.sampleRate, 2, accuracy: 0.1,
                       "Preserve all microphone audio, not only the tail sent to recognition")
        await pipeline.unload()
        let playback = Task { await pipeline.playOriginalRecording() }
        while player.continuation == nil { await Task.yield() }
        XCTAssertTrue(pipeline.isPlayingOriginalRecording)
        let playing = try XCTUnwrap(player.lastFile)
        XCTAssertEqual(try Data(contentsOf: playing), data)
        pipeline.cancel(); await playback.value
        XCTAssertFalse(pipeline.isBusy); XCTAssertFalse(pipeline.isPlayingOriginalRecording)
        XCTAssertFalse(FileManager.default.fileExists(atPath: playing.path))
        let synthesized = await tts.texts; XCTAssertTrue(synthesized.isEmpty)
        pipeline.clearTemporarySpeech()
        XCTAssertFalse(pipeline.hasOriginalRecording)
        XCTAssertNil(try pipeline.copyOriginalRecording(into: root.appendingPathComponent("after-clear")))
        XCTAssertEqual(try Data(contentsOf: shared), data, "A shared private copy survives clearing the field")
    }
    func testOriginalRecordingRemainsAvailableAfterRecognitionErrorAndClearsWithVoice() async throws {
        let calls = Calls(), asr = TestASR(calls)
        await asr.failDetection()
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.runRecording(audio: CapturedAudio(samples: Array(repeating: 0.1, count: 8000)), speechEnd: 8000,
                                    source: .russian, target: .english, speakResult: false, inputMode: "toggle", thermal: "nominal",
                                    stoppedAt: ProcessInfo.processInfo.systemUptime, requestedPreview: false, fallbackReason: nil)
        XCTAssertNotNil(pipeline.voiceFields.error)
        XCTAssertTrue(pipeline.hasOriginalRecording)
        pipeline.clearFields(in: .text)
        XCTAssertTrue(pipeline.hasOriginalRecording)
        await pipeline.playOriginalRecording()
        let events = await calls.items; XCTAssertTrue(events.contains("playFile"))
        pipeline.clearFields(in: .voice)
        XCTAssertFalse(pipeline.hasOriginalRecording)
    }
    func testLatestCompletedSpeechIgnoresQuickAndClearedWorkspaces() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        XCTAssertNil(pipeline.latestCompletedTranslationMode)
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, speakResult: false, inputMode: "voice", thermal: "nominal")
        XCTAssertEqual(pipeline.latestCompletedTranslationMode, .voice)
        await pipeline.run(audio: nil, text: "Last text", source: .english, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertEqual(pipeline.latestCompletedTranslationMode, .text)
        await pipeline.run(audio: nil, text: "Quick", source: .english, speakResult: false, inputMode: "selection", thermal: "nominal", resultMode: .quick)
        XCTAssertEqual(pipeline.latestCompletedTranslationMode, .text)
        pipeline.clearFields(in: .text)
        XCTAssertEqual(pipeline.latestCompletedTranslationMode, .voice)
        let before = await calls.items
        XCTAssertFalse(before.contains("play"))
        await pipeline.replay(mode: pipeline.latestCompletedTranslationMode)
        let after = await calls.items
        XCTAssertTrue(after.contains("play")) // TestPlayer, no device audio.
        pipeline.clearFields(in: .voice)
        XCTAssertNil(pipeline.latestCompletedTranslationMode)
    }

    func testCompactDictationKeepsMainVoiceTextAndOriginalRecording() async throws {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls),
                                           speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        let clip = CapturedAudio(samples: Array(repeating: 0.1, count: 8000))
        await pipeline.run(audio: clip, source: .russian, speakResult: false, inputMode: "voice",
                           thermal: "nominal", originalRecording: clip)
        await pipeline.run(audio: nil, text: "Keep my typed draft", source: .english, target: .russian,
                           speakResult: false, inputMode: "text", thermal: "nominal")
        let voice = pipeline.voiceFields, text = pipeline.textFields
        XCTAssertTrue(pipeline.hasOriginalRecording)
        await pipeline.run(audio: clip, source: .russian, target: .english, speakResult: false,
                           inputMode: "quick-dictation", thermal: "nominal", resultMode: .quick, originalRecording: clip)
        XCTAssertTrue(pipeline.quickFields.isCompletedTranslation)
        XCTAssertEqual(pipeline.quickFields.sourceText, "Не добавляйте сахар")
        XCTAssertFalse(pipeline.quickFields.translatedText.isEmpty)
        XCTAssertEqual(pipeline.voiceFields.translatedText, voice.translatedText)
        XCTAssertEqual(pipeline.textFields.sourceText, text.sourceText)
        XCTAssertEqual(pipeline.textFields.translatedText, text.translatedText)
        XCTAssertTrue(pipeline.hasOriginalRecording)
        XCTAssertEqual(pipeline.latestCompletedTranslationMode, .text)
    }

    func testCompactOnlineDictationUsesOnlyApprovedTranscript() async throws {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls),
                                           speech: TestTTS(calls), player: TestPlayer(calls))
        let router = PlanRouter(access: .online) { input, source, target in
            guard case .transcript(let text) = input else { XCTFail("Expected only the final transcript"); throw PlanFailure.invalid }
            XCTAssertEqual(text, "Не добавляйте сахар")
            XCTAssertEqual(source, .russian); XCTAssertEqual(target, .english)
            await calls.add("online")
            return PlanTranslation(language: .russian, blocks: [.init(original: text, translation: "No sugar.",
                box:.init(x:0,y:0,width:1,height:1))])
        }
        let mic = try XCTUnwrap(MicrophoneTranslation(router: router))
        await pipeline.prepare(onlineFiles(), memorySaving: false, recognitionLanguage: .russian, resultMode: .quick)
        let clip = CapturedAudio(samples: Array(repeating: 0.1,count:8000))
        // Merely using the quick result mode is not authorization for a transcript.
        await pipeline.run(audio:clip,source:.russian,target:.english,speakResult:false,inputMode:"selection",
                           thermal:"nominal",resultMode:.quick,originalRecording:clip,microphone:mic)
        let before = await calls.items
        XCTAssertFalse(before.contains("online"))
        await pipeline.run(audio:clip,source:.russian,target:.english,speakResult:false,inputMode:"quick-dictation",
                           thermal:"nominal",resultMode:.quick,originalRecording:clip,microphone:mic)
        XCTAssertEqual(pipeline.quickFields.translatedText,"No sugar.")
        XCTAssertTrue(pipeline.quickFields.isCompletedTranslation)
        XCTAssertTrue(pipeline.textFields.sourceText.isEmpty)
        XCTAssertTrue(pipeline.voiceFields.sourceText.isEmpty)
        XCTAssertFalse(pipeline.hasOriginalRecording)
        let after = await calls.items
        XCTAssertEqual(after.filter { $0 == "online" }.count,1)
        XCTAssertFalse(after.contains("loadMT"))
        router.select(.offline)
        await pipeline.run(audio:clip,source:.russian,target:.english,speakResult:false,inputMode:"quick-dictation",
                           thermal:"nominal",resultMode:.quick,originalRecording:clip,microphone:mic)
        let cancelled = await calls.items
        XCTAssertEqual(cancelled.filter { $0 == "online" }.count,1)
    }

    func testQuickTranslationKeepsMainFieldsAndReusesModel() async throws {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, speakResult: false, inputMode: "voice", thermal: "nominal")
        await pipeline.run(audio: nil, text: "Основной текст", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        let voice = pipeline.voiceFields, text = pipeline.textFields
        await pipeline.run(audio: nil, text: "Выделенный текст", source: .russian, speakResult: false, inputMode: "selection", thermal: "nominal", resultMode: .quick)
        XCTAssertEqual(pipeline.quickFields.sourceText, "Выделенный текст")
        XCTAssertFalse(pipeline.quickFields.translatedText.isEmpty)
        XCTAssertTrue(pipeline.quickFields.isCompletedTranslation)
        XCTAssertEqual(pipeline.textFields.sourceText, text.sourceText)
        XCTAssertEqual(pipeline.textFields.translatedText, text.translatedText)
        XCTAssertEqual(pipeline.voiceFields.sourceText, voice.sourceText)
        pipeline.clearFields(in: .quick)
        XCTAssertTrue(pipeline.quickFields.sourceText.isEmpty)
        XCTAssertFalse(pipeline.quickFields.isCompletedTranslation)
        XCTAssertEqual(pipeline.textFields.translatedText, text.translatedText)
        let events = await calls.items
        XCTAssertEqual(events.filter { $0 == "loadMT" }.count, 1)
    }
    func testResultTimingSurvivesReplayAndOtherTabButClearsWithItsResult() async throws {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, speakResult: false, inputMode: "toggle", thermal: "nominal")
        let voice = try XCTUnwrap(pipeline.voiceFields.timing)
        XCTAssertEqual(voice.recognitionSeconds, 0.1)
        XCTAssertEqual(voice.translationSeconds, 0.2)
        XCTAssertEqual(voice.totalSeconds, 0.3, accuracy: 0.000001)
        await pipeline.run(audio: nil, text: "Без сахара", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        let text = try XCTUnwrap(pipeline.textFields.timing)
        XCTAssertNil(text.recognitionSeconds)
        XCTAssertEqual(text.translationSeconds, 0.2)
        await pipeline.replay(mode: .voice)
        XCTAssertEqual(pipeline.voiceFields.timing, voice)
        XCTAssertEqual(pipeline.textFields.timing, text)
        pipeline.clearFields(in: .voice)
        XCTAssertNil(pipeline.voiceFields.timing)
        XCTAssertEqual(pipeline.textFields.timing, text)
        pipeline.clearFields(in: .text)
        XCTAssertNil(pipeline.textFields.timing)
    }
    func testNewOrCancelledTranslationCannotShowPreviousTiming() async throws {
        let calls = Calls(), mt = TestMT(Calls())
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "Первый текст", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertNotNil(pipeline.textFields.timing)
        await mt.delay()
        let job = Task { await pipeline.run(audio: nil, text: "Новый текст", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal") }
        while !(await mt.waiting) { await Task.yield() }
        XCTAssertNil(pipeline.textFields.timing)
        pipeline.cancel()
        await mt.resolve(); await job.value
        XCTAssertNil(pipeline.textFields.timing)
        XCTAssertTrue(pipeline.textFields.translatedText.isEmpty)
    }
    func testAutomaticVoiceResultIsAvailableDuringSynthesisPlaybackAndPause() async throws {
        let calls = Calls(), speech = TestTTS(Calls()), player = BlockingPlayer()
        await speech.enableFirstDelay()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: speech, player: player)
        await pipeline.prepare(files, memorySaving: false)
        let job = Task { await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian,
            speakResult: true, inputMode: "toggle", thermal: "nominal") }
        defer { pipeline.cancel(); job.cancel() }
        for _ in 0..<1000 {
            if await speech.waiting { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertTrue(pipeline.isWaitingForSpeech)
        func assertVisible() {
            let fields = pipeline.fields(for: .voice)
            XCTAssertEqual(fields.timing?.recognitionSeconds, 0.1)
            XCTAssertEqual(fields.timing?.translationSeconds, 0.2, "Timing must be ready before automatic speech finishes")
            XCTAssertEqual(fields.sourceText, "Не добавляйте сахар")
            XCTAssertEqual(fields.translatedText, "Do not add sugar")
            XCTAssertTrue(VoiceResultVisibility.shouldShow(hasOriginal: !fields.sourceText.isEmpty,
                hasTranslation: !fields.translatedText.isEmpty, capturing: false, finishing: true,
                processing: pipeline.isBusy, preview: pipeline.isRecordingPreview, alreadyShown: false))
        }
        assertVisible()
        await speech.resolveDelayed()
        for _ in 0..<1000 {
            if player.continuation != nil { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertNotNil(player.continuation)
        XCTAssertTrue(pipeline.isSpeaking)
        assertVisible()
        pipeline.toggleSpeechPause()
        XCTAssertTrue(pipeline.isSpeechPaused)
        assertVisible()
        pipeline.toggleSpeechPause()
        XCTAssertEqual(player.pauses, 1); XCTAssertEqual(player.resumes, 1)
        pipeline.cancel()
        await job.value
        XCTAssertFalse(pipeline.isBusy)
        XCTAssertEqual(pipeline.voiceFields.translatedText, "Do not add sugar")
    }
    func testRepeatTranslationPlaysArchivedAudioWithoutInference() async throws {
        let calls = Calls()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, inputMode: "fixture", thermal: "nominal")
        let before = try await archive.list()
        XCTAssertTrue(try XCTUnwrap(before.first).hasAudio)
        await calls.reset()
        await pipeline.replay(mode: .voice)
        let events = await calls.items
        XCTAssertEqual(events, ["playFile"], "Replay must not run ASR, translation or speech synthesis")
        let after = try await archive.list()
        XCTAssertEqual(before, after, "Replay must not create duplicate history entries")
        XCTAssertEqual(pipeline.samples.count, 1)
        XCTAssertFalse(pipeline.isWaitingForSpeech)
    }

    func testOriginalSpeechArchivesWithoutTranslationAndReusesItsOwnFile() async throws {
        let calls = Calls()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        await calls.reset()
        await pipeline.readAloud("Hello", language: .english, mode: .text, archiveOriginal: true)
        XCTAssertNil(pipeline.error)
        let originalOnly = try await archive.list()
        XCTAssertEqual(originalOnly.count, 1)
        let original = try XCTUnwrap(originalOnly.first)
        XCTAssertEqual(original.kind, .originalSpeech)
        XCTAssertEqual(original.text?.original, "Hello")
        XCTAssertEqual(original.text?.translation, "")
        XCTAssertTrue(original.hasAudio)
        XCTAssertTrue(pipeline.fields(for: .text).translatedText.isEmpty)
        let originalCalls = await calls.items
        XCTAssertFalse(originalCalls.contains("MT")); XCTAssertFalse(originalCalls.contains("ASR"))
        await calls.reset()
        await pipeline.readAloud("Hello", language: .english, mode: .text, archiveOriginal: true)
        let replay = await calls.items; XCTAssertEqual(replay, ["playFile"])
        let same = try await archive.list(); XCTAssertEqual(same, originalOnly)
        // Creating translated speech afterwards must neither overwrite nor lose original audio.
        await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: true, inputMode: "text", thermal: "nominal")
        let both = try await archive.list()
        XCTAssertEqual(both.count, 2); XCTAssertTrue(both.allSatisfy(\.hasAudio))
        XCTAssertEqual(both.first(where: { $0.id == original.id }), original)
        await calls.reset()
        await pipeline.readAloud("Hello", language: .english, mode: .text, archiveOriginal: true)
        await pipeline.replay(mode: .text)
        let afterBoth = await calls.items; XCTAssertEqual(afterBoth, ["playFile", "playFile"])
    }

    func testFirstManualSpeechSavesAudioForNextReplay() async throws {
        let calls = Calls()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        let before = try await archive.list()
        let entry = try XCTUnwrap(before.first)
        XCTAssertFalse(entry.hasAudio)
        await pipeline.readAloud(pipeline.translatedText, language: .english, mode: .text)
        let entries = try await archive.list()
        XCTAssertEqual(entries.count, 1)
        let saved = try XCTUnwrap(entries.first)
        XCTAssertTrue(saved.hasAudio)
        XCTAssertEqual(saved.id, entry.id)
        XCTAssertEqual(saved.text, entry.text)
        let reloaded = try await TranslationHistory(root: root).list()
        XCTAssertEqual(reloaded, entries, "Manual audio must survive reopening history")
        await calls.reset()
        await pipeline.replay(mode: .text)
        let events = await calls.items
        XCTAssertEqual(events, ["playFile"])
        let afterReplay = try await archive.list()
        XCTAssertEqual(afterReplay, entries, "No duplicate entry on repeated playback")
    }
    func testTemporaryReplaySeparatesOriginalTranslationAndVoiceWithoutHistory() async throws {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        defer { pipeline.clearTemporarySpeech() }
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.readAloud("Hello", language: .english, mode: .text, archiveOriginal: true)
        await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: true, inputMode: "text", thermal: "nominal")
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, speakResult: true, inputMode: "voice", thermal: "nominal")
        await calls.reset()
        await pipeline.readAloud("  Hello  ", language: .english, mode: .text, archiveOriginal: true)
        await pipeline.replay(mode: .text)
        await pipeline.replay(mode: .voice)
        let reused = await calls.items
        XCTAssertEqual(reused, ["playFile", "playFile", "playFile"])
        pipeline.clearFields(in: .text)
        await calls.reset()
        await pipeline.readAloud("Hello", language: .english, mode: .text, archiveOriginal: true)
        await pipeline.replay(mode: .voice)
        let cleared = await calls.items
        XCTAssertEqual(cleared, ["TTS:Hello", "play", "playFile"])
        XCTAssertNil(pipeline.error)
    }

    func testTemporaryReplayDoesNotRelabelArchivedVoiceOrBlockReenabledRecording() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let calls = Calls(), archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls),
                                            player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: true, inputMode: "text", thermal: "nominal")
        let archivedID = try XCTUnwrap(pipeline.lastHistoryID)
        await archive.setRecording(text: true, audio: false)
        await pipeline.updateVoices(files.voices, modelIDs: [.english: "other-model"])
        await calls.reset()
        await pipeline.replay(mode: .text)
        await pipeline.replay(mode: .text)
        let temporary = await calls.items
        XCTAssertEqual(temporary, ["loadTTS:en", "TTS:Do not add sugar", "play", "playFile"])
        await archive.setRecording(text: true, audio: true)
        await calls.reset()
        await pipeline.replay(mode: .text)
        await pipeline.replay(mode: .text)
        let recorded = await calls.items
        XCTAssertEqual(recorded, ["TTS:Do not add sugar", "play", "playFile"])
        let entries = try await archive.list()
        XCTAssertEqual(entries.map(\.id), [archivedID])
        XCTAssertTrue(try XCTUnwrap(entries.first).hasAudio)
        XCTAssertNil(pipeline.archiveWarning)
    }

    func testTemporarySpeechRejectsChangedVoiceIncompleteAndMissingFiles() throws {
        let cache = TextSpeechShareCache()
        defer { cache.clear() }
        let voice = URL(fileURLWithPath: "/voice")
        func file(_ url: URL, language: SpeechLanguage = .english, original: Bool = false) -> URL? {
            cache.playbackFile(text: "Hello", language: language, original: original, voice: url, voiceModelID: "test")
        }
        try cache.begin(text: "Hello", language: .english, original: false, voice: voice, voiceModelID: "test")
        try cache.append(SpeechPCM(samples: Array(repeating: 0.1, count: 1600), sampleRate: 16_000))
        XCTAssertNil(file(voice))
        cache.finish()
        let saved = try XCTUnwrap(file(voice))
        XCTAssertNil(file(voice, original: true))
        XCTAssertNil(file(voice, language: .russian))
        XCTAssertNil(file(URL(fileURLWithPath: "/new-voice")))
        try FileManager.default.removeItem(at: saved)
        XCTAssertNil(file(voice))
    }

    func testTemporaryReplayCancellationKeepsRecordingAndPlaybackSpeed() async throws {
        let calls = Calls(), player = BlockingPlayer()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: player)
        defer { pipeline.clearTemporarySpeech() }
        await pipeline.prepare(files, memorySaving: false)
        player.count = 1 // Only block on the subsequent file replay.
        await pipeline.readAloud("Hello", language: .english, mode: .text, archiveOriginal: true)
        pipeline.setPlaybackSpeed(.oneAndHalf)
        await calls.reset()
        let work = Task { await pipeline.readAloud("Hello", language: .english, mode: .text, archiveOriginal: true) }
        for _ in 0..<500 where player.continuation == nil { try await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertNotNil(player.continuation)
        XCTAssertFalse(pipeline.isWaitingForSpeech)
        XCTAssertEqual(player.rate, 1.5)
        pipeline.cancel()
        await work.value
        let events = await calls.items
        XCTAssertTrue(events.isEmpty)
        let file = try XCTUnwrap(player.lastFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertFalse(pipeline.isBusy)
        pipeline.clearTemporarySpeech()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTextSharingKeepsOriginalAndTranslationAudioWithoutHistory() async throws {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        await pipeline.prepare(files, memorySaving: false)
        let none = try await pipeline.copyTextSpeechForSharing(text: "Hello", language: .english, original: true, into: root.appendingPathComponent("none"))
        XCTAssertNil(none)
        await pipeline.readAloud("Hello", language: .english, mode: .text, archiveOriginal: true)
        let original = try await pipeline.copyTextSpeechForSharing(text: "Hello", language: .english, original: true, into: root.appendingPathComponent("original"))
        let originalURL = try XCTUnwrap(original)
        XCTAssertGreaterThan(try AVAudioFile(forReading: originalURL).length, 0)
        await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: true, inputMode: "text", thermal: "nominal")
        let translated = pipeline.textFields.translatedText
        let output = try await pipeline.copyTextSpeechForSharing(text: translated, language: .english, original: false, into: root.appendingPathComponent("translation"))
        let outputURL = try XCTUnwrap(output)
        XCTAssertGreaterThan(try AVAudioFile(forReading: outputURL).length, 0)
        await calls.reset()
        let stillOriginal = try await pipeline.copyTextSpeechForSharing(text: "Hello", language: .english, original: true, into: root.appendingPathComponent("original-again"))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(stillOriginal)), try Data(contentsOf: originalURL))
        let stale = try await pipeline.copyTextSpeechForSharing(text: "Changed text", language: .english, original: true, into: root.appendingPathComponent("changed"))
        let wrongLanguage = try await pipeline.copyTextSpeechForSharing(text: translated, language: .russian, original: false, into: root.appendingPathComponent("wrong-language"))
        XCTAssertNil(stale); XCTAssertNil(wrongLanguage)
        let events = await calls.items; XCTAssertTrue(events.isEmpty, "Sharing must never synthesize or replay")
        pipeline.clearFields(in: .text)
        let cleared = try await pipeline.copyTextSpeechForSharing(text: translated, language: .english, original: false, into: root.appendingPathComponent("cleared"))
        XCTAssertNil(cleared)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputURL.path), "A private export must survive clearing the fields")
    }
    func testVoiceTranslationSharingWithoutHistoryAndAcrossTabs() async throws {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { pipeline.clearTemporarySpeech(); try? FileManager.default.removeItem(at: root) }
        await pipeline.prepare(files, memorySaving: false)
        XCTAssertFalse(pipeline.hasVoiceTranslationSpeech)
        await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: true,
            inputMode: "fixture", thermal: "nominal", resultMode: .voice)
        XCTAssertNil(pipeline.voiceFields.lastHistoryID)
        XCTAssertTrue(pipeline.hasVoiceTranslationSpeech)
        let url = try XCTUnwrap(pipeline.copyVoiceTranslationSpeech(into: root.appendingPathComponent("first")))
        XCTAssertGreaterThan(try AVAudioFile(forReading: url).length, 0)
        await pipeline.readAloud("Other tab", language: .english, mode: .text)
        pipeline.clearFields(in: .text)
        await calls.reset()
        let again = try XCTUnwrap(pipeline.copyVoiceTranslationSpeech(into: root.appendingPathComponent("again")))
        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: again))
        let events = await calls.items
        XCTAssertTrue(events.isEmpty, "Sharing must not synthesize or play audio")
        pipeline.clearFields(in: .voice)
        XCTAssertFalse(pipeline.hasVoiceTranslationSpeech)
        XCTAssertNil(try pipeline.copyVoiceTranslationSpeech(into: root.appendingPathComponent("cleared")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        await pipeline.run(audio: nil, text: "новый текст", source: .russian, speakResult: false,
            inputMode: "fixture", thermal: "nominal", resultMode: .voice)
        XCTAssertFalse(pipeline.hasVoiceTranslationSpeech)
        await pipeline.replay(mode: .voice)
        XCTAssertTrue(pipeline.hasVoiceTranslationSpeech)
        pipeline.clearTemporarySpeech()
        XCTAssertFalse(pipeline.hasVoiceTranslationSpeech)
    }
    func testVoiceShareIncludesAlreadyPlayedPreviewPrefix() async throws {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { pipeline.clearTemporarySpeech(); try? FileManager.default.removeItem(at: root) }
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.readAloud("Warmup", language: .english, mode: .text)
        var prefix = RecordingPreviewResult()
        prefix.source = .russian; prefix.target = .english
        prefix.sourceText = "Первая фраза."; prefix.translatedText = "First sentence."
        prefix.firstSpeech = RecordingPreviewSpeech(text: "First sentence.",
            pcm: SpeechPCM(samples: Array(repeating: 0.1, count: 22050), sampleRate: 22050), seconds: 0.1)
        await pipeline.run(audio: CapturedAudio(samples: []), source: .russian, target: .english, speakResult: true,
            inputMode: "fixture", thermal: "nominal", preview: prefix, resultMode: .voice)
        XCTAssertTrue(pipeline.hasVoiceTranslationSpeech)
        let file = try AVAudioFile(forReading: XCTUnwrap(pipeline.copyVoiceTranslationSpeech(into: root)))
        XCTAssertEqual(Double(file.length) / file.processingFormat.sampleRate, 1, accuracy: 0.1,
            "An already played prefix must be included even when no speech remains")
        await pipeline.run(audio: nil, text: "Первая фраза.", source: .russian, target: .english, speakResult: false,
            inputMode: "fixture", thermal: "nominal", resultMode: .voice)
        XCTAssertFalse(pipeline.hasVoiceTranslationSpeech, "A new recording must not expose the previous audio")
    }
    func testCancelledVoiceTranslationCannotSharePartialAudio() async throws {
        let calls = Calls(), player = BlockingPlayer()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: player)
        await pipeline.prepare(files, memorySaving: false)
        let work = Task { await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: true,
            inputMode: "fixture", thermal: "nominal", resultMode: .voice) }
        for _ in 0..<200 where player.continuation == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(player.continuation)
        pipeline.cancel(); await work.value
        XCTAssertFalse(pipeline.hasVoiceTranslationSpeech)
    }
    func testCancelledTextSpeechDoesNotExposePartialAudio() async throws {
        let calls = Calls(), tts = TestTTS(Calls())
        let player = BlockingPlayer()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: tts, player: player)
        await pipeline.prepare(files, memorySaving: false)
        let work = Task { await pipeline.readAloud("Hello", language: .english, mode: .text, archiveOriginal: true) }
        for _ in 0..<200 where player.continuation == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(player.continuation)
        pipeline.cancel(); await work.value
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let incomplete = try await pipeline.copyTextSpeechForSharing(text: "Hello", language: .english, original: true, into: root)
        XCTAssertNil(incomplete)
    }
    func testAutomaticTextSpeechSavesAudioInSameHistoryEntry() async throws {
        let calls = Calls()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: true, inputMode: "text", thermal: "nominal")
        let entries = try await archive.list()
        XCTAssertEqual(entries.count, 1)
        let saved = try XCTUnwrap(entries.first)
        XCTAssertEqual(saved.id, pipeline.fields(for: .text).lastHistoryID)
        XCTAssertTrue(saved.hasAudio)
        let reloaded = try await TranslationHistory(root: root).list()
        XCTAssertEqual(reloaded, entries)
        await calls.reset()
        await pipeline.replay(mode: .text)
        let events = await calls.items
        XCTAssertEqual(events, ["playFile"])
    }
    func testArchivedReplayVoiceChangesAndMissingFilesRegenerateOnlySpeech() async throws {
        let calls = Calls()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "текст", source: .russian, inputMode: "text", thermal: "nominal")
        // An edited source must never overwrite the translated recording.
        await pipeline.readAloud("Другой текст", language: .russian, mode: .text)
        await calls.reset()
        await pipeline.replay(mode: .text)
        let cached = await calls.items
        XCTAssertEqual(cached, ["playFile"])
        var voices = files.voices
        voices[.english] = URL(fileURLWithPath: "/different-voice")
        await pipeline.updateVoices(voices)
        await calls.reset()
        await pipeline.replay(mode: .text)
        let changed = await calls.items
        XCTAssertEqual(changed, ["loadTTS:en", "TTS:Do not add sugar", "play"])
        let id = try XCTUnwrap(pipeline.lastHistoryID)
        try FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString + ".m4a"))
        await calls.reset()
        await pipeline.replay(mode: .text)
        let missing = await calls.items
        XCTAssertEqual(missing, ["TTS:Do not add sugar", "play"])
        XCTAssertNil(pipeline.error)
    }

    func testArchivedReplayPauseSpeedCancellationAndCleanup() async throws {
        let calls = Calls(), player = BlockingPlayer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: player, archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        let initial = Task { await pipeline.run(audio: nil, text: "текст", source: .russian, inputMode: "text", thermal: "nominal") }
        while player.continuation == nil { await Task.yield() }
        player.release(); await initial.value
        await calls.reset()
        let replay = Task { await pipeline.replay(mode: .text) }
        while player.continuation == nil { await Task.yield() }
        XCTAssertTrue(pipeline.isSpeaking)
        XCTAssertFalse(pipeline.isWaitingForSpeech, "A cached replay must not show the wizard")
        let file = try XCTUnwrap(player.lastFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        pipeline.toggleSpeechPause()
        XCTAssertTrue(pipeline.isSpeechPaused)
        pipeline.setPlaybackSpeed(.normal.next)
        XCTAssertEqual(player.rate, Float(PlaybackSpeed.normal.next.rawValue))
        pipeline.toggleSpeechPause()
        XCTAssertFalse(pipeline.isSpeechPaused)
        pipeline.cancel(); await replay.value
        XCTAssertFalse(pipeline.isBusy)
        XCTAssertFalse(pipeline.isSpeaking)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let events = await calls.items
        XCTAssertTrue(events.isEmpty)
        let entries = try await archive.list()
        XCTAssertTrue(try XCTUnwrap(entries.first).hasAudio, "Stopping replay must preserve the original")
    }

    func testRecordingEntrypointKeepsAutomaticLanguage() async {
        let calls = Calls(); let asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.runRecording(audio: CapturedAudio(samples: [0.1]), speechEnd: 1, source: nil, target: .english,
            speakResult: false, inputMode: "fixture", thermal: "nominal", stoppedAt: ProcessInfo.processInfo.systemUptime,
            requestedPreview: false, fallbackReason: nil)
        let items = await calls.items
        XCTAssertTrue(items.contains("ASR:auto"))
        XCTAssertEqual(pipeline.samples.last?.languageMode, "auto")
    }
    func testCompactRefreshKeepsEnglishPackUntilItsRouteOrFileChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func install(_ pack: TinyASRPack) throws -> URL {
            let folder = root.appendingPathComponent(pack.id, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("model.tzf.gz"))
            return folder
        }
        let east = try install(.east), latin = try install(.latin), west = try install(.west)
        let calls = Calls(), asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        var installed = [TinyASRPack.latin.id: latin]
        await pipeline.prepare(PipelineFiles(asr: nil, translation: nil, voices: [:],
            recognitionPreference: .tinyASR, compactASR: installed), memorySaving: true,
            recognitionLanguage: .english, resultMode: .voice)
        installed[TinyASRPack.west.id] = west
        await pipeline.updateRecognitionFiles(asr: nil, ultra: nil, omnilingual: nil, compactASR: installed)
        XCTAssertTrue(pipeline.recognitionIsReady(for: .english))
        await pipeline.setRecognitionNeeded(true, source: .english)
        let stillWarm = await asr.loadedURLs
        XCTAssertEqual(stillWarm, [latin])
        installed[TinyASRPack.east.id] = east
        await pipeline.updateRecognitionFiles(asr: nil, ultra: nil, omnilingual: nil, compactASR: installed)
        XCTAssertFalse(pipeline.recognitionIsReady(for: .english))
        await pipeline.setRecognitionNeeded(true, source: .english)
        try Data([2]).write(to: east.appendingPathComponent("model.tzf.gz"), options: .atomic)
        await pipeline.updateRecognitionFiles(asr: nil, ultra: nil, omnilingual: nil, compactASR: installed)
        XCTAssertFalse(pipeline.recognitionIsReady(for: .english))
        await pipeline.setRecognitionNeeded(true, source: .english)
        installed[TinyASRPack.east.id] = nil
        await pipeline.updateRecognitionFiles(asr: nil, ultra: nil, omnilingual: nil, compactASR: installed)
        await pipeline.setRecognitionNeeded(true, source: .english)
        await pipeline.setRecognitionNeeded(true, source: .german)
        let loads = await asr.loadedURLs
        XCTAssertEqual(loads, [latin, east, east, latin, west])
        await pipeline.unload()
    }

    func testWhisperRefreshHonorsPreferenceAndMemoryPressure() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let whisper = root.appendingPathComponent(ModelDescriptor.turbo.id + ".bin")
        try Data([1]).write(to: whisper)
        let calls = Calls(), asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: whisper, translation: files.translation, voices: [:],
            translationModel: .index9B, recognitionPreference: .whisper), memorySaving: false,
            recognitionLanguage: .russian, resultMode: .voice)
        await pipeline.updateRecognitionPackage(root.appendingPathComponent("meta"))
        XCTAssertTrue(pipeline.recognitionIsReady(for: .russian, preference: .whisper))
        await pipeline.updateRecognitionFiles(asr: whisper, ultra: nil, omnilingual: nil, preference: .automatic)
        XCTAssertFalse(pipeline.isRecognitionReady)
        await pipeline.setRecognitionNeeded(true, source: .russian)
        try Data([2]).write(to: whisper, options: .atomic)
        await pipeline.updateRecognitionPackage(root.appendingPathComponent("meta"))
        XCTAssertFalse(pipeline.isRecognitionReady)
        await pipeline.setRecognitionNeeded(true, source: .russian)
        let released = await pipeline.relieveMemoryPressure()
        XCTAssertTrue(released)
        await pipeline.updateRecognitionPackage(nil)
        XCTAssertFalse(pipeline.isRecognitionReady)
        let loads = await asr.loadedURLs
        XCTAssertEqual(loads, [whisper, whisper, whisper])
        await pipeline.unload()
    }

    func testAutomaticClassicRoutingSurvivesVoiceRefresh() async {
        let calls = Calls(); let asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let classic = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
        let ultra = URL(fileURLWithPath: "/asr-parakeet-ultra", isDirectory: true)
        await pipeline.prepare(PipelineFiles(asr: classic, translation: files.translation, voices: [:], translationModel: .index9B, ultra: ultra), memorySaving: false)
        XCTAssertTrue(pipeline.isReady)
        await pipeline.preloadRecognition(source: nil)
        let preloaded = await asr.loadedURLs
        XCTAssertEqual(preloaded, [classic])
        await pipeline.updateVoices([.english: classic])
        await pipeline.preloadRecognition(source: .thai)
        let switched = await asr.loadedURLs
        XCTAssertEqual(switched, [classic])
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english, speakResult: false, inputMode: "test", thermal: "nominal")
        let restored = await asr.loadedURLs
        XCTAssertEqual(restored, [classic])
        XCTAssertNil(pipeline.error)
        await pipeline.updateRecognitionFiles(asr: classic, ultra: nil, omnilingual: nil)
        await pipeline.preloadRecognition(source: .russian)
        let fallback = await asr.loadedURLs
        XCTAssertEqual(fallback.last, classic, "Missing Ultra must fall back without changing the language")
    }
    func testManualRecognizerSurvivesVoiceAndPackageRefreshAndSwitchesBack() async {
        let calls = Calls(); let asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let classic = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
        let ultra = URL(fileURLWithPath: "/" + RecognitionCatalog.ultraID)
        await pipeline.prepare(PipelineFiles(asr: classic, translation: files.translation, voices: [:], translationModel: .index9B, ultra: ultra), memorySaving: false)
        await pipeline.updateRecognitionFiles(asr: classic, ultra: ultra, omnilingual: nil, preference: .whisper)
        await pipeline.preloadRecognition(source: .russian)
        await pipeline.updateVoices([.english: classic])
        await pipeline.updateRecognitionPackage(URL(fileURLWithPath: "/meta"))
        await pipeline.preloadRecognition(source: nil)
        let loaded = await asr.loadedURLs
        XCTAssertEqual(loaded, [classic, classic])
        await pipeline.updateRecognitionFiles(asr: classic, ultra: ultra, omnilingual: nil, preference: .ultra)
        await pipeline.preloadRecognition(source: .english)
        let restored = await asr.loadedURLs
        XCTAssertEqual(restored.last, ultra)
        XCTAssertNil(pipeline.error)
    }
    func testClassicWhisperPersistsThroughPackageAndVoiceRefresh() async {
        let calls = Calls(); let asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let old = URL(fileURLWithPath: "/Models/" + ModelDescriptor.turbo.id + ".bin")
        let ultra = URL(fileURLWithPath: "/" + RecognitionCatalog.ultraID)
        await pipeline.prepare(PipelineFiles(asr: old, translation: files.translation, voices: [:],
            translationModel: .index9B, ultra: ultra, recognitionPreference: .whisper), memorySaving: false)
        await pipeline.preloadRecognition(source: nil)
        await pipeline.updateVoices([.english: old])
        await pipeline.updateRecognitionPackage(URL(fileURLWithPath: "/meta"))
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, target: .english,
            speakResult: false, inputMode: "test", thermal: "nominal")
        let loaded = await asr.loadedURLs
        XCTAssertFalse(loaded.isEmpty)
        XCTAssertTrue(loaded.allSatisfy { $0 == old })
        XCTAssertEqual(pipeline.voiceFields.resolvedSource, .russian)
        XCTAssertEqual(pipeline.voiceFields.resolvedTarget, .english)
        XCTAssertNil(pipeline.error)
    }
    func testDesktopVoxPreviewInBothWindowsKeepsDirectionAndFinalizesOnlyOnce() async throws {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let local = PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .voxNexus)
        await pipeline.prepare(local, memorySaving: false)
        let languages = try XCTUnwrap(LanguagePair(.russian, .english))
        let audio = CapturedAudio(samples: Array(repeating: 0.1, count: 160_000))
        XCTAssertEqual(pipeline.recordingPreviewUnavailable(source: nil), "model")
        XCTAssertNil(pipeline.recordingPreviewUnavailable(source: nil, desktopSegments: true))
        for mode in [ConversationMode.voice, .quick] {
            await calls.reset()
            await asr.setText("Первая фраза")
            let pair = mode == .voice ? languages : nil
            let source: SpeechLanguage? = pair == nil ? .russian : nil
            let target: SpeechLanguage = pair == nil ? .english : .russian
            let previous = pipeline.voiceFields.sourceText
            let started = pipeline.beginRecordingPreview(source: source, target: target, speakResult: true,
                snapshot: { CapturedAudio(samples: Array(audio.samples[$0])) },
                resultMode: mode, desktopSegments: true, pair: pair)
            guard started else { return XCTFail("Expected desktop preview") }
            pipeline.offerRecordingBoundary(112_000, endsInSilence: true)
            for _ in 0..<2_000 where pipeline.translatedText.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
            XCTAssertEqual(pipeline.sourceText, "Первая фраза")
            XCTAssertEqual(pipeline.translatedText, "Do not add sugar")
            XCTAssertEqual(pipeline.resolvedTarget, .english)
            XCTAssertFalse(pipeline.fields(for: mode).isCompletedTranslation)
            let liveCalls = await calls.items
            XCTAssertFalse(liveCalls.contains { $0.hasPrefix("TTS:") })
            await asr.setText("Вторая фраза")
            await pipeline.runRecording(audio: audio, speechEnd: 160_000, source: source, target: target,
                speakResult: false, inputMode: mode == .quick ? "quick-dictation" : "toggle", thermal: "nominal",
                stoppedAt: ProcessInfo.processInfo.systemUptime, requestedPreview: true, fallbackReason: nil,
                pair: pair, resultMode: mode)
            XCTAssertEqual(pipeline.sourceText, "Первая фраза. Вторая фраза")
            XCTAssertTrue(pipeline.fields(for: mode).isCompletedTranslation)
            XCTAssertEqual(pipeline.samples.last?.previewBlocks, 2)
            if mode == .quick {
                XCTAssertEqual(previous, pipeline.voiceFields.sourceText)
                XCTAssertTrue(pipeline.voiceFields.isCompletedTranslation)
            }
        }
        let lengths = await asr.sampleCounts
        XCTAssertEqual(lengths, [104_000, 56_000, 104_000, 56_000])
        let directions = await mt.directions
        XCTAssertEqual(directions, Array(repeating: "ru-en", count: 4))
        await pipeline.prepare(local, memorySaving: true)
        XCTAssertEqual(pipeline.recordingPreviewUnavailable(source: .russian, desktopSegments: true), "memory-saving")
    }

    func testVerifiedPreviewWaitsForFullRecognitionThenReusesTranslationAndAudio() async {
        let calls = Calls(); let asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .index9B), memorySaving: false)
        await asr.setText("Не добавляйте сахар.")
        XCTAssertTrue(pipeline.beginRecordingPreview(source: .russian, target: .english, speakResult: true, snapshot: { _ in CapturedAudio(samples: [0.1]) }))
        pipeline.offerRecordingBoundary(32_000)
        while pipeline.voiceFields.translatedText.isEmpty { await Task.yield() }
        // Drain optional speculative TTS before blocking final ASR.
        while !(await calls.items).contains(where: { $0.hasPrefix("TTS:") }) { await Task.yield() }
        await calls.reset(); await asr.delay()
        let task = Task { await pipeline.runRecording(audio: CapturedAudio(samples: Array(repeating: 0.1, count: 48_000)), speechEnd: 16_000,
            source: .russian, target: .english, speakResult: true, inputMode: "fixture", thermal: "nominal", stoppedAt: ProcessInfo.processInfo.systemUptime,
            requestedPreview: true, fallbackReason: nil, verifyPreview: true) }
        while !(await asr.waiting) { await Task.yield() }
        let waitingEvents = await calls.items
        XCTAssertFalse(waitingEvents.contains("play"))
        await asr.resolve(); await task.value
        let events = await calls.items, counts = await asr.sampleCounts
        XCTAssertEqual(counts, [1, 48_000], "Verification must receive full recording including committed audio")
        XCTAssertEqual(events.filter { $0 == "MT" }.count, 0)
        XCTAssertEqual(events.filter { $0.hasPrefix("TTS:") }.count, 0)
        XCTAssertEqual(events.filter { $0 == "play" }.count, 1)
        XCTAssertEqual(pipeline.samples.last?.reusedPreviewBlocks, 1)
        XCTAssertEqual(pipeline.samples.last?.processingMode, "during-recording-verified")
        XCTAssertEqual(pipeline.voiceFields.timing?.recognitionSeconds, 0.2, "Include preview recognition and final verification")
        XCTAssertEqual(pipeline.voiceFields.timing?.translationSeconds, 0.2, "Include reused preview translation without timing it twice")
        XCTAssertEqual(pipeline.voiceFields.sourceText, "Не добавляйте сахар.")
        XCTAssertEqual(pipeline.voiceFields.translatedText, "Do not add sugar")
    }
    func testVerifiedPreviewDiscardsWrongPrefixAndCancellationNeverPlaysIt() async {
        for cancel in [false, true] {
            let calls = Calls(); let asr = TestASR(calls), mt = TestMT(calls), tts = TestTTS(calls)
            let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: tts, player: TestPlayer(calls))
            await pipeline.prepare(files, memorySaving: false)
            await asr.setText("Не добавляйте сахар."); await asr.delay()
            var preview = RecordingPreviewResult()
            preview.source = .russian; preview.target = .english
            preview.sourceText = "Добавляйте сахар."; preview.translatedText = "Add sugar."
            preview.translations = [RecordingPreviewBlock(source: preview.sourceText, translation: preview.translatedText)]
            preview.firstSpeech = RecordingPreviewSpeech(text: "Add sugar.", pcm: SpeechPCM(samples: [0.1], sampleRate: 22050), seconds: 0.1)
            let task = Task { await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english,
                inputMode: "fixture", thermal: "nominal", preview: preview, verifyPreview: true) }
            while !(await asr.waiting) { await Task.yield() }
            if cancel { pipeline.cancel() }
            await asr.resolve(); await task.value
            let events = await calls.items
            XCTAssertFalse(events.contains("TTS:Add sugar."))
            if cancel {
                XCTAssertFalse(events.contains("play")); XCTAssertEqual(pipeline.samples.last?.status, "cancelled")
            } else {
                XCTAssertEqual(pipeline.voiceFields.translatedText, "Do not add sugar")
                XCTAssertEqual(pipeline.voiceFields.sourceText, "Не добавляйте сахар.")
                XCTAssertEqual(pipeline.samples.last?.retranslatedParts, 1)
            }
        }
    }
    func testEmptyRegeneratedPartCannotPlayOnlyTheCachedPrefix() async {
        let calls = Calls(); let asr = TestASR(calls), mt = TestMT(calls)
        await asr.setText("Hello. First. Second. Third. Do not pay."); await mt.setText("")
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        var preview = RecordingPreviewResult()
        preview.source = .russian; preview.target = .english
        preview.translations = [RecordingPreviewBlock(source: "Hello. First.", translation: "Cached prefix."),
            RecordingPreviewBlock(source: "Second. Third.", translation: "Middle."),
            RecordingPreviewBlock(source: "Pay.", translation: "Wrong.")]
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english,
            inputMode: "fixture", thermal: "nominal", preview: preview, verifyPreview: true)
        let events = await calls.items
        XCTAssertFalse(events.contains("play"))
        XCTAssertEqual(pipeline.samples.last?.status, "failed")
    }
    func testPreviewFinalizationReusesPrefixAndPreparedAudioWithoutDuplicateHistory() async throws {
        let calls = Calls(); let asr = TestASR(calls); await asr.setText("Не добавляйте сахар.")
        let mt = TestMT(calls), tts = TestTTS(calls)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: tts, player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .index9B), memorySaving: false)
        XCTAssertTrue(pipeline.beginRecordingPreview(source: .russian, target: .english, speakResult: true,
            snapshot: { range in CapturedAudio(samples: Array(repeating: 0.1, count: range.count)) }))
        pipeline.offerRecordingBoundary(32_000)
        // Finalize immediately: drain must include the pending preview without playing during capture.
        await pipeline.runRecording(audio: CapturedAudio(samples: Array(repeating: 0.1, count: 48_000)), speechEnd: 16_000,
            source: .russian, target: .english, speakResult: true, inputMode: "toggle", thermal: "nominal",
            stoppedAt: ProcessInfo.processInfo.systemUptime, requestedPreview: true, fallbackReason: nil)
        let events = await calls.items
        XCTAssertEqual(events.filter { $0 == "ASR" }.count, 1)
        XCTAssertEqual(events.filter { $0 == "MT" }.count, 1)
        XCTAssertEqual(events.filter { $0.hasPrefix("TTS:") }.count, 1)
        XCTAssertEqual(events.filter { $0 == "play" }.count, 1)
        XCTAssertEqual(pipeline.voiceFields.sourceText, "Не добавляйте сахар.")
        XCTAssertTrue(pipeline.textFields.sourceText.isEmpty)
        XCTAssertEqual(pipeline.samples.last?.processingMode, "during-recording")
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
        let entries = try await archive.list()
        XCTAssertEqual(entries.filter { $0.kind == .translation }.count, 1)
        XCTAssertEqual(entries.filter { $0.kind == .originalRecording }.count, 1)
        let recording = try XCTUnwrap(entries.first { $0.kind == .originalRecording })
        let url = try await archive.copyAudio(recording.id, into: root.appendingPathComponent("share"))
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(Double(file.length) / file.processingFormat.sampleRate, 3, accuracy: 0.1)
        XCTAssertFalse(pipeline.isBusy); XCTAssertFalse(pipeline.isRecordingPreview)
    }
    func testClearingDuringEarlyAudioArchiveAbortsDraftAfterFieldsAreReset() async {
        let calls = Calls(); let archive = BlockingPreviewArchive()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .index9B), memorySaving: false)
        await pipeline.run(audio: nil, text: "Warmup", source: .russian, target: .english, inputMode: "text", thermal: "nominal")
        await archive.block()
        var prefix = RecordingPreviewResult()
        prefix.source = .russian; prefix.target = .english
        prefix.sourceText = "Первая фраза."; prefix.translatedText = "First sentence."
        prefix.firstSpeech = RecordingPreviewSpeech(text: "First sentence.", pcm: SpeechPCM(samples: [0.1], sampleRate: 22050), seconds: 0.1)
        let job = Task { await pipeline.run(audio: CapturedAudio(samples: []), source: .russian, target: .english, inputMode: "fixture", thermal: "nominal", preview: prefix) }
        while !(await archive.waiting) { await Task.yield() }
        pipeline.clearFields(in: .voice)
        await archive.release(); await job.value
        let aborted = await archive.aborted
        XCTAssertTrue(aborted)
        XCTAssertTrue(pipeline.voiceFields.sourceText.isEmpty)
        XCTAssertEqual(pipeline.samples.last?.status, "cancelled")
    }
    func testPreparedPrefixPlaysWhileFinalTranslationIsStillPending() async {
        let calls = Calls(); let asr = TestASR(calls); let mt = TestMT(calls); let tts = TestTTS(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: tts, player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .index9B), memorySaving: false)
        await pipeline.run(audio: nil, text: "Warmup", source: .russian, target: .english, inputMode: "text", thermal: "nominal")
        await calls.reset(); await mt.delay()
        var prefix = RecordingPreviewResult()
        prefix.source = .russian; prefix.target = .english
        prefix.sourceText = "Первая фраза."; prefix.translatedText = "First sentence."
        prefix.firstSpeech = RecordingPreviewSpeech(text: "First sentence.", pcm: SpeechPCM(samples: [0.1], sampleRate: 22050), seconds: 0.1)
        let task = Task { await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english,
            inputMode: "fixture", thermal: "nominal", preview: prefix) }
        while !(await mt.waiting) { await Task.yield() }
        for _ in 0..<30 { await Task.yield() }
        let beforeTail = await calls.items
        XCTAssertEqual(beforeTail.filter { $0 == "play" }.count, 1, "Cached prefix must not wait for the final translation")
        XCTAssertTrue(pipeline.isSpeaking)
        await mt.resolve(); await task.value
        let events = await calls.items
        XCTAssertEqual(events.filter { $0 == "play" }.count, 2)
        XCTAssertFalse(events.contains("TTS:First sentence."), "Cached prefix must not be synthesized twice")
        XCTAssertEqual(pipeline.voiceFields.translatedText, "First sentence. Do not add sugar")
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
    }
    func testDesktopCancelRestoresPreviousVoiceTurnAndAudio() async throws {
        let calls = Calls(), asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let local = PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .voxNexus)
        await pipeline.prepare(local, memorySaving: false)
        let clip = CapturedAudio(samples: Array(repeating: 0.1, count: 16_000))
        await pipeline.run(audio: clip, source: .russian, target: .english, speakResult: false, inputMode: "toggle",
            thermal: "nominal", originalRecording: clip)
        XCTAssertTrue(pipeline.voiceFields.isCompletedTranslation)
        await asr.setText("Другая запись")
        XCTAssertTrue(pipeline.beginRecordingPreview(source: .russian, target: .english, speakResult: false,
            snapshot: { CapturedAudio(samples: Array(repeating: 0.1, count: $0.count)) }, desktopSegments: true))
        pipeline.offerRecordingBoundary(112_000)
        for _ in 0..<2_000 where pipeline.translatedText.isEmpty { try await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertEqual(pipeline.sourceText, "Другая запись")
        pipeline.cancel()
        for _ in 0..<2_000 where pipeline.isBusy { try await Task.sleep(nanoseconds: 1_000_000) }
        XCTAssertFalse(pipeline.isBusy)
        XCTAssertTrue(pipeline.hasOriginalRecording)
        XCTAssertTrue(pipeline.voiceFields.isCompletedTranslation)
        XCTAssertEqual(pipeline.voiceFields.sourceText, "Не добавляйте сахар")
        XCTAssertEqual(pipeline.samples.count, 1)
    }

    func testCancelPreviewDrainsBeforeNextRequest() async {
        let calls = Calls(); let asr = TestASR(calls); await asr.setText("Hello.")
        let mt = TestMT(calls); await mt.delay()
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .qwen9B), memorySaving: false)
        XCTAssertTrue(pipeline.beginRecordingPreview(source: .russian, target: .english, speakResult: false, snapshot: { _ in CapturedAudio(samples: [0.1]) }))
        pipeline.offerRecordingBoundary(32_000)
        while !(await mt.waiting) { await Task.yield() }
        pipeline.cancel()
        XCTAssertTrue(pipeline.isBusy)
        await mt.resolve()
        for _ in 0..<100 where pipeline.isBusy { await Task.yield() }
        XCTAssertFalse(pipeline.isBusy); XCTAssertFalse(pipeline.isRecordingPreview)
        XCTAssertTrue(pipeline.voiceFields.translatedText.isEmpty)
    }

    func testIndex2BUltraPreviewRemainsOptInAndManual() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let ultra = URL(fileURLWithPath: "/synthetic/" + RecognitionCatalog.ultraID, isDirectory: true)
        let chosen = PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .index2B, ultra: ultra, recognitionPreference: .ultra)
        await pipeline.prepare(chosen, memorySaving: false, recognitionLanguage: .english)
        XCTAssertEqual(pipeline.recordingPreviewUnavailable(source: .english), "model")
        pipeline.experimentalUltraPreviewOverlap = true
        XCTAssertNil(pipeline.recordingPreviewUnavailable(source: .english))
        XCTAssertEqual(pipeline.recordingPreviewUnavailable(source: nil), "model")
        XCTAssertEqual(pipeline.recordingPreviewUnavailable(source: .thai), "model")
        XCTAssertTrue(pipeline.beginRecordingPreview(source: .english, target: .russian, speakResult: false, snapshot: { _ in CapturedAudio(samples: []) }))
        pipeline.cancel()
        await pipeline.unload()
        XCTAssertFalse(pipeline.isRecordingPreview)
        XCTAssertFalse(pipeline.isBusy)
    }

    func testPreviewUnavailableWithMemorySavingOrOtherRecognizer() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .qwen9B), memorySaving: true)
        XCTAssertEqual(pipeline.recordingPreviewUnavailable(source: .russian), "memory-saving")
        XCTAssertFalse(pipeline.beginRecordingPreview(source: .russian, target: .english, speakResult: false, snapshot: { _ in CapturedAudio(samples: []) }))
    }
    func testLargeModelTextDoesNotLoadASRAndKeepsTranslationWarm() async throws {
        let calls = Calls()
        let backend = TestMT(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: backend, speech: TestTTS(calls), player: TestPlayer(calls))
        let large = PipelineFiles(asr: files.asr, translation: URL(fileURLWithPath: "/index"), voices: [:], translationModel: .index9B)
        await pipeline.prepare(large, memorySaving: false)
        let prepared = await calls.items
        XCTAssertFalse(prepared.contains("loadASR"))
        await pipeline.run(audio: nil, text: "Привет", source: .russian, target: .english, speakResult: false, inputMode: "text", thermal: "nominal")
        let actual = await calls.items
        XCTAssertEqual(actual, ["loadMT", "MT"])
        let models = await backend.loadedModels
        XCTAssertEqual(models, [.index9B])
        XCTAssertEqual(pipeline.samples.last?.translationModelID, TranslationModel.index9B.rawValue)
        XCTAssertEqual(pipeline.samples.last?.memorySaving, false)
        await pipeline.run(audio: nil, text: "Ещё одна фраза", source: .russian, target: .english, speakResult: false, inputMode: "text", thermal: "nominal")
        let reused = await calls.items
        XCTAssertEqual(reused, ["loadMT", "MT", "MT"])
        XCTAssertNil(pipeline.samples.last?.mtLoadSeconds)
        let inputs = await backend.translatedInputs
        XCTAssertEqual(inputs, ["Привет", "Ещё одна фраза"])
    }
    func testLargeModelVoiceReusesASRTranslationAndTTSAcrossTurns() async {
        let calls = Calls()
        let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let large = PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .index9B)
        await pipeline.prepare(large, memorySaving: false)
        let audio = CapturedAudio(samples: [0.1, 0.2])
        for _ in 0..<2 {
            await pipeline.run(audio: audio, source: .russian, target: .english, speakResult: true, inputMode: "toggle", thermal: "nominal")
        }
        let actual = await calls.items
        XCTAssertEqual(actual.filter { $0 == "loadMT" }.count, 1)
        XCTAssertEqual(actual.filter { $0 == "loadASR" }.count, 1)
        XCTAssertEqual(actual.filter { $0 == "loadTTS:en" }.count, 1)
        XCTAssertEqual(actual.filter { $0 == "play" }.count, 2)
        XCTAssertFalse(actual.contains("unloadMT"))
        XCTAssertNil(pipeline.samples.last?.mtLoadSeconds)
    }

    func testMemoryPressureReleasesIdleRecognizerWithoutUnpreparingTranslation() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let large = PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .index9B)
        await pipeline.prepare(large, memorySaving: false)
        await pipeline.preloadRecognition(source: .russian)
        await calls.reset()
        let handled = await pipeline.relieveMemoryPressure()
        XCTAssertTrue(handled)
        XCTAssertTrue(pipeline.isReady)
        XCTAssertFalse(pipeline.isBusy)
        let released = await calls.items
        XCTAssertEqual(released, ["unloadASR"])
        await pipeline.run(audio: CapturedAudio(samples: [0.1, 0.2]), source: .russian, target: .english, speakResult: true, inputMode: "toggle", thermal: "nominal")
        let events = await calls.items
        XCTAssertTrue(events.contains("loadASR"))
        XCTAssertFalse(events.contains("loadMT"))
        XCTAssertTrue(events.contains("play"))
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
        XCTAssertEqual(pipeline.samples.last?.memorySaving, false)
    }

    func testMemoryPressureWaitsForActiveRecognitionAndCoalescesWarnings() async {
        let calls = Calls(), asr = TestASR(Calls())
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .index9B), memorySaving: false)
        await asr.delay()
        let job = Task { await pipeline.run(audio: CapturedAudio(samples: [0.1, 0.2]), source: .russian, target: .english, speakResult: true, inputMode: "toggle", thermal: "nominal") }
        while !(await asr.waiting) { await Task.yield() }
        let first = await pipeline.relieveMemoryPressure()
        let second = await pipeline.relieveMemoryPressure()
        XCTAssertTrue(first && second)
        let before = await asr.calls.items
        XCTAssertFalse(before.contains("unloadASR"))
        await asr.resolve()
        await job.value
        let after = await asr.calls.items
        XCTAssertEqual(after.filter { $0 == "unloadASR" }.count, 1)
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
        XCTAssertTrue(pipeline.isReady)
    }

    func testMemoryPressureDuringTranslationPreservesResultAndPlayback() async {
        let calls = Calls(), mt = TestMT(Calls())
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .index9B), memorySaving: false)
        await mt.delay()
        let job = Task { await pipeline.run(audio: CapturedAudio(samples: [0.1, 0.2]), source: .russian, target: .english, speakResult: true, inputMode: "toggle", thermal: "nominal") }
        while !(await mt.waiting) { await Task.yield() }
        // Schedule recovery while the translation backend is still in flight.
        let pressure = Task { await pipeline.relieveMemoryPressure() }
        await Task.yield()
        await mt.resolve()
        await job.value
        let handled = await pressure.value
        XCTAssertTrue(handled)
        XCTAssertTrue(pipeline.isReady)
        XCTAssertEqual(pipeline.voiceFields.translatedText, "Do not add sugar")
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
        let events = await calls.items
        XCTAssertTrue(events.contains("unloadASR"))
        XCTAssertTrue(events.contains("play"))
    }

    func testChangingTranslationFileReleasesOldContextBeforeLoadingNewOne() async {
        let calls = Calls()
        let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await calls.reset()
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: URL(fileURLWithPath: "/another-mt"), voices: [:]), memorySaving: false)
        let actual = await calls.items
        XCTAssertEqual(actual, ["unloadMT", "loadMT"])
    }

    func testRecognitionEngineSwitchKeepsTranslatorWarmAndReusesCurrentRecognizer() async {
        let calls = Calls(), recognition = TestASR(Calls())
        let pipeline = ConversationPipeline(asr: recognition, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let whisper = URL(fileURLWithPath: "/whisper.bin"), omni = URL(fileURLWithPath: "/omni", isDirectory: true)
        await pipeline.prepare(PipelineFiles(asr: whisper, translation: whisper, voices: [:], translationModel: .qwen9B, omnilingual: omni), memorySaving: false)
        await calls.reset()
        for source in [SpeechLanguage.russian, .lang_ban, .lang_ban, .russian] {
            await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: source, target: .english, speakResult: false, inputMode: "toggle", thermal: "nominal")
            XCTAssertNil(pipeline.error)
        }
        let loaded = await recognition.loadedURLs
        XCTAssertEqual(loaded, [whisper, omni, whisper])
        let mt = await calls.items
        XCTAssertEqual(mt, ["MT", "MT", "MT", "MT"])
    }

    func testRecognitionDownloadCanBeAttachedAfterPreparation() async {
        let calls = Calls(), recognition = TestASR(Calls())
        let pipeline = ConversationPipeline(asr: recognition, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let whisper = URL(fileURLWithPath: "/whisper.bin"), omni = URL(fileURLWithPath: "/omni", isDirectory: true)
        await pipeline.prepare(PipelineFiles(asr: whisper, translation: whisper, voices: [:], translationModel: .qwen9B), memorySaving: false)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .lang_ban, target: .english, speakResult: false, inputMode: "toggle", thermal: "nominal")
        XCTAssertEqual(pipeline.error, RecognitionError.downloadRequired.localizedDescription)
        await pipeline.updateRecognitionPackage(omni)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .lang_ban, target: .english, speakResult: false, inputMode: "toggle", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        let loaded = await recognition.loadedURLs; XCTAssertEqual(loaded, [omni])
    }

    func testNewTextLanguageCompletesWithoutAttemptingMissingVoice() async throws {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .qwen9B), memorySaving: false)
        await calls.reset()
        await pipeline.run(audio: nil, text: "Hello", source: .english,
                           target: try XCTUnwrap(SpeechLanguage(rawValue: "nrm")), speakResult: true, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertFalse(pipeline.translatedText.isEmpty)
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
        XCTAssertEqual(pipeline.speechNotice, "Для этого языка пока доступен перевод без озвучки.")
        let actual = await calls.items
        XCTAssertFalse(actual.contains("play"))
        XCTAssertFalse(actual.contains(where: { $0.hasPrefix("loadTTS:") }))
    }

    func testAllLanguagesLoadTheirVoiceAndSharedPackageStillSwitchesLanguage() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let shared = URL(fileURLWithPath: "/shared-multilingual")
        let voices = Dictionary(uniqueKeysWithValues: SpeechLanguage.allCases.map { ($0, shared) })
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: voices, voiceModelIDs: [.thai: "wayu-prosody"], translationModel: .index9B), memorySaving: false)
        for target in SpeechLanguage.allCases.filter({ TranslationLanguage.details($0).connected(to: .index9B) }) {
            await calls.reset()
            await pipeline.run(audio: nil, text: "Hello", source: target == .english ? .russian : .english, target: target, inputMode: "text", thermal: "nominal")
            XCTAssertNil(pipeline.error, target.rawValue)
            XCTAssertEqual(pipeline.samples.last?.voiceModelID, target == .thai ? "wayu-prosody" : "shared-multilingual")
            let actual = await calls.items
            XCTAssertTrue(actual.contains("loadTTS:" + target.rawValue), target.rawValue)
            XCTAssertTrue(actual.contains("play"), target.rawValue)
        }
        await pipeline.updateVoices([:])
        await calls.reset(); await pipeline.replay()
        XCTAssertNotNil(pipeline.error)
        let afterRemoval = await calls.items
        XCTAssertTrue(afterRemoval.isEmpty, "Removing a shared package must not reuse its cached voice")
    }
    func testNewVoicesDoNotEnableImplicitTargetOutsideRussianEnglish() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: nil, text: "Bonjour", source: .french, inputMode: "text", thermal: "nominal")
        XCTAssertNotNil(pipeline.error)
        let actual = await calls.items
        XCTAssertTrue(actual.isEmpty)
    }
    private let files = PipelineFiles(asr: URL(fileURLWithPath: "/asr"), translation: URL(fileURLWithPath: "/mt"), russianVoice: URL(fileURLWithPath: "/ru"), englishVoice: URL(fileURLWithPath: "/en"))
    func testDisabledHistoryStillTranslatesAndPlaysWithoutArchiveWarnings() async throws {
        let calls = Calls()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        await archive.setRecording(text: false, audio: false)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: nil, text: "Привет", source: .russian, speakResult: true, inputMode: "text", thermal: "nominal")
        let actual = await calls.items
        XCTAssertTrue(actual.contains("MT")); XCTAssertTrue(actual.contains("play"))
        XCTAssertEqual(pipeline.translatedText, "Do not add sugar")
        XCTAssertNil(pipeline.lastHistoryID); XCTAssertNil(pipeline.archiveWarning); XCTAssertNil(pipeline.error)
        let entries = try await archive.list(); XCTAssertTrue(entries.isEmpty)
    }
    func testExplicitThirdLanguageTargetIsArchivedAndNotSpokenWithWrongVoice() async throws {
        let calls = Calls(); let mt = TestMT(calls)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: nil, text: "Bonjour", source: .french, target: .japanese, inputMode: "text", thermal: "nominal")
        let directions = await mt.directions
        XCTAssertEqual(directions, ["fr-ja"])
        XCTAssertEqual(pipeline.resolvedTarget, .japanese)
        XCTAssertEqual(pipeline.samples.last?.target, .japanese)
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
        let entries = try await archive.list()
        XCTAssertEqual(entries.first?.source, .french)
        XCTAssertEqual(entries.first?.target, .japanese)
        let actual = await calls.items
        XCTAssertEqual(actual, ["MT"])
        XCTAssertNil(pipeline.error)
        await pipeline.replay()
        XCTAssertNotNil(pipeline.error)
        let afterReplay = await calls.items
        XCTAssertEqual(afterReplay, ["MT"])
    }
    func testTextTranslationWithoutAnyRecognitionPackage() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: nil, translation: files.translation, voices: [:], translationModel: .index9B), memorySaving: false)
        XCTAssertTrue(pipeline.isReady)
        await pipeline.run(audio: nil, text: "Не добавляйте сахар", source: .russian, target: .english, inputMode: "text", thermal: "nominal")
        XCTAssertEqual(pipeline.translatedText, "Do not add sugar")
        XCTAssertNil(pipeline.error)
        let actual = await calls.items
        XCTAssertFalse(actual.contains("loadASR"))
        XCTAssertTrue(actual.contains("MT"))
    }
    func testUltraOnlyPackageRunsRecognitionTranslationAndSpeech() async {
        let calls = Calls(); let asr = TestASR(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let ultra = URL(fileURLWithPath: "/models/" + RecognitionCatalog.ultraID)
        await pipeline.prepare(PipelineFiles(asr: nil, translation: files.translation, voices: files.voices, translationModel: .index9B, ultra: ultra, recognitionPreference: .ultra), memorySaving: false)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, inputMode: "toggle", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.translatedText, "Do not add sugar")
        let urls = await asr.loadedURLs
        XCTAssertEqual(urls, [ultra])
        let actual = await calls.items
        XCTAssertTrue(actual.contains("play"))
    }
    func testTranslationWithoutVoiceThenInstallingVoiceEnablesReadback() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, russianVoice: nil, englishVoice: nil), memorySaving: false)
        await calls.reset()
        await pipeline.run(audio: nil, text: "bonjour", source: .french, target: .english, inputMode: "text", thermal: "nominal")
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
        XCTAssertNotNil(pipeline.speechNotice)
        var actual = await calls.items
        XCTAssertEqual(actual, ["MT"])
        await pipeline.updateVoices(russian: nil, english: files.englishVoice)
        await calls.reset(); await pipeline.replay()
        actual = await calls.items
        XCTAssertEqual(actual, ["loadTTS:en", "TTS:Do not add sugar", "play"])
    }
    func testExplicitSourceBypassesDetectionForTextAndSpeech() async {
        let calls = Calls(); let asr = TestASR(calls)
        let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .index9B), memorySaving: false)
        await pipeline.run(audio: nil, text: "12345", source: .english, target: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.resolvedSource, .english)
        await asr.detect(.japanese)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .english, target: .russian, speakResult: false, inputMode: "voice", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.resolvedSource, .english)
        let directions = await mt.directions
        XCTAssertEqual(directions, ["en-ru", "en-ru"])
        let events = await calls.items
        XCTAssertTrue(events.contains("ASR"))
        XCTAssertFalse(events.contains("ASR:auto"))
    }
    func testAutomaticUsesSelectedTargetForSpeechAndTextAndHistory() async throws {
        let calls = Calls(); let asr = TestASR(calls); let mt = TestMT(calls)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: files.voices, translationModel: .index9B), memorySaving: false)
        await calls.reset(); await asr.detect(.lang_fi)
        await asr.setText("Hyvää huomenta, missä rautatieasema on?")
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, target: .russian, speakResult: false, inputMode: "audio-file", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.resolvedSource, .lang_fi); XCTAssertEqual(pipeline.resolvedTarget, .russian)
        await pipeline.run(audio: nil, text: "Hello, where is the railway station?", source: nil, target: .french, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.resolvedTarget, .french)
        let directions = await mt.directions
        XCTAssertEqual(directions, ["fi-ru", "en-fr"])
        let entries = try await archive.list()
        XCTAssertEqual(entries.map(\.target), [.french, .russian])
        XCTAssertEqual(entries.map(\.source), [.english, .lang_fi])
    }
    func testAutomaticSameLanguageKeepsTextWithoutTranslationInference() async {
        let calls = Calls(); let asr = TestASR(calls); let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        let text = "Здравствуйте, где находится железнодорожный вокзал?"
        await pipeline.run(audio: nil, text: text, source: nil, target: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.translatedText, text)
        XCTAssertEqual(pipeline.textFields.timing?.translationSeconds, 0)
        let events = await calls.items
        XCTAssertTrue(events.isEmpty)
    }
    func testAutomaticModelResolvesAfterSpeechDetectionAndPreservesResolverAcrossVoiceUpdates() async throws {
        let calls = Calls(); let asr = TestASR(calls); let mt = TestMT(calls)
        await asr.detect(.german); await asr.setText("Guten Morgen")
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let automatic = PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .voxNexus,
            translationResolver: { source, target in
                XCTAssertEqual(source, .german); XCTAssertEqual(target, .english)
                return TranslationInstallation(model: .index9B, url: URL(fileURLWithPath: "/compact"))
            })
        await pipeline.prepare(automatic, memorySaving: false)
        await pipeline.updateVoices(russian: nil, english: nil)
        await calls.reset()
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, target: .english, speakResult: false, inputMode: "voice", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        let models = await mt.loadedModels
        XCTAssertEqual(models, [.voxNexus, .index9B])
        let events = await calls.items
        XCTAssertLessThan(try XCTUnwrap(events.firstIndex(of: "unloadMT")), try XCTUnwrap(events.firstIndex(of: "loadMT")))
        XCTAssertEqual(pipeline.samples.last?.translationModelID, TranslationModel.index9B.rawValue)
    }
    func testManualVoxRoutesDetectedSpeechAndReturnsToVoxForText() async {
        let calls = Calls(); let asr = TestASR(calls); let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let initial = PipelineFiles(asr: files.asr, translation: URL(fileURLWithPath: "/vox"), voices: [:],
            translationModel: .voxNexus, translationResolver: { source, target in
                guard let choice = VoxNexus.modelForPair(source: source, target: target)
                else { throw PipelineError.modelLanguageUnavailable }
                return TranslationInstallation(model: choice, url: URL(fileURLWithPath: choice == .voxNexus ? "/vox" : "/index"))
            })
        await pipeline.prepare(initial, memorySaving: false)
        await asr.detect(.lang_fi)
        await asr.setText("Hyvää huomenta")
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, target: .english,
                           speakResult: false, inputMode: "voice", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        XCTAssertEqual(pipeline.samples.last?.translationModelID, TranslationModel.index9B.rawValue)
        await pipeline.run(audio: nil, text: "Доброе утро", source: .russian, target: .english,
                           speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        let loaded = await mt.loadedModels
        XCTAssertEqual(loaded, [.voxNexus, .index9B, .voxNexus])
        XCTAssertEqual(pipeline.samples.last?.translationModelID, TranslationModel.voxNexus.rawValue)
    }

    func testColdAutomaticTextSkipsOnlyTheSpeculativeLoadInBothWindows() async {
        let initial = PipelineFiles(asr: nil, translation: URL(fileURLWithPath: "/vox"), voices: [:],
            translationModel: .voxNexus, translationResolver: { source, target in
                let model = try XCTUnwrap(VoxNexus.modelForPair(source: source, target: target))
                return TranslationInstallation(model: model, url: URL(fileURLWithPath: model == .index9B ? "/index" : "/vox"))
            })
        for mode in [ConversationMode.text, .quick] {
            for deferred in [false, true] {
                let calls = Calls(), mt = TestMT(calls)
                let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
                await pipeline.prepare(initial, memorySaving: false, resultMode: mode, deferUntilTextDetection: deferred)
                XCTAssertTrue(pipeline.isReady)
                let warmup = await mt.loadedModels
                XCTAssertEqual(warmup, deferred ? [] : [.voxNexus])
                for text in ["Juna Berliiniin lähtee huomenna klo 07:45.", "Поезд до Москвы отправится завтра в 07:45."] {
                    await pipeline.run(audio: nil, text: text, source: nil, target: .english, speakResult: false,
                        inputMode: "text", thermal: "nominal", resultMode: mode)
                    XCTAssertNil(pipeline.fields(for: mode).error)
                    XCTAssertTrue(pipeline.fields(for: mode).isCompletedTranslation)
                }
                let loaded = await mt.loadedModels
                XCTAssertEqual(loaded, deferred ? [.index9B, .voxNexus] : [.voxNexus, .index9B, .voxNexus])
                await pipeline.unload()
            }
        }
    }

    func testColdAutomaticTextReportsLoadFailureAndRetries() async {
        let calls = Calls(), mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let url = URL(fileURLWithPath: "/vox")
        let initial = PipelineFiles(asr: nil, translation: url, voices: [:], translationModel: .voxNexus,
            translationResolver: { _, _ in TranslationInstallation(model: .voxNexus, url: url) })
        await mt.rejectNextLoad()
        await pipeline.prepare(initial, memorySaving: false, resultMode: .quick, deferUntilTextDetection: true)
        for attempt in 1...2 {
            await pipeline.run(audio: nil, text: "Где находится железнодорожный вокзал?", source: nil,
                target: .english, speakResult: false, inputMode: "text", thermal: "nominal", resultMode: .quick)
            XCTAssertEqual(pipeline.quickFields.error, attempt == 1 ? PipelineError.modelLoad.localizedDescription : nil)
            XCTAssertEqual(pipeline.quickFields.isCompletedTranslation, attempt == 2)
            XCTAssertFalse(pipeline.isBusy)
        }
        let loaded = await mt.loadedModels
        XCTAssertEqual(loaded, [.voxNexus, .voxNexus])
    }

    func testAutomaticModelResolvesAfterTextDetectionAndSwitchesBack() async {
        let calls = Calls(); let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: nil, translation: files.translation, voices: [:], translationModel: .voxNexus,
            translationResolver: { source, _ in TranslationInstallation(model: source == .german ? .index9B : .voxNexus,
                url: URL(fileURLWithPath: source == .german ? "/compact" : "/vox")) }), memorySaving: false)
        await pipeline.run(audio: nil, text: "Guten Morgen, wo befindet sich der Bahnhof?", source: nil, target: .english, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error); XCTAssertEqual(pipeline.resolvedSource, .german)
        await pipeline.run(audio: nil, text: "Где находится железнодорожный вокзал?", source: nil, target: .english, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        let models = await mt.loadedModels
        XCTAssertEqual(models, [.voxNexus, .index9B, .voxNexus])
    }
    func testDisablingAutoKeepsThePreparedManualModel() async {
        let calls = Calls(); let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: nil, translation: files.translation, voices: [:], translationModel: .voxNexus,
            translationResolver: { _, _ in XCTFail("Manual mode must not resolve another model"); return TranslationInstallation(model: .index9B, url: try XCTUnwrap(self.files.translation)) }), memorySaving: false)
        pipeline.updateTranslationResolver(nil)
        await pipeline.run(audio: nil, text: "Hyvää huomenta", source: .lang_fi, target: .english, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertEqual(pipeline.error, PipelineError.modelLanguageUnavailable.localizedDescription)
        let models = await mt.loadedModels
        XCTAssertEqual(models, [.voxNexus])
    }
    func testAutomaticPreviewResolvesTheDetectedPairAndKeepsItsModelForFinalization() async throws {
        let calls = Calls(); let asr = TestASR(calls); let mt = TestMT(calls)
        await asr.detect(.german); await asr.setText("Guten Morgen.")
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .index9B,
            translationResolver: { _, _ in TranslationInstallation(model: .voxNexus, url: URL(fileURLWithPath: "/compact")) }), memorySaving: false)
        XCTAssertTrue(pipeline.beginRecordingPreview(source: nil, target: .english, speakResult: false, snapshot: { range in CapturedAudio(samples: Array(repeating: 0.1, count: range.count)) }))
        pipeline.offerRecordingBoundary(32_000)
        for _ in 0..<200 where pipeline.voiceFields.translatedText.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertFalse(pipeline.voiceFields.translatedText.isEmpty)
        await pipeline.runRecording(audio: CapturedAudio(samples: Array(repeating: 0.1, count: 32_000)), speechEnd: 16_000, source: nil, target: .english,
            speakResult: false, inputMode: "voice", thermal: "nominal", stoppedAt: ProcessInfo.processInfo.systemUptime,
            requestedPreview: true, fallbackReason: nil)
        XCTAssertNil(pipeline.error)
        let models = await mt.loadedModels
        XCTAssertEqual(models, [.index9B, .voxNexus])
        XCTAssertEqual(pipeline.samples.last?.translationModelID, TranslationModel.voxNexus.rawValue)
    }
    func testAutomaticUnsupportedModelPairStopsBeforeTranslation() async {
        let calls = Calls(); let asr = TestASR(calls); await asr.detect(.lang_ban)
        let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, target: .russian, speakResult: false, inputMode: "voice", thermal: "nominal")
        XCTAssertEqual(pipeline.error, PipelineError.modelLanguageUnavailable.localizedDescription)
        let events = await calls.items
        XCTAssertEqual(events, ["loadASR", "ASR:auto"])
    }
    func testAutomaticRejectsLanguageOutsideRussianEnglishPair() async {
        let calls = Calls(); let asr = TestASR(calls); await asr.detect(.french)
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, inputMode: "toggle", thermal: "nominal")
        XCTAssertNotNil(pipeline.error)
        let actual = await calls.items
        XCTAssertEqual(actual, ["loadASR", "ASR:auto"])
    }
    func testAudioRunsFullPipelineInOrder() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, inputMode: "hold", thermal: "nominal")
        let actual = await calls.items
        XCTAssertEqual(actual, ["loadASR", "ASR", "MT", "loadTTS:en", "TTS:Do not add sugar", "play"])
        XCTAssertEqual(pipeline.sourceText, "Не добавляйте сахар")
        XCTAssertEqual(pipeline.translatedText, "Do not add sugar")
    }


    func testExplicitParagraphDiagnosticCount() {
        XCTAssertEqual(ParagraphTranslation.nonemptyLineCount(in: ""), 0)
        XCTAssertEqual(ParagraphTranslation.nonemptyLineCount(in: "  \n　\r\n"), 0)
        XCTAssertEqual(ParagraphTranslation.nonemptyLineCount(in: "One. Two. Three."), 1)
        let source = "标题\n\n 第一段。\r\n　第二段。\n\n"
        XCTAssertEqual(ParagraphTranslation.nonemptyLineCount(in: source), 3)
        XCTAssertEqual(ParagraphTranslation.nonemptyLineCount(in: source), ParagraphTranslation(source)?.parts.count)
    }

    func testHardParagraphsPreservedInTextAndQuickWithOneHistoryEntryEach() async throws {
        let calls = Calls(), mt = TestMT(Calls())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        let original = "Первый абзац.\n\n　Второй абзац.\r\nТретий абзац."
        let expected = "Do not add sugar\n\nDo not add sugar\nDo not add sugar"
        for mode: ConversationMode in [.text, .quick] {
            await pipeline.run(audio: nil, text: original, source: .russian, speakResult: false, inputMode: "text", thermal: "nominal", resultMode: mode)
            XCTAssertEqual(mode == .quick ? pipeline.quickFields.translatedText : pipeline.textFields.translatedText, expected)
        }
        let inputs = await mt.translatedInputs
        XCTAssertEqual(inputs, [original, "Первый абзац.", "Второй абзац.", "Третий абзац.", original, "Первый абзац.", "Второй абзац.", "Третий абзац."])
        let entries = try await archive.list()
        XCTAssertEqual(entries.count, 2)
        XCTAssertTrue(entries.allSatisfy { $0.text?.translation == expected })
        XCTAssertNil(ParagraphTranslation("A single paragraph. With sentences."))
        let unicode = try XCTUnwrap(ParagraphTranslation("One\u{2029}Two\n \nThree"))
        XCTAssertEqual(unicode.join(["A","B","C"]), "A\nB\n\nC")
        let context = try XCTUnwrap(ParagraphTranslation("Библиотека открывается в девять утра.\n\nВ воскресенье она не работает.\nБилет стоит 12 долларов."))
        let complete = "The library opens at 9 a.m. But it's not open on Sundays. The price of a ticket is 12 dollars."
        XCTAssertEqual(context.contextual(complete), "The library opens at 9 a.m.\n\nBut it's not open on Sundays.\nThe price of a ticket is 12 dollars.")
        let merged = try XCTUnwrap(ParagraphTranslation("Первый текст. Второе предложение.\n\nОна открыта."))
        let whole = "The first text includes the second sentence. It is open."
        XCTAssertNil(merged.contextual(whole))
        XCTAssertEqual(merged.align(whole, anchors: ["The first text. The second sentence.", "She is open."]),
            "The first text includes the second sentence.\n\nIt is open.")
        let sensors = try XCTUnwrap(ParagraphTranslation("Датчик A измеряет температуру. Его нужно проверять утром.\n\nДатчик B измеряет давление, и его нужно проверять вечером."))
        let flat = "Sensor A measures temperature and should be checked in the morning. Sensor B measures pressure. It should be checked in the evening."
        let correct = "Sensor A measures temperature and should be checked in the morning.\n\nSensor B measures pressure. It should be checked in the evening."
        XCTAssertNil(sensors.contextual(flat), "equal total sentence counts may hide a displaced boundary")
        XCTAssertNil(sensors.contextual("Sensor A measures temperature and should be checked in the morning. Sensor B measures pressure.\n\nIt should be checked in the evening."))
        XCTAssertEqual(sensors.align(flat, anchors: ["Sensor A measures temperature. It must be checked in the morning.", "Sensor B measures pressure and must be checked in the evening."]), correct)
        XCTAssertEqual(sensors.contextual("Sensor A measures temperature. It should be checked in the morning. Sensor B measures pressure and should be checked in the evening."),
                       "Sensor A measures temperature. It should be checked in the morning.\n\nSensor B measures pressure and should be checked in the evening.")
        let noMarkers = try XCTUnwrap(ParagraphTranslation("Первый датчик измеряет температуру. Его нужно проверять утром.\n\nВторой датчик измеряет давление, и его нужно проверять вечером."))
        XCTAssertNil(noMarkers.contextual("The first sensor measures temperature and should be checked in the morning. The second sensor measures pressure. It should be checked in the evening."))
    }

    func testNumberedHeadingRestorationWithoutRepeatedTranslation() throws {
        let source = "公告 5201。图书馆开放。\n\n公告 5202。车站关闭。\n\n公告 5203。公园开放。"
        let plan = try XCTUnwrap(ParagraphTranslation(source))
        let a = "Объявление 5201: библиотека открыта."
        let b = "Объявление 5202: станция закрыта."
        let c = "Объявление 5203. Парк открыт."
        let whole = a + "\n" + b + " " + c
        XCTAssertEqual(plan.contextual(whole), [a,b,c].joined(separator: "\n\n"))
        // These are intentionally ambiguous, not a basis for inferred breaks.
        for bad in [
            a + " " + c + " " + b,
            a + " " + b.replacingOccurrences(of: "Объявление", with: "Доклад") + " " + c,
            a + " " + b + " " + c + " Ссылка 5202.",
            String(a.dropLast()) + " и " + b + " " + c,
            a + " " + b + " Объявление 5203:",
            a + " " + b + " Объявление 5203.5 Парк открыт."
        ] { XCTAssertNil(plan.contextual(bad), bad) }
        let ambiguous = try XCTUnwrap(ParagraphTranslation(source.replacingOccurrences(of: "车站关闭。", with: "车站5201关闭。")))
        XCTAssertNil(ambiguous.contextual(a + " " + b + " " + c))
    }

    func testTypedTextSkipsRecognition() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: nil, text: "Это не мой чемодан", source: .russian, inputMode: "text", thermal: "nominal")
        let actual = await calls.items
        XCTAssertEqual(actual, ["MT", "loadTTS:en", "TTS:Do not add sugar", "play"])
        XCTAssertEqual(pipeline.sourceText, "Это не мой чемодан")
    }
    func testClearingSourceCancelsPendingTranslationWithoutRefillingFields() async {
        let calls = Calls(), mt = TestMT(Calls())
        await mt.delay()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        let running = Task { await pipeline.run(audio: nil, text: "текст", source: .russian, inputMode: "text", thermal: "nominal") }
        while !(await mt.waiting) { await Task.yield() }
        pipeline.clearFields(in: .text)
        await mt.resolve(); await running.value
        XCTAssertEqual(pipeline.sourceText, "")
        XCTAssertEqual(pipeline.translatedText, "")
        XCTAssertNil(pipeline.resolvedSource)
        XCTAssertFalse(pipeline.isBusy)
        let actual = await calls.items
        XCTAssertFalse(actual.contains("play"))
    }
    func testClearingBothFieldsPreservesHistoryAndWarmModels() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root), calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "Без сахара", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        pipeline.clearFields(in: .text)
        XCTAssertEqual(pipeline.sourceText, "")
        XCTAssertEqual(pipeline.translatedText, "")
        pipeline.clearFields(in: .text)
        XCTAssertEqual(pipeline.translatedText, "")
        XCTAssertNil(pipeline.resolvedTarget)
        XCTAssertNil(pipeline.lastHistoryID)
        XCTAssertTrue(pipeline.isReady)
        let entries = try await archive.list()
        XCTAssertEqual(entries.count, 1)
        await calls.reset(); await pipeline.replay()
        let replay = await calls.items
        XCTAssertTrue(replay.isEmpty)
        await pipeline.run(audio: nil, text: "Новая фраза", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        pipeline.clearFields(in: .text)
        XCTAssertEqual(pipeline.sourceText, "")
        let actual = await calls.items
        XCTAssertEqual(actual, ["MT"])
    }
    func testVoiceAndTextFieldsStayIndependentAndReplayUsesChosenTab() async throws {
        let calls = Calls(), mt = TestMT(Calls()), tts = TestTTS(Calls())
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await mt.setText("Voice result")
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, speakResult: false, inputMode: "toggle", thermal: "nominal")
        XCTAssertEqual(pipeline.fields(for: .voice).translatedText, "Voice result")
        XCTAssertEqual(pipeline.fields(for: .text).translatedText, "")
        await mt.setText("Text result")
        await pipeline.run(audio: nil, text: "Напечатано", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertEqual(pipeline.fields(for: .voice).sourceText, "Не добавляйте сахар")
        XCTAssertEqual(pipeline.fields(for: .voice).translatedText, "Voice result")
        XCTAssertEqual(pipeline.fields(for: .text).sourceText, "Напечатано")
        XCTAssertEqual(pipeline.fields(for: .text).translatedText, "Text result")
        await pipeline.replay(mode: .voice)
        let spoken = await tts.texts
        XCTAssertEqual(spoken, ["Voice result"])
        pipeline.clearFields(in: .voice)
        XCTAssertEqual(pipeline.fields(for: .voice).sourceText, "")
        XCTAssertEqual(pipeline.fields(for: .voice).translatedText, "")
        XCTAssertEqual(pipeline.fields(for: .text).translatedText, "Text result")
        pipeline.clearFields(in: .text)
        XCTAssertEqual(pipeline.fields(for: .text).sourceText, "")
        XCTAssertEqual(pipeline.fields(for: .text).translatedText, "")
    }
    func testCancelledTranslationNeverReachesSpeakerAndUnloadJoins() async {
        let calls = Calls(); let mt = TestMT(calls); await mt.delay()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        let running = Task { await pipeline.run(audio: nil, text: "текст", source: .russian, inputMode: "text", thermal: "nominal") }
        while !(await mt.waiting) { await Task.yield() }
        pipeline.cancel()
        await pipeline.run(audio: nil, text: "новый", source: .english, inputMode: "text", thermal: "nominal")
        let freeing = Task { await pipeline.unload() }
        for _ in 0..<50 { await Task.yield() }
        let early = await calls.items
        XCTAssertEqual(early, ["MT"], "Cancelled native calls must drain before freeing models or starting another operation")
        await mt.resolve(); await running.value; await freeing.value
        let final = await calls.items
        XCTAssertFalse(final.contains("play")); XCTAssertTrue(final.contains("unloadMT"))
        XCTAssertEqual(pipeline.translatedText, ""); XCTAssertFalse(pipeline.isReady)
        XCTAssertEqual(pipeline.samples.last?.status, "cancelled")
    }
    func testMemorySavingUnloadsBeforeLoadingNextHeavyModel() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: true); await calls.reset()
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .english, inputMode: "toggle", thermal: "nominal")
        let actual = await calls.items
        XCTAssertEqual(actual, ["loadASR", "ASR", "unloadASR", "loadMT", "MT", "unloadMT", "loadTTS:ru", "TTS:Do not add sugar", "play"])
    }

    func testFailedVoiceSwitchReloadsOriginalVoice() async {
        let calls = Calls(); let tts = TestTTS(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: tts, player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "текст", source: .russian, inputMode: "text", thermal: "nominal")
        await tts.fail(.russian)
        await pipeline.run(audio: nil, text: "text", source: .english, inputMode: "text", thermal: "nominal")
        XCTAssertNotNil(pipeline.error)
        await tts.fail(nil); await calls.reset()
        await pipeline.run(audio: nil, text: "текст", source: .russian, inputMode: "text", thermal: "nominal")
        let actual = await calls.items
        XCTAssertEqual(actual, ["MT", "loadTTS:en", "TTS:Do not add sugar", "play"])
    }

    func testNextSpeechIsPreparedDuringPlaybackAndQueueIsBounded() async {
        let calls = Calls(); let mt = TestMT(calls); let tts = TestTTS(calls); let player = BlockingPlayer()
        await mt.setText(String(repeating: "Another short sentence. ", count: 20))
        let second = expectation(description: "Second PCM while first playback is blocked")
        await tts.expectSecond(second)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: player)
        await pipeline.prepare(files, memorySaving: false)
        let job = Task { await pipeline.run(audio: nil, text: "текст", source: .russian, inputMode: "text", thermal: "nominal") }
        await fulfillment(of: [second], timeout: 3)
        let buffered = await tts.texts
        XCTAssertEqual(buffered.count, 2)
        XCTAssertLessThanOrEqual(buffered.first?.count ?? 1000, 90)
        XCTAssertEqual(player.count, 1)
        player.release(); await job.value
        let all = await tts.texts
        XCTAssertEqual(all.joined(separator: " "), String(repeating: "Another short sentence. ", count: 20).trimmingCharacters(in: .whitespaces))
        XCTAssertEqual(player.count, all.count)
    }

    func testCancelJoinsPrefetchAndDiscardsIncompleteAudio() async throws {
        let calls = Calls(); let mt = TestMT(calls); let tts = TestTTS(calls); let player = BlockingPlayer()
        await mt.setText(String(repeating: "Another sentence. ", count: 20)); await tts.enableDelay()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: tts, player: player, archive: archive)
        await pipeline.prepare(files, memorySaving: false)
        let job = Task { await pipeline.run(audio: nil, text: "текст", source: .russian, inputMode: "text", thermal: "nominal") }
        while !(await tts.waiting) { await Task.yield() }
        pipeline.cancel()
        let unload = Task { await pipeline.unload() }
        for _ in 0..<30 { await Task.yield() }
        XCTAssertTrue(pipeline.isBusy)
        let before = await calls.items; XCTAssertFalse(before.contains("unloadTTS"))
        await tts.resolveDelayed(); await job.value; await unload.value
        let entries = try await archive.list()
        XCTAssertEqual(entries.count, 1); XCTAssertNotNil(entries.first?.text); XCTAssertFalse(entries.first?.hasAudio ?? true)
        XCTAssertEqual(player.count, 1)
        XCTAssertEqual(pipeline.samples.last?.status, "cancelled")
    }

    func testAutomaticSpeechRoutesEachReplyAndArchivesActualDirection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let calls = Calls(); let asr = TestASR(calls); let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await asr.detect(.english)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, inputMode: "toggle", thermal: "nominal")
        await asr.detect(.russian)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, inputMode: "toggle", thermal: "nominal")
        let actual = await calls.items; let directions = await mt.directions
        XCTAssertEqual(actual.filter { $0.hasPrefix("ASR") }, ["ASR:auto", "ASR:auto"])
        XCTAssertEqual(directions, ["en-ru", "ru-en"])
        XCTAssertEqual(actual.filter { $0.hasPrefix("loadTTS") }, ["loadTTS:ru", "loadTTS:en"])
        XCTAssertEqual(pipeline.samples.map(\.source), [.english, .russian])
        XCTAssertEqual(pipeline.samples.map(\.voiceModelID), ["ru", "en"])
        let entries = try await archive.list()
        XCTAssertEqual(entries.map(\.source), [.russian, .english])
        XCTAssertTrue(entries.allSatisfy(\.hasAudio))
    }
    func testFailedDetectionDoesNotTranslateOrCreateHistory() async throws {
        let calls = Calls(); let asr = TestASR(calls); await asr.failDetection()
        let pipeline = ConversationPipeline(asr: asr, translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, inputMode: "toggle", thermal: "nominal")
        let actual = await calls.items
        XCTAssertFalse(actual.contains("MT")); XCTAssertFalse(actual.contains("play"))
        XCTAssertNil(pipeline.lastHistoryID); XCTAssertNotNil(pipeline.error)
        XCTAssertNil(pipeline.samples.last?.source)
        XCTAssertNil(pipeline.samples.last?.voiceModelID)
    }
    func testAutomaticTextUsesOppositeLanguageInBothDirectionsWithoutASR() async {
        let calls = Calls()
        let mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: nil, text: "Hello, where is the railway station?", source: nil, speakResult: false, inputMode: "text", thermal: "nominal")
        await pipeline.run(audio: nil, text: "Здравствуйте, где находится железнодорожный вокзал?", source: nil, speakResult: false, inputMode: "text", thermal: "nominal")
        XCTAssertNil(pipeline.error)
        let directions = await mt.directions
        XCTAssertEqual(directions, ["en-ru", "ru-en"])
        XCTAssertEqual(pipeline.samples.map(\.languageMode), ["auto", "auto"])
        let actual = await calls.items
        XCTAssertEqual(actual, ["MT", "MT"])
        await calls.reset()
        await pipeline.run(audio: nil, text: "12345", source: nil, inputMode: "text", thermal: "nominal")
        XCTAssertNotNil(pipeline.error)
        let unknown = await calls.items
        XCTAssertTrue(unknown.isEmpty)
    }
    func testPauseResumeAndRateDoNotRegenerateSpeechAndCancelClearsPause() async {
        let calls = Calls(); let player = BlockingPlayer()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: player)
        await pipeline.prepare(files, memorySaving: false)
        let read = Task { await pipeline.readAloud("Hello", language: .english) }
        while player.continuation == nil { await Task.yield() }
        pipeline.toggleSpeechPause()
        XCTAssertTrue(pipeline.isSpeechPaused)
        XCTAssertTrue(pipeline.isSpeaking)
        XCTAssertTrue(pipeline.isBusy)
        pipeline.setPlaybackSpeed(.oneAndHalf)
        XCTAssertEqual(pipeline.playbackSpeed.rawValue, 1.5)
        XCTAssertEqual(player.rate, 1.5)
        XCTAssertEqual(player.pauses, 1)
        pipeline.toggleSpeechPause()
        XCTAssertFalse(pipeline.isSpeechPaused)
        XCTAssertEqual(player.resumes, 1)
        XCTAssertEqual(player.count, 1, "Resume must not start PCM from the beginning")
        pipeline.toggleSpeechPause()
        pipeline.cancel(); await read.value
        XCTAssertFalse(pipeline.isSpeechPaused)
        XCTAssertFalse(pipeline.isSpeaking)
        XCTAssertFalse(pipeline.isBusy)
        let actual = await calls.items
        XCTAssertEqual(actual.filter { $0.hasPrefix("TTS:") }, ["TTS:Hello"])
        pipeline.toggleSpeechPause()
        XCTAssertFalse(pipeline.isSpeechPaused, "Idle playback cannot be paused")
    }

    func testSpeechWaitingIndicatorEndsAtPlaybackAndResetsOnCancellation() async throws {
        for cancelWhileWaiting in [false, true] {
            let calls = Calls(), speech = TestTTS(Calls()), player = BlockingPlayer()
            await speech.enableFirstDelay()
            let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: speech, player: player)
            await pipeline.prepare(files, memorySaving: false)
            let read = Task { await pipeline.readAloud("Hello", language: .english) }
            for _ in 0..<1000 {
                if await speech.waiting { break }
                try await Task.sleep(for: .milliseconds(1))
            }
            let waiting = await speech.waiting
            XCTAssertTrue(waiting)
            XCTAssertTrue(pipeline.isWaitingForSpeech)
            if cancelWhileWaiting { pipeline.cancel() }
            await speech.resolveDelayed()
            if !cancelWhileWaiting {
                for _ in 0..<1000 {
                    if player.continuation != nil { break }
                    try await Task.sleep(for: .milliseconds(1))
                }
                XCTAssertNotNil(player.continuation)
                XCTAssertTrue(pipeline.isSpeaking)
                XCTAssertFalse(pipeline.isWaitingForSpeech)
                pipeline.cancel()
            }
            await read.value
            XCTAssertFalse(pipeline.isBusy)
            XCTAssertFalse(pipeline.isWaitingForSpeech)
        }
    }

    func testSpeechStateRemainsStoppableDuringPlaybackAndClearsAfterCancel() async {
        let calls = Calls(); let player = BlockingPlayer()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: player)
        await pipeline.prepare(files, memorySaving: false)
        let read = Task { await pipeline.readAloud("Hello", language: .english) }
        while player.continuation == nil { await Task.yield() }
        XCTAssertTrue(pipeline.isSpeaking)
        pipeline.cancel(); await read.value
        XCTAssertFalse(pipeline.isSpeaking); XCTAssertFalse(pipeline.isBusy)
    }

    func testLargeTextProgressRejectsLateEventsAndClearsOnCancel() async {
        let calls = Calls(); let mt = TestMT(calls); await mt.delay()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        let run = Task { await pipeline.run(audio: nil, text: String(repeating: "я", count: 1500), source: .russian, speakResult: false, inputMode: "text", thermal: "nominal") }
        while !(await mt.waiting) { await Task.yield() }
        var work = TranslationWork(pieces: [String(repeating: "я", count: 500), String(repeating: "я", count: 1000)])
        let old = work.progress
        work.completeCurrent(); await mt.emitProgress(work.progress)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(pipeline.translationProgress?.completedCharacters, 500)
        await mt.emitProgress(old)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(pipeline.translationProgress?.completedCharacters, 500, "Out-of-order events must not rewind the bar")
        pipeline.cancel()
        await mt.emitProgress(work.progress)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertNil(pipeline.translationProgress)
        await mt.resolve(); await run.value
        XCTAssertNil(pipeline.translationProgress)
        XCTAssertTrue(pipeline.translatedText.isEmpty)
    }

    func testProgressThresholdAndCompletionCleanup() async {
        for count in [249, 250, 999, 1000] {
            let calls = Calls(); let mt = TestMT(calls); await mt.delay()
            let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
            await pipeline.prepare(files, memorySaving: false)
            let run = Task { await pipeline.run(audio: nil, text: String(repeating: "я", count: count), source: .russian, speakResult: false, inputMode: "text", thermal: "nominal") }
            while !(await mt.waiting) { await Task.yield() }
            XCTAssertEqual(pipeline.translationProgress != nil, count >= 250)
            XCTAssertEqual(pipeline.usesPartialTranslationPresentation, count >= 250)
            await mt.resolve(); await run.value
            XCTAssertNil(pipeline.translationProgress)
            XCTAssertEqual(pipeline.translatedText, "Do not add sugar")
        }
    }

    func testTextOnlySavesTextAndSpeaksOnlyWhenRequested() async throws {
        let calls = Calls()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        let before = await calls.items
        XCTAssertEqual(before, ["MT"])
        let entries = try await archive.list()
        XCTAssertEqual(entries.first?.text?.translation, "Do not add sugar")
        XCTAssertFalse(entries.first?.hasAudio ?? true)
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
        await pipeline.replay()
        let after = await calls.items
        XCTAssertEqual(after, ["MT", "loadTTS:en", "TTS:Do not add sugar", "play"])
    }

    func testSpeechCanTranslateSilentlyThenPlayOnRequest() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, speakResult: false, inputMode: "hold", thermal: "nominal")
        let before = await calls.items
        XCTAssertTrue(before.contains("MT")); XCTAssertFalse(before.contains("play"))
        XCTAssertFalse(before.contains(where: { $0.hasPrefix("TTS:") }))
        await pipeline.replay()
        let after = await calls.items
        XCTAssertEqual(after.filter { $0 == "MT" }.count, 1); XCTAssertTrue(after.contains("play"))
    }

    func testOriginalSpeechUsesCurrentInputAndDoesNotReplaceTranslation() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false)
        await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal")
        await calls.reset()
        await pipeline.readAloud("Изменённый оригинал", language: .russian)
        let originalCalls = await calls.items
        XCTAssertEqual(originalCalls, ["loadTTS:ru", "TTS:Изменённый оригинал", "play"])
        XCTAssertEqual(pipeline.sourceText, "текст")
        XCTAssertEqual(pipeline.translatedText, "Do not add sugar")
        await pipeline.replay()
        let allCalls = await calls.items
        XCTAssertEqual(allCalls.suffix(3), ["loadTTS:en", "TTS:Do not add sugar", "play"])
        XCTAssertFalse(allCalls.contains("MT"))
        XCTAssertEqual(pipeline.samples.count, 1)
    }
    func testColdReadAloudNeedsOnlyVoiceAndAllowsLaterLocalTranslation() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        let voice = PipelineFiles(asr: nil, translation: nil, voices: [.russian: URL(fileURLWithPath: "/ru")])
        await pipeline.prepare(voice, memorySaving: false, resultMode: .text)
        await pipeline.readAloud("Привет", language: .russian, mode: .text, archiveOriginal: true)
        let read = await calls.items
        XCTAssertEqual(read, ["loadTTS:ru", "TTS:Привет", "play"])
        XCTAssertTrue(pipeline.preparedForOnlineVoice)
        await pipeline.prepare(files, memorySaving: false, resultMode: .text)
        XCTAssertFalse(pipeline.preparedForOnlineVoice)
        await pipeline.run(audio: nil, text: "Не добавляйте сахар", source: .russian, target: .english,
                           speakResult: false, inputMode: "text", thermal: "nominal", resultMode: .text)
        XCTAssertEqual(pipeline.textFields.translatedText, "Do not add sugar")
    }

    func testRepeatedParagraphsReuseOnlyExactIndependentTranslations() async throws {
        let mt = TestMT(Calls())
        let source = "Первая строка.\nВторая.\n\nПервая строка.\nВторая."
        let expected = "Do not add sugar\nDo not add sugar\n\nDo not add sugar\nDo not add sugar"
        for _ in 0..<2 {
            let result = try await mt.translateParagraphs(text: source, source: .russian, target: .english,
                                                          progress: { _ in }, partial: { _ in })
            XCTAssertEqual(result.text, expected)
        }
        let inputs = await mt.translatedInputs
        XCTAssertEqual(inputs, [source, "Первая строка.", "Вторая.", source, "Первая строка.", "Вторая."])
    }

    func testOriginalCanBeReadBeforeAnyTranslation() async {
        let calls = Calls()
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: TestMT(calls), speech: TestTTS(calls), player: TestPlayer(calls))
        await pipeline.prepare(files, memorySaving: false); await calls.reset()
        await pipeline.readAloud("Hello", language: .english)
        await pipeline.readAloud("  ", language: .russian)
        let actual = await calls.items
        XCTAssertEqual(actual, ["loadTTS:en", "TTS:Hello", "play"])
        XCTAssertTrue(pipeline.translatedText.isEmpty); XCTAssertTrue(pipeline.samples.isEmpty)
    }

    func testOptionalPartialsAreNotFinalResultsAndLateCallbacksAreIgnored() async throws {
        let calls = Calls(), mt = TestMT(Calls())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        pipeline.showsTranslationPartials = true
        await pipeline.prepare(files, memorySaving: false)
        await mt.delay()
        let run = Task { await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal") }
        for _ in 0..<100 { if await mt.waiting { break }; await Task.yield() }
        XCTAssertTrue(pipeline.usesPartialTranslationPresentation, "Inline progress starts before the first partial arrives")
        pipeline.showsTranslationPartials = false
        XCTAssertTrue(pipeline.usesPartialTranslationPresentation, "The running request keeps its selected presentation")
        await mt.emitPartial("unfinished")
        for _ in 0..<100 { if pipeline.textFields.partialTranslation != nil { break }; await Task.yield() }
        XCTAssertEqual(pipeline.textFields.partialTranslation, "unfinished")
        XCTAssertTrue(pipeline.textFields.translatedText.isEmpty)
        XCTAssertNil(pipeline.textFields.lastHistoryID)
        let unfinishedHistory = try await archive.list()
        XCTAssertTrue(unfinishedHistory.isEmpty)
        await mt.resolve(); await run.value
        XCTAssertFalse(pipeline.usesPartialTranslationPresentation)
        XCTAssertNil(pipeline.textFields.partialTranslation)
        XCTAssertEqual(pipeline.textFields.translatedText, TestMT.result.text)
        let completedHistory = try await archive.list()
        XCTAssertEqual(completedHistory.count, 1)
        XCTAssertEqual(completedHistory.first?.text?.translation, TestMT.result.text)
        await mt.emitPartial("late callback")
        for _ in 0..<10 { await Task.yield() }
        XCTAssertNil(pipeline.textFields.partialTranslation)
        XCTAssertEqual(pipeline.textFields.translatedText, TestMT.result.text)
        await pipeline.unload()
    }

    func testLongLocalKeyboardPreviewIsProvisionalEvenWithOptionalPartialsOff() async throws {
        let calls = Calls(), mt = TestMT(Calls())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        pipeline.showsTranslationPartials = false
        let local = PipelineFiles(asr:nil,translation:URL(fileURLWithPath:"/vox"),voices:[.russian:URL(fileURLWithPath:"/ru")],translationModel:.voxNexus)
        await pipeline.prepare(local,memorySaving:false,resultMode:.text)
        let source=String(repeating:"Please keep this original sentence. ",count:10)
        await mt.delay()
        let run=Task { await pipeline.run(audio:nil,text:source,source:.english,target:.russian,speakResult:false,inputMode:"text",thermal:"nominal",resultMode:.quick) }
        for _ in 0..<100 { if await mt.waiting { break }; await Task.yield() }
        XCTAssertTrue(pipeline.usesPartialTranslationPresentation)
        await mt.emitPartial("Предварительно")
        for _ in 0..<100 { if pipeline.quickFields.partialTranslation != nil { break }; await Task.yield() }
        XCTAssertTrue(pipeline.quickFields.isLocalTextPreview)
        XCTAssertTrue(pipeline.quickFields.isProvisionalText)
        XCTAssertEqual(pipeline.quickFields.displayedTranslation,"Предварительно")
        XCTAssertFalse(pipeline.quickFields.isCompletedTranslation)
        XCTAssertTrue(pipeline.quickFields.translatedText.isEmpty)
        let before=try await archive.list()
        XCTAssertTrue(before.isEmpty)
        let inputs=await mt.translatedInputs
        XCTAssertEqual(inputs.map { $0.trimmingCharacters(in:.whitespacesAndNewlines) },[source.trimmingCharacters(in:.whitespacesAndNewlines)])
        pipeline.cancel()
        XCTAssertFalse(pipeline.quickFields.isProvisionalText)
        await mt.emitPartial("late")
        await mt.resolve(); await run.value
        XCTAssertTrue(pipeline.quickFields.displayedTranslation.isEmpty)
        XCTAssertTrue(pipeline.textFields.displayedTranslation.isEmpty)
        let after=try await archive.list()
        XCTAssertTrue(after.isEmpty)
        await pipeline.unload()
    }

    func testPartialsAreDisplayedInVoiceModeWithoutWritingTextMode() async {
        let calls = Calls(), mt = TestMT(Calls())
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        pipeline.showsTranslationPartials = true
        await pipeline.prepare(files, memorySaving: false)
        await mt.delay()
        let run = Task { await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: false, inputMode: "voice", thermal: "nominal", resultMode: .voice) }
        for _ in 0..<100 { if await mt.waiting { break }; await Task.yield() }
        await mt.emitPartial("unfinished voice result")
        for _ in 0..<100 { if pipeline.voiceFields.partialTranslation != nil { break }; await Task.yield() }
        XCTAssertEqual(pipeline.voiceFields.displayedTranslation, "unfinished voice result")
        XCTAssertTrue(pipeline.voiceFields.translatedText.isEmpty)
        XCTAssertTrue(pipeline.textFields.displayedTranslation.isEmpty)
        XCTAssertTrue(pipeline.usesPartialTranslationPresentation)
        await mt.resolve(); await run.value
        XCTAssertFalse(pipeline.usesPartialTranslationPresentation)
        XCTAssertEqual(pipeline.voiceFields.translatedText, TestMT.result.text)
        await pipeline.unload()
    }

    func testPartialPresentationDrainsCancellationAndDoesNotLeakIntoNextRequest() async throws {
        let calls = Calls(), mt = TestMT(Calls())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: TestASR(calls), translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        pipeline.showsTranslationPartials = true
        await pipeline.prepare(files, memorySaving: false)
        await mt.delay()
        let run = Task { await pipeline.run(audio: nil, text: "текст", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal") }
        for _ in 0..<100 { if await mt.waiting { break }; await Task.yield() }
        XCTAssertTrue(pipeline.usesPartialTranslationPresentation)
        XCTAssertNotNil(pipeline.translationProgress, "Even short partial requests have progress")
        await mt.emitPartial("cancelled fragment")
        for _ in 0..<100 { if pipeline.textFields.partialTranslation != nil { break }; await Task.yield() }
        XCTAssertEqual(pipeline.textFields.partialTranslation, "cancelled fragment")
        pipeline.cancel()
        await mt.resolve(); await run.value
        XCTAssertFalse(pipeline.usesPartialTranslationPresentation)
        XCTAssertNil(pipeline.translationProgress)
        XCTAssertNil(pipeline.textFields.partialTranslation)
        XCTAssertTrue(pipeline.textFields.translatedText.isEmpty)
        let cancelledHistory = try await archive.list()
        XCTAssertTrue(cancelledHistory.isEmpty)
        pipeline.showsTranslationPartials = false
        let next = Task { await pipeline.run(audio: nil, text: "новый текст", source: .russian, speakResult: false, inputMode: "text", thermal: "nominal") }
        for _ in 0..<100 { if await mt.waiting { break }; await Task.yield() }
        XCTAssertFalse(pipeline.usesPartialTranslationPresentation)
        await mt.resolve(); await next.value
        XCTAssertEqual(pipeline.textFields.translatedText, TestMT.result.text)
        await pipeline.unload()
    }

}

// Audit 22.10 (B6): silence must fail before Auto swaps the warm translation model.
extension ConversationPipelineTests {
    func testAuditEmptySpeechDoesNotUnloadWarmModelInAuto() async throws {
        let calls = Calls(); let asr = TestASR(calls); let mt = TestMT(calls)
        await asr.detect(.german); await asr.setText("")
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let automatic = PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .voxNexus,
            translationResolver: { _, _ in TranslationInstallation(model: .index2B, url: URL(fileURLWithPath: "/compact")) })
        await pipeline.prepare(automatic, memorySaving: false)
        await calls.reset()
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: nil, target: .english, speakResult: false, inputMode: "voice", thermal: "nominal")
        XCTAssertEqual(pipeline.error, PipelineError.noSpeech.localizedDescription)
        let events = await calls.items
        XCTAssertFalse(events.contains("unloadMT"), "silence unloaded the warm model: \(events)")
    }
}

extension ConversationPipelineTests {
    private var numberedRecords: [String] {
        (1...5).map { number in
            "Confirm the current booking details before opening the doors. Reservation \(1000 + number) starts at 08:15 on April \(number), 2027. The entry fee is 31.05 euros. Please return the signed receipt to the desk beside the main entrance."
        }
    }

    func testFileRecordsAreOptInAndKeepOrder() async {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let rows = numberedRecords
        let text = rows.joined(separator: " ")
        await asr.setText(text)
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .index9B),
                               memorySaving: false, recognitionLanguage: .english, resultMode: .voice)
        let audio = CapturedAudio(samples: [0.1])
        await pipeline.run(audio: audio, source: .english, target: .russian, speakResult: false, inputMode: "audio-file", thermal: "nominal")
        let stock = await mt.translatedInputs
        XCTAssertEqual(stock, [text])
        pipeline.experimentalIndex9BFileRecords = true
        await pipeline.run(audio: audio, source: .english, target: .russian, speakResult: false, inputMode: "audio-file", thermal: "nominal")
        let inputs = await mt.translatedInputs
        XCTAssertEqual(inputs.count, 1 + rows.count)
        XCTAssertEqual(Array(inputs.dropFirst()), rows)
        XCTAssertEqual(pipeline.voiceFields.sourceText, text)
        XCTAssertEqual(pipeline.voiceFields.translatedText, Array(repeating: TestMT.result.text, count: rows.count).joined(separator: " "))
        XCTAssertEqual(pipeline.samples.last?.mtFragments, rows.count)
        XCTAssertEqual(pipeline.samples.last?.status, "completed")
        XCTAssertNil(pipeline.translationProgress)
    }
}

extension ConversationPipelineTests {
    func testFileRecordsRejectAmbiguousInputAndPreserveSeparators() throws {
        let rows = numberedRecords
        let text = rows.joined(separator: "\n\n")
        let pieces = try XCTUnwrap(FileRecordPlan.split(text))
        XCTAssertEqual(pieces.joined(), text)
        XCTAssertEqual(pieces.count, rows.count)
        XCTAssertNil(FileRecordPlan.split(String(text.dropLast())))
        XCTAssertNil(FileRecordPlan.split(rows.prefix(2).joined(separator: " ")))
        XCTAssertNil(FileRecordPlan.split("Someone read the following announcement. " + text))
        XCTAssertNil(FileRecordPlan.split(text.replacingOccurrences(of: "doors.", with: "“doors.”")))
        XCTAssertNil(FileRecordPlan.split(text.replacingOccurrences(of: "the desk", with: "the previous desk")))
        XCTAssertNil(FileRecordPlan.split(String(repeating: rows[0] + " ", count: 32) + rows[0]))
        let story = ["a red suitcase", "a black wallet", "a long coat", "a large camera"].enumerated().map { i, item in
            "At the next station on route 12, carriage 3, compartment \(i), the inspector checked the passenger list and asked the same question. After examining the baggage she found \(item). She put it beside the one from the previous station. Then she closed the door and left."
        }.joined(separator: " ")
        XCTAssertNil(FileRecordPlan.split(story))
    }

    func testFileRecordsFlagIsolatedFromOtherModesAndModels() async {
        let text = numberedRecords.joined(separator: " ")
        let audio = CapturedAudio(samples: [0.1])
        for (model, mode, speak, language) in [
            (TranslationModel.voxNexus, "audio-file", false, SpeechLanguage.english),
            (.index9B, "toggle", false, .english), (.index9B, "text", false, .english),
            (.index9B, "audio-file", true, .english), (.index9B, "audio-file", false, .russian)
        ] {
            let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
            let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
            pipeline.experimentalIndex9BFileRecords = true
            await asr.setText(text)
            await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: model),
                                   memorySaving: false, recognitionLanguage: language)
            await pipeline.run(audio: mode == "text" ? nil : audio, text: text,
                               source: language, target: language.opposite, speakResult: speak, inputMode: mode, thermal: "nominal")
            let inputs = await mt.translatedInputs
            XCTAssertEqual(inputs, [text], mode)
            XCTAssertNil(pipeline.samples.last?.fileRecordCount)
            XCTAssertEqual(pipeline.samples.last?.status, "completed")
            await pipeline.unload()
        }
    }

    func testFileRecordsReviewFormattingMultiplicityAndDateAssociation() {
        var review = FileRecordReview()
        review.inspect(source: "May 12, 2027 at 18:15. 183.50 euros.", translation: "183,50 евро. 12 мая 2027 года в 18.15.")
        review.inspect(source: "You may pay 2026 rubles. You may order twenty tickets.", translation: "Можно заплатить 2026 рублей и заказать двадцать билетов.")
        XCTAssertEqual(review.numberWarnings, 0)
        XCTAssertEqual(review.dateWarnings, 0)
        review.inspect(source: "183.50", translation: "50,183")
        review.inspect(source: "125 and 125", translation: "125")
        review.inspect(source: "April 15th, 2027, model 23", translation: "15 апреля. Модель 23 2027 года.")
        review.inspect(source: "April fifteenth, twenty twenty seven", translation: "Пятнадцатого апреля.")
        XCTAssertEqual(review.numberWarnings, 2)
        XCTAssertEqual(review.dateWarnings, 2)
    }
}

private extension TestMT {
    func finishRecord(_ text: String, waitForNext: Bool = false) {
        delayed = waitForNext
        continuation?.resume(returning: TranslationResult(text: text, firstTokenSeconds: 0.03, processingSeconds: 0.4, fragments: 2))
        continuation = nil
    }
}

extension ConversationPipelineTests {
    func testFileRecordsCancelOrFailWithoutPublishingAndRecover() async throws {
        for cancel in [true, false] {
            let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let archive = TranslationHistory(root: root)
            let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
            pipeline.experimentalIndex9BFileRecords = true
            pipeline.showsTranslationPartials = true
            let rows = numberedRecords
            let text = rows.joined(separator: " ")
            let audio = CapturedAudio(samples: [0.1])
            await asr.setText(text)
            await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .index9B),
                                   memorySaving: true, recognitionLanguage: .english, resultMode: .voice)
            await mt.delay()
            let task = Task {
                await pipeline.run(audio: audio, source: .english, target: .russian, speakResult: false,
                                   inputMode: "audio-file", thermal: "nominal")
            }
            func waitForRequest() async throws -> Bool {
                for _ in 0..<200 {
                    if await mt.waiting { return true }
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                return false
            }
            guard try await waitForRequest() else { return XCTFail("First record was not submitted") }
            await mt.finishRecord("First", waitForNext: true)
            guard try await waitForRequest() else { return XCTFail("Second record was not submitted") }
            XCTAssertEqual(pipeline.translationProgress?.totalCharacters, text.count)
            XCTAssertEqual(pipeline.translationProgress?.completedCharacters, rows[0].count + 1)
            XCTAssertEqual(pipeline.translationProgress?.completedParts, 1)
            XCTAssertEqual(pipeline.voiceFields.partialTranslation, "First")
            XCTAssertTrue(pipeline.voiceFields.translatedText.isEmpty)
            if cancel { pipeline.cancel() }
            await mt.finishRecord(cancel ? "Late answer" : "   ")
            await task.value
            XCTAssertEqual(pipeline.samples.last?.status, cancel ? "cancelled" : "failed")
            XCTAssertNil(pipeline.translationProgress)
            XCTAssertNil(pipeline.voiceFields.partialTranslation)
            XCTAssertTrue(pipeline.voiceFields.translatedText.isEmpty)
            let saved = try await archive.list()
            XCTAssertTrue(saved.isEmpty)
            let requests = await mt.translatedInputs
            XCTAssertEqual(requests, Array(rows.prefix(2)))
            await asr.setText("Please call tomorrow.")
            await pipeline.run(audio: audio, source: .english, target: .russian, speakResult: false,
                               inputMode: "audio-file", thermal: "nominal")
            XCTAssertEqual(pipeline.voiceFields.translatedText, TestMT.result.text)
            XCTAssertNil(pipeline.samples.last?.fileRecordCount)
            XCTAssertEqual(pipeline.samples.last?.status, "completed")
            await pipeline.unload()
        }
    }
}

extension ConversationPipelineTests {
    func testFileRecordsKeepSingleHistoryEntryAndAccountForNativeParts() async throws {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = TranslationHistory(root: root)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls), archive: archive)
        pipeline.experimentalIndex9BFileRecords = true
        let text = numberedRecords.joined(separator: "\n\n")
        await asr.setText(text)
        await mt.delay()
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .index9B),
                               memorySaving: false, recognitionLanguage: .english, resultMode: .voice)
        let task = Task {
            await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .english, target: .russian,
                               speakResult: false, inputMode: "audio-file", thermal: "nominal")
        }
        for _ in 0..<200 {
            if await mt.waiting { break }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        guard await mt.waiting else { return XCTFail("First record was not submitted") }
        await mt.finishRecord("First")
        await task.value
        let output = (["First"] + Array(repeating: TestMT.result.text, count: 4)).joined(separator: "\n\n")
        let entries = try await archive.list()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.text?.original, text)
        XCTAssertEqual(entries.first?.text?.translation, output)
        let sample = try XCTUnwrap(pipeline.samples.last)
        XCTAssertEqual(sample.fileRecordCount, 5)
        XCTAssertEqual(sample.mtFragments, 6)
        XCTAssertEqual(sample.firstTokenSeconds, 0.03)
        XCTAssertEqual(try XCTUnwrap(sample.mtSeconds), 1.2, accuracy: 0.0001)
        XCTAssertEqual(sample.fileRecordNumberWarnings, 5)
        XCTAssertEqual(sample.fileRecordDateWarnings, 5)
        XCTAssertEqual(sample.ttsFragments, 0)
        let data = try PipelineBenchmark.export([sample], device: "test", osVersion: "test")
        let serialized = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(serialized.contains("booking"))
        XCTAssertFalse(serialized.contains("First"))
        await pipeline.unload()
    }
}

extension ConversationPipelineTests {
    private var speedRecords: [String] {
        (0..<8).map { i in
            let action = i == 5 ? "Move" : "Do not move"
            return "Please read the reservation details before the musicians enter the hall. The reservation number is 00\(410 + i). Rehearsal starts at 08:15 on April 12, 2027. The deposit is 31.05 euros. \(action) the piano to the stage. Leave the signed seating plan on the conductor's desk before the first break."
        }
    }

    func testFileRecordsReuseOnlyExactFieldsWithinOneFile() async throws {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        let rows = speedRecords
        let text = rows.joined(separator: "\n\n")
        await asr.setText(text)
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .index9B),
                               memorySaving: false, recognitionLanguage: .english, resultMode: .voice)
        pipeline.experimentalIndex9BFileRecords = true
        for pass in 1...2 {
            await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .english, target: .russian,
                               speakResult: false, inputMode: "audio-file", thermal: "nominal")
            let sample = try XCTUnwrap(pipeline.samples.last)
            XCTAssertEqual(sample.status, "completed")
            XCTAssertEqual(sample.fileRecordCount, 8)
            let inputs = await mt.translatedInputs
            XCTAssertEqual(inputs.count, pass * 12)
            XCTAssertEqual(inputs.filter { $0.hasPrefix("The reservation") }.count, pass * 8)
            XCTAssertEqual(inputs.filter { $0.contains(". Move the piano") }.count, pass)
            XCTAssertEqual(inputs.filter { $0.contains(". Do not move the piano") }.count, pass)
            XCTAssertEqual(inputs.filter { $0.contains("conductor") }.count, pass * 2)
            XCTAssertEqual(sample.mtFragments, 12)
            XCTAssertEqual(sample.fileRecordNumberWarnings, 8)
            XCTAssertEqual(sample.fileRecordDateWarnings, 8)
            let expected = Array(repeating: TestMT.result.text, count: 4).joined(separator: " ")
            XCTAssertEqual(pipeline.voiceFields.translatedText, Array(repeating: expected, count: rows.count).joined(separator: "\n\n"))
            XCTAssertEqual(pipeline.voiceFields.sourceText, text)
        }
        await pipeline.unload()
    }
}

extension ConversationPipelineTests {
    func testFileReuseKeepsFieldsIntactAndKeysByteExact() throws {
        let input = speedRecords.joined(separator: "\n\n")
        let pieces = try XCTUnwrap(FileRecordPlan.split(input))
        let fields = FileRecordPlan.translationUnits(for: pieces)
        XCTAssertEqual(fields.map { $0.joined() }, pieces)
        XCTAssertEqual(fields.flatMap { $0 }.joined(), input)
        XCTAssertTrue(fields.allSatisfy { $0.count == 4 })
        XCTAssertTrue(fields[5][3].contains("31.05 euros. Move the piano"))
        XCTAssertTrue(fields[5][3].contains("conductor's desk"))
        XCTAssertNotEqual(FileRecordPlan.key(fields[5][3]), FileRecordPlan.key(fields[4][3]))
        XCTAssertEqual(FileRecordPlan.key("  Room 47.\n"), FileRecordPlan.key("Room 47."))
        for other in ["room 47.", "Room 047.", "Room 47!", "Room  47.", "Room 74."] {
            XCTAssertNotEqual(FileRecordPlan.key("Room 47."), FileRecordPlan.key(other))
        }
        XCTAssertNotEqual(FileRecordPlan.key("Caf\u{e9} 12"), FileRecordPlan.key("Cafe\u{301} 12"))
    }

    func testFileReusePrefersWholeRecordsWithoutSubstantialSavings() {
        let repeated = Array(repeating: speedRecords[0], count: 8)
        XCTAssertEqual(FileRecordPlan.translationUnits(for: repeated), repeated.map { [$0] })
        let distinct = speedRecords.enumerated().map { i, record in
            record.replacingOccurrences(of: "reservation details", with: "reservation details for group \(i)")
                .replacingOccurrences(of: "08:15", with: "08:1\(i)")
                .replacingOccurrences(of: "31.05", with: "31.0\(i)")
        }
        XCTAssertEqual(FileRecordPlan.translationUnits(for: distinct), distinct.map { [$0] })
    }

    func testWholeRecordReuseKeepsEveryOccurrenceWithoutExtraWork() async throws {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        pipeline.experimentalIndex9BFileRecords = true
        let rows = Array(repeating: speedRecords[0], count: 8)
        await asr.setText(rows.joined(separator: "\n"))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .index9B),
                               memorySaving: false, recognitionLanguage: .english, resultMode: .voice)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .english, target: .russian,
                           speakResult: false, inputMode: "audio-file", thermal: "nominal")
        let sample = try XCTUnwrap(pipeline.samples.last)
        let inputs = await mt.translatedInputs
        XCTAssertEqual(inputs, [rows[0]])
        XCTAssertEqual(sample.mtFragments, 1)
        XCTAssertEqual(sample.fileRecordReusedParts, 7)
        XCTAssertEqual(sample.fileRecordCount, 8)
        XCTAssertEqual(sample.mtSeconds, TestMT.result.processingSeconds)
        XCTAssertEqual(sample.firstTokenSeconds, TestMT.result.firstTokenSeconds)
        XCTAssertEqual(pipeline.voiceFields.translatedText, Array(repeating: TestMT.result.text, count: 8).joined(separator: "\n"))
        await pipeline.unload()
    }

    func testCancelledFieldNeverPublishesOrSeedsNextRequest() async throws {
        let calls = Calls(), asr = TestASR(calls), mt = TestMT(calls)
        let pipeline = ConversationPipeline(asr: asr, translator: mt, speech: TestTTS(calls), player: TestPlayer(calls))
        pipeline.experimentalIndex9BFileRecords = true
        pipeline.showsTranslationPartials = true
        await asr.setText(speedRecords.joined(separator: " "))
        await pipeline.prepare(PipelineFiles(asr: files.asr, translation: files.translation, voices: [:], translationModel: .index9B),
                               memorySaving: false, recognitionLanguage: .english, resultMode: .voice)
        let audio = CapturedAudio(samples: [0.1])
        await mt.delay()
        let task = Task {
            await pipeline.run(audio: audio, source: .english, target: .russian, speakResult: false,
                               inputMode: "audio-file", thermal: "nominal")
        }
        for index in 0...1 {
            for _ in 0..<200 {
                if await mt.waiting { break }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard await mt.waiting else { return XCTFail("No pending field request") }
            if index == 0 { await mt.finishRecord("Stale", waitForNext: true) }
        }
        XCTAssertEqual(pipeline.translationProgress?.completedParts, 0)
        XCTAssertNil(pipeline.voiceFields.partialTranslation)
        pipeline.cancel()
        await mt.finishRecord("Late")
        await task.value
        XCTAssertEqual(pipeline.samples.last?.status, "cancelled")
        XCTAssertTrue(pipeline.voiceFields.translatedText.isEmpty)
        await pipeline.run(audio: audio, source: .english, target: .russian, speakResult: false,
                           inputMode: "audio-file", thermal: "nominal")
        let inputs = await mt.translatedInputs
        XCTAssertEqual(inputs.count, 14)
        XCTAssertEqual(inputs.first, inputs[2])
        XCTAssertEqual(pipeline.samples.last?.fileRecordReusedParts, 20)
        XCTAssertFalse(pipeline.voiceFields.translatedText.contains("Stale"))
        await pipeline.unload()
    }
}
