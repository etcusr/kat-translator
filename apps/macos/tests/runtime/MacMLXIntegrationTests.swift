import XCTest
import Combine
import CryptoKit
import OfflineCore
@testable import Kat_translator

private final class MLXPartialProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var texts: [String] = []
    func receive(_ text: String) { lock.lock(); defer { lock.unlock() }; texts.append(text) }
    var values: [String] { lock.lock(); defer { lock.unlock() }; return texts }
}

final class MacMLXIntegrationTests: XCTestCase {
    func testGlossaryDefaultOffAndSavedChoice() throws {
        let suite = "kat-glossary-default-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(MacTranslationOptions.glossaryEnabled(in: defaults))
        defaults.set(true, forKey: "macExperimentalTranslationGlossary")
        XCTAssertTrue(MacTranslationOptions.glossaryEnabled(in: defaults))
        defaults.set(false, forKey: "macExperimentalTranslationGlossary")
        XCTAssertFalse(MacTranslationOptions.glossaryEnabled(in: defaults))
    }

    func testChunksDefaultOnAndPreserveExplicitChoice() throws {
        let suite = "kat-chunk-default-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(MacTranslationOptions.chunksEnabled(in: defaults))
        defaults.set(false, forKey: "macExperimentalTranslationChunks")
        XCTAssertFalse(MacTranslationOptions.chunksEnabled(in: defaults))
        defaults.set(true, forKey: "macExperimentalTranslationChunks")
        XCTAssertTrue(MacTranslationOptions.chunksEnabled(in: defaults))
    }

    func testPackagedRuntimeCancellationLimitsAndRouting() async throws {
        guard ProcessInfo.processInfo.environment["KAT_MLX_INTEGRATION"] == "1" else {
            throw XCTSkip("Explicit local-model test only")
        }
        let model: URL
        if ProcessInfo.processInfo.environment["KAT_APP_ACCEPTANCE"] == "1" { model = try mlxAcceptanceModel() }
        else { model = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["KAT_MLX_MODEL_PATH"])) }
        let resources = Bundle.main.resourceURL!
        let engine = try XCTUnwrap(kat_mlx_load(resources.path, model.path))
        let request = TranslationModel.index9B.request(text: "В этом синтетическом тесте библиотека откроется 18 октября. Можно ли вернуть книгу?", source: .russian, target: .english)
        let count = kat_mlx_count(engine, request.prefix, request.text, request.suffix)
        XCTAssertGreaterThan(count, 0) // Synthetic fixture replaces private input.
        func run(_ text: String, capacity: Int = 65536, precancel: Bool = false, during: Bool = false) -> (Int32, String) {
            let flag = kat_mlx_flag_create()!
            defer { kat_mlx_flag_free(flag) }
            if precancel { kat_mlx_flag_cancel(flag) }
            let timer = DispatchGroup()
            if during {
                timer.enter()
                DispatchQueue.global().asyncAfter(deadline: .now()+0.05) { kat_mlx_flag_cancel(flag); timer.leave() }
            }
            var out = [CChar](repeating: 0, count: capacity); var first = -1.0
            let code = kat_mlx_run(engine, request.prefix, text, request.suffix, flag, &out, out.count, &first)
            timer.wait()
            if code != 0 { XCTAssertEqual(first, -1) }
            return (code, String(cString: out))
        }
        let cancelled = run(String(repeating: "1 ", count: 2000), precancel: true)
        XCTAssertEqual(cancelled.0, 2); XCTAssertEqual(cancelled.1, "")
        let overflow = run(request.text, capacity: 2)
        XCTAssertEqual(overflow.0, 1); XCTAssertEqual(overflow.1, "")
        let clean = run(request.text)
        XCTAssertEqual(clean.0, 0)
        XCTAssertFalse(clean.1.isEmpty) // Private golden output intentionally removed.
        let cancelledDuring = run(request.text, during: true)
        XCTAssertEqual(cancelledDuring.0, 2); XCTAssertEqual(cancelledDuring.1, "")
        let reused = run(request.text)
        XCTAssertEqual(reused.0, 0); XCTAssertEqual(reused.1, clean.1)
        kat_mlx_free(engine)
        let backend = RoutedTranslationBackend()
        try await backend.load(modelURL: model, model: .index9B)
        let partials = MLXPartialProbe()
        let routed = try await backend.translate(text: request.text, source: .russian, target: .english,
                                                 progress: { _ in }, partial: { partials.receive($0) })
        XCTAssertEqual(routed.text, clean.1)
        XCTAssertNotNil(routed.firstTokenSeconds)
        let snapshots = partials.values
        XCTAssertFalse(snapshots.isEmpty, "Default Mac Index 9B must deliver partials through routed MLX")
        XCTAssertTrue(snapshots.contains { !$0.isEmpty && $0 != routed.text && routed.text.hasPrefix($0) },
                      "At least one genuine partial must precede the final translation")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(partials.values, snapshots, "No callbacks after completion")
        let cancelledPartials = MLXPartialProbe()
        do {
            _ = try await backend.translate(text: request.text, source: .russian, target: .english,
                                            progress: { _ in }, partial: {
                cancelledPartials.receive($0); backend.cancel()
            })
            XCTFail("Cancellation from a partial must abort the request")
        } catch is CancellationError { }
        XCTAssertEqual(cancelledPartials.values.count, 1)
        let afterCancel = try await backend.translate(text: request.text, source: .russian, target: .english)
        XCTAssertEqual(afterCancel.text, clean.1)
        XCTAssertEqual(cancelledPartials.values.count, 1, "Reused engine must not call an old request")
        await backend.unload()
        // MLX and the existing Thai speech frontend share the packaged interpreter.
        XCTAssertEqual(ot_wayu_frontend_init(resources.path), 1)
        var speechTokens = [Int64](repeating: 0, count: 512)
        XCTAssertGreaterThan(ot_wayu_frontend_tokens("สวัสดีครับ", &speechTokens, Int32(speechTokens.count)), 0)
        print("MAC_MLX_INTEGRATION_OK count=\(count) mtp2=true cancel=true reuse=true routed=true partials=\(snapshots.count) partialCancel=true")
    }
}

private final class ResidencyMLXProbe: TranslationBackend, @unchecked Sendable {
    let backend: MLXTranslationBackend
    private let lock = NSLock()
    private var loadCount = 0
    init(chunks: Bool) { backend = MLXTranslationBackend(chunkingEnabled: { chunks }) }
    var loads: Int { lock.lock(); defer { lock.unlock() }; return loadCount }
    private func loaded() { lock.lock(); loadCount += 1; lock.unlock() }
    func load(modelURL: URL) async throws { try await backend.load(modelURL: modelURL); loaded() }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await backend.translate(text: text, source: source, target: target)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await backend.translate(text: text, source: source, target: target, progress: progress, partial: partial)
    }
    func cancel() { backend.cancel() }
    func unload() async { await backend.unload() }
}
private final class TranslationArrivalProbe: @unchecked Sendable {
    private let lock = NSLock()
    let start = ProcessInfo.processInfo.systemUptime
    private var firstText: Double?, firstChunk: Double?
    private var last = ""
    func partial(_ value: String) { lock.lock(); defer { lock.unlock() }; if firstText == nil && !value.isEmpty { firstText = ProcessInfo.processInfo.systemUptime - start }; last = value }
    func progress(_ value: TranslationProgress) { lock.lock(); defer { lock.unlock() }; if firstChunk == nil && value.completedParts > 0 { firstChunk = ProcessInfo.processInfo.systemUptime - start } }
    var values: [String: Any] { lock.lock(); defer { lock.unlock() }; return ["firstTextSeconds": firstText ?? -1, "firstChunkSeconds": firstChunk ?? -1, "lastPartial": last] }
}
extension MacMLXIntegrationTests {
    func testResidentModelAndOptionalChunks() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["KAT_RESIDENCY_INTEGRATION"] == "1" else { throw XCTSkip("Explicit local-model residency test only") }
        let model = URL(fileURLWithPath: try XCTUnwrap(env["KAT_MLX_MODEL_PATH"]))
        let fixture = URL(fileURLWithPath: try XCTUnwrap(env["KAT_LONG_FIXTURE"]))
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [[String: Any]])
        let long = try XCTUnwrap(cases.first { $0["id"] as? String == "en-extended" }?["text"] as? String)
        var measurements: [[String: Any]] = []
        for chunks in [false, true] {
            let spy = ResidencyMLXProbe(chunks: chunks)
            let cached = RetainedTranslationBackend(base: spy, idleSeconds: 300)
            try await cached.load(modelURL: model, model: .index9B)
            _ = try await cached.translate(text: "Hello, where is the airport?", source: .english, target: .russian)
            var outputs: [String] = []
            for repetition in 0..<2 {
                let probe = TranslationArrivalProbe()
                let result = try await cached.translate(text: long, source: .english, target: .russian, progress: { probe.progress($0) }, partial: { probe.partial($0) })
                XCTAssertEqual(spy.loads, 1, "Warm requests must not reload the model")
                outputs.append(result.text)
                var row = probe.values
                row["mode"] = chunks ? "chunks" : "whole"; row["repetition"] = repetition
                row["seconds"] = ProcessInfo.processInfo.systemUptime - probe.start; row["fragments"] = result.fragments; row["output"] = result.text
                measurements.append(row)
                if chunks { XCTAssertGreaterThan(result.fragments, 1); XCTAssertEqual(row["lastPartial"] as? String, result.text) }
            }
            XCTAssertEqual(outputs[0], outputs[1])
            await cached.setIdleTimeout(0.1)
            try await Task.sleep(nanoseconds: 300_000_000)
            _ = try await cached.translate(text: "Hello", source: .english, target: .russian)
            XCTAssertEqual(spy.loads, 2, "Request after idle unload must reload automatically")
            await cached.setIdleTimeout(300)
            do {
                _ = try await cached.translate(text: long, source: .english, target: .russian, progress: { _ in }, partial: { _ in cached.cancel() })
                XCTFail("Cancelling partial translation must abort")
            } catch is CancellationError {} catch { XCTFail("Unexpected cancellation: \(error)") }
            let recovery = try await cached.translate(text: "Hello", source: .english, target: .russian)
            XCTAssertFalse(recovery.text.isEmpty)
            await cached.unload()
        }
        let out = URL(fileURLWithPath: try XCTUnwrap(env["KAT_RESIDENCY_OUTPUT"]))
        try JSONSerialization.data(withJSONObject: measurements, options: [.prettyPrinted, .sortedKeys]).write(to: out)
        print("MAC_RESIDENCY_OK warmReuse=true idleReload=true chunks=true cancellation=true")
    }
}

extension MacMLXIntegrationTests {
    func testExperimentalGlossaryPackagedRuntime() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["KAT_GLOSSARY_INTEGRATION"] == "1" else { throw XCTSkip("Explicit glossary model test only") }
        let modelURL = URL(fileURLWithPath: try XCTUnwrap(env["KAT_MLX_MODEL_PATH"]))
        let fixture = URL(fileURLWithPath: try XCTUnwrap(env["KAT_GLOSSARY_FIXTURE"]))
        let corpus = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any])
        let cases = try XCTUnwrap(corpus["cases"] as? [[String: Any]])
        let blocks = try XCTUnwrap(cases[0]["blocks"] as? [String])
        let text = blocks.joined(separator: "\n\n")
        var measurements: [[String: Any]] = []
        var baselineEnglish = ""
        for enabled in [false, true] {
            let mlx = MLXTranslationBackend(glossaryEnabled: { enabled })
            let backend = RoutedTranslationBackend(llama: mlx)
            try await backend.load(modelURL: modelURL, model: .index9B)
            let reverse = try await backend.translate(text: "The pump pushes water through the filter. Check the pump and the filter.", source: .english, target: .russian)
            if enabled { XCTAssertEqual(reverse.text, baselineEnglish, "Unsupported direction must be byte-identical") }
            else { baselineEnglish = reverse.text }
            let probe = TranslationArrivalProbe()
            let translated = try await backend.translate(text: text, source: .russian, target: .english,
                                                          progress: { probe.progress($0) }, partial: { probe.partial($0) })
            XCTAssertGreaterThan(translated.fragments, 1)
            XCTAssertEqual(probe.values["lastPartial"] as? String, translated.text)
            XCTAssertFalse(translated.text.hasPrefix("["), "Glossary JSON must not enter the result")
            var row = probe.values
            row["glossary"] = enabled; row["seconds"] = translated.processingSeconds; row["output"] = translated.text
            measurements.append(row)
            if !enabled {
                let withContext = try await backend.translate(text: text, source: .russian, target: .english,
                    document: TranslationDocument(text: text), progress: { _ in }, partial: { _ in })
                XCTAssertEqual(withContext.text, translated.text, "Document context must not enable an off glossary")
            }
            if enabled {
                let task = Task { try await backend.translate(text: text, source: .russian, target: .english) }
                try await Task.sleep(nanoseconds: 50_000_000)
                task.cancel()
                do { _ = try await task.value; XCTFail("Preparation cancellation must abort") } catch is CancellationError {}
                let recovered = try await backend.translate(text: "Добрый день!", source: .russian, target: .english)
                XCTAssertFalse(recovered.text.isEmpty)
                let document = TranslationDocument(text: text)
                for block in blocks.prefix(2) {
                    let value = try await backend.translate(text: block, source: .russian, target: .english, document: document,
                                                            progress: { _ in }, partial: { _ in })
                    XCTAssertFalse(value.text.isEmpty)
                }
            }
            await backend.unload()
        }
        let output = URL(fileURLWithPath: try XCTUnwrap(env["KAT_GLOSSARY_OUTPUT"]))
        try JSONSerialization.data(withJSONObject: measurements, options: [.prettyPrinted, .sortedKeys]).write(to: output)
        print("MAC_GLOSSARY_OK off=true on=true unsupportedPairUnchanged=true cancellation=true recovery=true document=true")
    }
}


private enum MLXAcceptanceFailure: Error {
    case invalid(String)
}

private func mlxAcceptanceRequire(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    guard condition() else { throw MLXAcceptanceFailure.invalid(message) }
}

private struct MLXAcceptanceReceipt: Decodable {
    struct ModelFile: Decodable { let bytes: Int64; let sha256: String }
    let schema: Int
    let expected_mlx_version: String
    let files: [String: String]
    let model_files: [String: ModelFile]
}

private func mlxAcceptanceSHA(_ url: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var digest = SHA256()
    while let data = try file.read(upToCount: 1024 * 1024), !data.isEmpty { digest.update(data: data) }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
}

/// The host starts AppModel before XCTest. Its data root and actual temporary directory
/// must therefore be isolated by prepare_app_acceptance.py and the disposable
/// signing sandbox, not changed in setUp() or inferred from TMPDIR alone.
private func mlxAcceptanceModel() throws -> URL {
    let env = ProcessInfo.processInfo.environment
    let root = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_HOST_ROOT"])).resolvingSymlinksInPath()
    let data = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_DATA_ROOT"])).resolvingSymlinksInPath()
    let model = URL(fileURLWithPath: try XCTUnwrap(env["KAT_MLX_MODEL_PATH"])).resolvingSymlinksInPath()
    let identifier = try XCTUnwrap(env["KAT_ACCEPTANCE_BUNDLE_ID"])
    try mlxAcceptanceRequire(identifier.hasPrefix("app.kattranslator.mlxacceptance."), "Disposable bundle ID required")
    try mlxAcceptanceRequire(Bundle.main.bundleIdentifier == identifier, "Wrong test host bundle")
    try mlxAcceptanceRequire(root.lastPathComponent.hasPrefix("KatMLXAcceptance-") &&
                             !root.pathComponents.contains("Downloads"), "Owned host outside Downloads required")
    try mlxAcceptanceRequire(data.path == root.appendingPathComponent("test-data").path, "Wrong fixture data root")
    try mlxAcceptanceRequire(ModelDownloader.root.resolvingSymlinksInPath().path == data.path, "Production data root must never be used")
    let temporary = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_TEMP_ROOT"])).resolvingSymlinksInPath()
    let containerData = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath()
    try mlxAcceptanceRequire(Array(containerData.pathComponents.suffix(3)) == ["Containers", identifier, "Data"],
                             "A unique disposable sandbox container is required")
    try mlxAcceptanceRequire(temporary.path == containerData.appendingPathComponent("tmp").path &&
                             FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path == temporary.path,
                             "Temporary exports must stay in the exact private container")
    try mlxAcceptanceRequire(model.path == root.appendingPathComponent("model").path, "Use only cloned research weights")
    let receiptURL = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_RESOURCE_RECEIPT"])).resolvingSymlinksInPath()
    try mlxAcceptanceRequire(receiptURL.path == root.appendingPathComponent("resource-freeze.json").path, "Wrong resource receipt")
    let frozenReceipt = try mlxAcceptanceSHA(receiptURL)
    try mlxAcceptanceRequire(frozenReceipt == env["KAT_ACCEPTANCE_RESOURCE_SHA256"], "Resource receipt changed after preparation")
    let receipt = try JSONDecoder().decode(MLXAcceptanceReceipt.self, from: Data(contentsOf: receiptURL))
    let version = try XCTUnwrap(env["KAT_EXPECTED_MLX_VERSION"])
    try mlxAcceptanceRequire(receipt.schema == 1 && receipt.expected_mlx_version == version, "Unexpected resource version")
    let resources = try XCTUnwrap(Bundle.main.resourceURL)
    for package in ["mlx", "mlx_metal"] {
        let relative = "IndexPython/\(package)-\(version).dist-info/METADATA"
        try mlxAcceptanceRequire(receipt.files[relative] != nil, "Missing distribution in resource receipt")
        let metadata = try String(contentsOf: resources.appendingPathComponent(relative), encoding: .utf8)
        try mlxAcceptanceRequire(("\n" + metadata).contains("\nVersion: \(version)\n"), "Packaged MLX version differs")
    }
    try mlxAcceptanceRequire(receipt.files.count >= 8 && receipt.model_files.count == 8, "Incomplete frozen resources/model")
    for (relative, expected) in receipt.files {
        try mlxAcceptanceRequire(!relative.hasPrefix("/") && !relative.split(separator: "/").contains(".."), "Invalid resource path")
        let digest = try mlxAcceptanceSHA(resources.appendingPathComponent(relative))
        try mlxAcceptanceRequire(digest == expected, "Packaged resource differs: " + relative)
    }
    for (relative, item) in receipt.model_files {
        try mlxAcceptanceRequire(!relative.contains("/") && relative != "..", "Invalid model path")
        let url = model.appendingPathComponent(relative)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        try mlxAcceptanceRequire((attributes[.size] as? NSNumber)?.int64Value == item.bytes, "Model size differs")
        let digest = try mlxAcceptanceSHA(url)
        try mlxAcceptanceRequire(digest == item.sha256, "Model hash differs: " + relative)
    }
    return model
}

private final class AcceptanceRoutedMLX: TranslationBackend, @unchecked Sendable {
    private let real = RoutedTranslationBackend()
    private let lock = NSLock()
    private var loaded = 0
    private var requestPairs: [String] = []
    private var callbacks = 0
    private func didLoad() { lock.lock(); defer { lock.unlock() }; loaded += 1 }
    private func recordRequest(_ source: SpeechLanguage, _ target: SpeechLanguage) {
        lock.lock(); defer { lock.unlock() }; requestPairs.append(source.rawValue + "->" + target.rawValue)
    }
    private func didReceivePartial() { lock.lock(); defer { lock.unlock() }; callbacks += 1 }
    var counts: (loads: Int, pairs: [String], partials: Int) {
        lock.lock(); defer { lock.unlock() }; return (loaded, requestPairs, callbacks)
    }
    func load(modelURL: URL) async throws { try await load(modelURL: modelURL, model: .index9B) }
    func load(modelURL: URL, model: TranslationModel) async throws {
        try await real.load(modelURL: modelURL, model: model); didLoad()
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: { _ in }, partial: { _ in })
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                   progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        recordRequest(source, target)
        return try await real.translate(text: text, source: source, target: target, progress: progress, partial: { [self] text in
            didReceivePartial(); partial(text)
        })
    }
    func cancel() { real.cancel() }
    func unload() async { await real.unload() }
}

private actor AcceptanceNoASR: ASRBackend {
    func load(modelURL: URL) async throws { XCTFail("Text acceptance must not load ASR"); throw MLXAcceptanceFailure.invalid("ASR load") }
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        XCTFail("Text acceptance must not recognize audio"); throw MLXAcceptanceFailure.invalid("ASR inference")
    }
    nonisolated func cancel() {}
    func unload() async {}
}
private actor AcceptanceNoSpeech: SpeechSynthesisBackend {
    func load(directory: URL, language: SpeechLanguage) async throws { XCTFail("Text acceptance must not load TTS"); throw MLXAcceptanceFailure.invalid("TTS load") }
    func synthesize(text: String) async throws -> SpeechPCM {
        XCTFail("Text acceptance must not synthesize speech"); throw MLXAcceptanceFailure.invalid("TTS inference")
    }
    nonisolated func cancel() {}
    func unload() async {}
}
@MainActor private final class AcceptanceNoPlayer: SpeechPlayback {
    func play(_ pcm: SpeechPCM) async throws { XCTFail("Text acceptance must not play audio"); throw MLXAcceptanceFailure.invalid("Audio playback") }
    func play(file: URL) async throws { XCTFail("Text acceptance must not play files"); throw MLXAcceptanceFailure.invalid("File playback") }
    func stop() {}
    func pause() {}
    func resume() {}
    func setRate(_ rate: Float) {}
}

extension MacMLXIntegrationTests {
    /// Hosted app-level acceptance of real Swift routing/native MLX. This does not
    /// claim GUI clicking, model installation, microphone or speech acceptance.
    @MainActor func testIsolatedAppModelTranslationLifecycle() async throws {
        guard ProcessInfo.processInfo.environment["KAT_APP_ACCEPTANCE"] == "1" else {
            throw XCTSkip("Requires a disposable host prepared by prepare_app_acceptance.py")
        }
        let modelURL = try mlxAcceptanceModel() // Fail before any inference on a wrong/stale host.
        let defaults = UserDefaults.standard
        let keys = ["automaticSpeechText", "historyRecordText", "historyRecordAudio", "automaticLanguage"]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        for key in keys { defaults.set(false, forKey: key) }
        let translator = AcceptanceRoutedMLX()
        let pipeline = ConversationPipeline(asr: AcceptanceNoASR(), translator: translator,
                                            speech: AcceptanceNoSpeech(), player: AcceptanceNoPlayer())
        let app = AppModel(session: pipeline)
        let oldLanguages = app.languages
        let oldAuto = app.packages.autoTranslation
        let oldSelected = app.packages.selectedTranslation
        defer {
            app.languages = oldLanguages
            app.packages.selectTranslation(oldSelected); app.packages.setAutoTranslation(oldAuto)
            for (key, value) in saved {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        app.packages.setAutoTranslation(false)
        app.packages.selectTranslation(.index9B)
        app.selectInputMode(.text)
        let files = PipelineFiles(asr: nil, translation: modelURL, voices: [:], translationModel: .index9B)
        do {
            await pipeline.prepare(files, memorySaving: false, resultMode: .text)
            try mlxAcceptanceRequire(pipeline.isReady && !pipeline.isBusy, "Actual MLX preparation failed")
            XCTAssertEqual(translator.counts.loads, 1)
            let russian = "Библиотека откроется 18 октября. Можно ли вернуть книгу?"
            app.languages = LanguageSelection(sourceID: "ru", targetID: "en", automaticRequested: false)
            await app.synchronizeRecognition()
            await app.translateText(russian)
            let first = pipeline.textFields.translatedText
            XCTAssertFalse(first.isEmpty); XCTAssertNotEqual(first, russian)
            XCTAssertTrue(first.contains("18"))
            XCTAssertEqual(pipeline.textFields.resolvedSource, .russian)
            XCTAssertEqual(pipeline.textFields.resolvedTarget, .english)
            XCTAssertNil(pipeline.textFields.error)
            XCTAssertNotNil(pipeline.textFields.timing)
            XCTAssertFalse(pipeline.isBusy)
            app.languages = LanguageSelection(sourceID: "en", targetID: "ru", automaticRequested: false)
            await app.synchronizeRecognition()
            await app.translateText("The library opens at 10:00 on Monday.")
            XCTAssertFalse(pipeline.textFields.translatedText.isEmpty)
            XCTAssertTrue(pipeline.textFields.translatedText.contains("10"))
            XCTAssertEqual(pipeline.textFields.resolvedSource, .english)
            XCTAssertEqual(pipeline.textFields.resolvedTarget, .russian)
            XCTAssertNil(pipeline.textFields.error)
            XCTAssertEqual(translator.counts.loads, 1, "Direction changes must reuse the prepared model")

            let partialArrived = expectation(description: "Real MLX partial reached AppModel text fields")
            var cancellationRequested = false
            let observation = pipeline.$textFields.sink { fields in
                guard !cancellationRequested, let text = fields.partialTranslation, !text.isEmpty else { return }
                cancellationRequested = true
                Task { @MainActor in
                    XCTAssertTrue(pipeline.isBusy, "Cancellation must happen during generation")
                    app.cancel()
                    partialArrived.fulfill()
                }
            }
            let cancellation = Task {
                await app.translateText(String(repeating:
                    "The library remains open during maintenance. The engineers inspect the cooling system, measure the water temperature and record every result before starting the next test. ", count: 8))
            }
            await fulfillment(of: [partialArrived], timeout: 30)
            if !cancellationRequested { app.cancel() }
            await cancellation.value
            observation.cancel()
            XCTAssertTrue(cancellationRequested)
            XCTAssertFalse(pipeline.isBusy)
            XCTAssertTrue(pipeline.isReady)
            XCTAssertNil(pipeline.textFields.partialTranslation)
            XCTAssertNil(pipeline.textFields.error)
            let partialCount = translator.counts.partials
            try await Task.sleep(for: .milliseconds(150))
            XCTAssertEqual(translator.counts.partials, partialCount, "No callbacks after cancellation drains")
            XCTAssertNil(pipeline.textFields.partialTranslation)

            app.languages = LanguageSelection(sourceID: "ru", targetID: "en", automaticRequested: false)
            await app.synchronizeRecognition()
            await app.translateText(russian)
            XCTAssertEqual(pipeline.textFields.translatedText, first, "Cancelled work must not contaminate reuse")
            XCTAssertEqual(translator.counts.loads, 1)
            await app.unload()
            XCTAssertFalse(pipeline.isReady); XCTAssertFalse(pipeline.isBusy)
            await pipeline.prepare(files, memorySaving: false, resultMode: .text)
            try mlxAcceptanceRequire(pipeline.isReady, "Reload after explicit unload failed")
            await app.translateText(russian)
            XCTAssertEqual(pipeline.textFields.translatedText, first)
            XCTAssertEqual(translator.counts.loads, 2)
            XCTAssertTrue(translator.counts.pairs.contains("ru->en"))
            XCTAssertTrue(translator.counts.pairs.contains("en->ru"))
            await app.shutdown()
            XCTAssertTrue(app.isShuttingDown)
            XCTAssertFalse(pipeline.isReady); XCTAssertFalse(pipeline.isBusy)
            let requests = translator.counts.pairs.count
            await app.load(resultMode: .text)
            await app.translateText(russian)
            XCTAssertEqual(translator.counts.pairs.count, requests, "Shutdown must prevent new work")
            print("MAC_MLX_APP_ACCEPTANCE_OK realRouting=true directions=2 partialCancel=true reuse=true reload=true shutdown=true guiClicks=false")
        } catch {
            await app.shutdown()
            throw error
        }
    }
}

// BEGIN E11 COMMON HARNESS
// E11 common test-only harness: uses APIs shared by 50c22c5, 7539b10 and selected sources.
// Appends to the already registered MacMLXIntegrationTests.swift. A variant-specific
// e11MakeTranslation() factory supplies the real router; no readiness/cache types here.
import AVFoundation
import Darwin

private func e11Require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    let accepted = try condition()
    try mlxAcceptanceRequire(accepted, message)
}
private struct E11Pin: Decodable {
    let bytes: Int64
    let sha256: String
}
private struct E11AudioFixture: Codable {
    let id: String
    let source: String
    let target: String
    let text: String
    let wav: String
    let origin: String
}
// Versioned selected-only E09 sampler/oracle inputs. Historical common harnesses are unchanged.
private struct E11SelectedOpusPolicy: Decodable {
    let revision: String
    let scalarRUENBeam: Int
    let scalarOtherBeam: Int
    let readyBeam: Int
    let maxNewTokens: Int
    let doSample: Bool
    let workerSHA256: String
}
private struct E11SelectedScalarOracle: Decodable {
    let id: String
    let source: String
    let target: String
    let text: String
    let expected: String
    let beam: Int
    let tokenIDs: [Int]
}
private struct E11SelectedReadyOracle: Decodable {
    let source: String
    let target: String
    let inputs: [String]
    let outputs: [String]
    let documentOutput: String
    let corpusStatus: String
}
private struct E11SelectedOpusOracles: Decodable {
    let schema: String
    let policy: E11SelectedOpusPolicy
    let scalar: [E11SelectedScalarOracle]
    let ready: E11SelectedReadyOracle
    let modelFiles: [String: E11Pin]
}
private struct E11Inputs: Decodable {
    let schema: String
    let variant: String
    let sourceRevision: String
    let mlxVersion: String
    let directionCapacity: Int
    let paths: [String: String]
    let files: [String: E11Pin]
    let resources: [String: String]
    let fixtures: [E11AudioFixture]
    let textSegments: [String]
    let ocrText: [String]
    let opusOracles: E11SelectedOpusOracles
}
private struct E11Context {
    let root: URL
    let index: URL
    let output: URL
    let receiptSHA256: String
    let inputs: E11Inputs
    func path(_ key: String) throws -> URL {
        let relative = try XCTUnwrap(inputs.paths[key], "Missing E11 model path: " + key)
        return try e11Contained(root, relative)
    }
}
private func e11Contained(_ root: URL, _ relative: String) throws -> URL {
    try e11Require(!relative.isEmpty && !relative.hasPrefix("/") &&
        !relative.split(separator: "/").contains(".."), "Unsafe E11 relative path")
    let value = root.appendingPathComponent(relative).resolvingSymlinksInPath()
    try e11Require(value.path.hasPrefix(root.path + "/"), "E11 path escaped owned root")
    return value
}
private func e11Context(_ testName: String) throws -> E11Context {
    let env = ProcessInfo.processInfo.environment
    guard env["KAT_E11_ACCEPTANCE"] == "1" else { throw XCTSkip("Explicit isolated E11 acceptance only") }
    // Preserve every original MLX model/runtime/container guard, before inference.
    let index = try mlxAcceptanceModel()
    let root = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_HOST_ROOT"])).resolvingSymlinksInPath()
    let receipt = URL(fileURLWithPath: try XCTUnwrap(env["KAT_E11_INPUT_RECEIPT"])).resolvingSymlinksInPath()
    try e11Require(receipt == root.appendingPathComponent("e11-inputs/receipt.json"), "Wrong E11 receipt location")
    let digest = try mlxAcceptanceSHA(receipt)
    try e11Require(digest == env["KAT_E11_INPUT_SHA256"], "E11 receipt changed")
    let inputs = try JSONDecoder().decode(E11Inputs.self, from: Data(contentsOf: receipt))
    try e11Require(inputs.schema == "kat.e11.inputs.v1" &&
        ["b0-reconstruction", "bn-reconstruction", "selected-combination"].contains(inputs.variant),
        "Unknown E11 input schema/configuration")
    try e11Require(inputs.mlxVersion == env["KAT_EXPECTED_MLX_VERSION"] &&
        [1, 2].contains(inputs.directionCapacity), "E11 configuration differs from launch")
    try e11Require(inputs.variant == "selected-combination", "Versioned E09 harness is selected-only")
    let opus = inputs.opusOracles
    try e11Require(opus.schema == "kat.e11.opus-selected-oracles.v1" &&
        opus.policy.revision == "E09-scalar-RUEN3-other5-ready5" &&
        opus.policy.scalarRUENBeam == 3 && opus.policy.scalarOtherBeam == 5 &&
        opus.policy.readyBeam == 5 && opus.policy.maxNewTokens == 512 && !opus.policy.doSample &&
        opus.policy.workerSHA256 == "db439c4bcb33ad700670bf4f967539cf7bc35cef46f1bb4e5de6ccd8640871a8" &&
        inputs.resources["Resources/OpusPython/opus_gpu.py"] == opus.policy.workerSHA256,
        "Selected sampler policy/actual bundled worker differs from the accepted E09 input")
    let routeIDs = ["bridge-en-ru", "bridge-en-uk", "bridge-en-be", "bridge-ru-en", "bridge-uk-en", "bridge-be-en"]
    try e11Require(opus.scalar.map(\.id) == routeIDs && opus.scalar.allSatisfy {
        !$0.text.isEmpty && !$0.expected.isEmpty && !$0.tokenIDs.isEmpty &&
        $0.id == "bridge-" + $0.source + "-" + $0.target &&
        $0.beam == ((($0.source == "ru" && $0.target == "en") ||
                    ($0.source == "en" && $0.target == "ru")) ? 3 : 5)
    }, "Exact six scalar bridge oracles required")
    try e11Require(opus.ready.source == "en" && opus.ready.target == "ru" &&
        opus.ready.inputs.count == 8 && opus.ready.outputs.count == 8 &&
        opus.ready.inputs.allSatisfy { !$0.isEmpty } && opus.ready.outputs.allSatisfy { !$0.isEmpty } &&
        opus.ready.documentOutput == opus.ready.outputs.joined(separator: "\n\n") &&
        opus.ready.corpusStatus == "known-E05-actual-batch8-beam5", "Exact retained batch8/beam5 oracle required")
    let bigPrefix = try XCTUnwrap(inputs.paths["big"]) + "/"
    let stagedBig = inputs.files.filter { $0.key.hasPrefix(bigPrefix) }
    try e11Require(opus.modelFiles.count == 18 && stagedBig.count == 18 && opus.modelFiles.allSatisfy { name, pin in
        let actual = inputs.files[bigPrefix + name]
        return actual?.bytes == pin.bytes && actual?.sha256 == pin.sha256
    }, "Scalar/batch oracles must use the same eighteen pinned Big files")
    let expectedVersion = inputs.variant == "b0-reconstruction" ? "0.32.2" : "0.32.5"
    let expectedCapacity = inputs.variant == "selected-combination" ? 2 : 1
    try e11Require(inputs.mlxVersion == expectedVersion && inputs.directionCapacity == expectedCapacity,
        "B0/Bn/selected runtime-policy factors were mixed")
    try e11Require(inputs.fixtures.count == 4 &&
        Set(inputs.fixtures.map(\.id)).count == 4, "Four distinct closed-audio fixtures required")
    try e11Require(inputs.fixtures.allSatisfy {
        $0.origin == "own-scripted-synthetic-closed-audio" && $0.target == "en" &&
        ["ru", "es"].contains($0.source) && !$0.text.isEmpty && inputs.files[$0.wav] != nil
    }, "Invalid fresh audio fixture metadata")
    try e11Require(inputs.fixtures.filter { $0.source == "ru" }.count == 2 &&
        inputs.fixtures.filter { $0.source == "es" }.count == 2, "RU/ES fixture balance changed")
    for (relative, pin) in inputs.files.sorted(by: { $0.key < $1.key }) {
        try e11Require(relative.hasPrefix("e11-inputs/"), "Input must stay in the E11 subtree")
        let file = try e11Contained(root, relative)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        try e11Require((attributes[.size] as? NSNumber)?.int64Value == pin.bytes, "E11 size differs: " + relative)
        try e11Require(try mlxAcceptanceSHA(file) == pin.sha256, "E11 input differs: " + relative)
    }
    let contents = Bundle.main.bundleURL.appendingPathComponent("Contents").resolvingSymlinksInPath()
    let appExecutable = try XCTUnwrap(Bundle.main.executableURL).lastPathComponent
    try e11Require(inputs.resources.keys.contains("Frameworks/OpusRuntime.framework/OpusRuntime") &&
        inputs.resources.keys.contains("Frameworks/libsherpa-onnx-c-api.dylib") &&
        inputs.resources.keys.contains("Frameworks/libonnxruntime.dylib") &&
        inputs.resources.keys.contains("Frameworks/libpython3.11.dylib") &&
        inputs.resources.keys.contains("Resources/OpusPython/opus_gpu.py") &&
        inputs.resources.keys.contains("Resources/python/lib/python3.11/os.py") &&
        inputs.resources.keys.contains("MacOS/" + appExecutable),
        "ASR/TTS/native, worker, standalone stdlib and built app must be sealed")
    for (relative, pin) in inputs.resources.sorted(by: { $0.key < $1.key }) {
        try e11Require(try mlxAcceptanceSHA(e11Contained(contents, relative)) == pin,
                                 "E11 bundled resource differs: " + relative)
    }
    for key in ["asr", "lessac", "big", "directions"] {
        let relative = try XCTUnwrap(inputs.paths[key])
        try e11Require(relative.hasPrefix("e11-inputs/models/"), "Use only owned research model clones")
        _ = try e11Contained(root, relative)
    }
    let asrPath = try XCTUnwrap(inputs.paths["asr"])
    try e11Require(inputs.files[asrPath] != nil &&
        URL(fileURLWithPath: asrPath).lastPathComponent == ModelDescriptor.turbo.id + ".bin",
        "Exact selected Whisper file required")
    for key in ["lessac", "big", "directions"] {
        let prefix = try XCTUnwrap(inputs.paths[key]) + "/"
        try e11Require(inputs.files.keys.contains(where: { $0.hasPrefix(prefix) }), "Unpinned model root: " + key)
    }
    let out = URL(fileURLWithPath: try XCTUnwrap(env["KAT_E11_OUTPUT"])).resolvingSymlinksInPath()
    try e11Require(out.path.hasPrefix(root.appendingPathComponent("e11-results").path + "/") &&
        out.lastPathComponent == testName && !FileManager.default.fileExists(atPath: out.path),
        "Fresh method-specific E11 output required")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    print("E11_INPUTS_VERIFIED", digest, inputs.variant, ProcessInfo.processInfo.processIdentifier)
    return E11Context(root: root, index: index, output: out, receiptSHA256: digest, inputs: inputs)
}
private func e11Object<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
}
private func e11Write(_ object: Any, _ url: URL) throws {
    try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        .write(to: url, options: .atomic)
}
private func e11Words(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}
private func e11Language(_ value: String) throws -> SpeechLanguage {
    try XCTUnwrap(SpeechLanguage(rawValue: value), "Unknown fixture language")
}
private func e11PCM(_ pcm: SpeechPCM, _ url: URL) throws {
    try e11Require(pcm.sampleRate > 0 && !pcm.samples.isEmpty &&
        pcm.samples.allSatisfy(\.isFinite), "Invalid captured PCM")
    let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32,
        sampleRate: Double(pcm.sampleRate), channels: 1, interleaved: false))
    let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(pcm.samples.count)))
    buffer.frameLength = buffer.frameCapacity
    pcm.samples.withUnsafeBufferPointer {
        buffer.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count)
    }
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    try file.write(from: buffer)
}
private struct E11Event: Codable, Sendable {
    let uptime: Double
    let kind: String
    let text: String
    let asrLoaded: Bool
    let mtLoaded: Bool
    let ttsLoaded: Bool
}
private struct E11TraceState: Sendable {
    let events: [E11Event]
    let scalarCalls: Int
    let readyCalls: Int
    let progressCalls: Int
    let partialCalls: Int
    let asrLoaded: Bool
    let mtLoaded: Bool
    let ttsLoaded: Bool
    let boundaryMemory: [E11MemorySample]
    let boundaryFailure: String?
}
private final class E11Trace: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [E11Event] = []
    private var asr = false, mt = false, tts = false
    private var scalar = 0, ready = 0, progress = 0, partial = 0
    private var workerPID: Int32?
    private var boundaryMemory: [E11MemorySample] = []
    private var boundaryFailure: String?
    func setWorkerPID(_ value: Int32?) { lock.lock(); defer { lock.unlock() }; workerPID = value }
    func record(_ kind: String, _ text: String = "") {
        lock.lock(); defer { lock.unlock() }
        switch kind {
        case "asr-loaded": asr = true
        case "asr-unloaded": asr = false
        case "mt-loaded": mt = true
        case "mt-unloaded": mt = false
        case "tts-loaded": tts = true
        case "tts-unloaded": tts = false
        case "mt-scalar-start": scalar += 1
        case "mt-ready-start": ready += 1
        case "mt-progress": progress += 1
        case "mt-partial": partial += 1
        default: break
        }
        if ["asr-load-start", "asr-loaded", "asr-start", "asr-finished", "asr-unloaded",
            "mt-load-start", "mt-loaded", "mt-scalar-start", "mt-finished", "mt-unloaded",
            "mt-ready-start", "mt-ready-finished", "tts-load-start", "tts-loaded",
            "tts-start", "tts-finished", "tts-unloaded", "pcm-scheduled"].contains(kind) {
            do {
                try e11Require(boundaryMemory.count < 4096, "Stage memory boundary cap reached")
                boundaryMemory.append(try E11MemorySample.capture(phase: "event-" + kind, workerPID: workerPID))
            } catch { boundaryFailure = String(describing: error) }
        }
        // A cap is a hard coverage limit, never silently a successful full trace.
        if events.count < 50_000 {
            events.append(E11Event(uptime: ProcessInfo.processInfo.systemUptime, kind: kind, text: text,
                asrLoaded: asr, mtLoaded: mt, ttsLoaded: tts))
        }
    }
    var state: E11TraceState {
        lock.lock(); defer { lock.unlock() }
        return E11TraceState(events: events, scalarCalls: scalar, readyCalls: ready,
            progressCalls: progress, partialCalls: partial, asrLoaded: asr, mtLoaded: mt, ttsLoaded: tts,
            boundaryMemory: boundaryMemory, boundaryFailure: boundaryFailure)
    }
}
private final class E11ObservedASR: ASRBackend, @unchecked Sendable {
    let real = RoutedASRBackend()
    let trace: E11Trace
    init(_ trace: E11Trace) { self.trace = trace }
    func load(modelURL: URL) async throws {
        trace.record("asr-load-start")
        try await real.load(modelURL: modelURL); trace.record("asr-loaded")
    }
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        trace.record("asr-start", language?.rawValue ?? "auto")
        let value = try await real.transcribe(audio, language: language)
        trace.record("asr-finished", value.text)
        return value
    }
    func cancel() { real.cancel() }
    func unload() async { await real.unload(); trace.record("asr-unloaded") }
}
private final class E11ObservedSpeech: SpeechSynthesisBackend, @unchecked Sendable {
    let real = SherpaSpeechBackend()
    let trace: E11Trace
    init(_ trace: E11Trace) { self.trace = trace }
    func load(directory: URL, language: SpeechLanguage) async throws {
        trace.record("tts-load-start", language.rawValue)
        try await real.load(directory: directory, language: language); trace.record("tts-loaded")
    }
    func synthesize(text: String) async throws -> SpeechPCM {
        trace.record("tts-start", text)
        let value = try await real.synthesize(text: text)
        trace.record("tts-finished", String(value.samples.count))
        return value
    }
    func cancel() { real.cancel() }
    func unload() async { await real.unload(); trace.record("tts-unloaded") }
}
/// Implements only the pre-E05 common protocol. The candidate supplies a separate
/// protocol-conforming ready observer instead of relying on subclass witness dispatch.
private final class E11CommonTranslation: TranslationBackend, @unchecked Sendable {
    let real: any TranslationBackend
    let trace: E11Trace
    init(real: any TranslationBackend, trace: E11Trace) { self.real = real; self.trace = trace }
    func load(modelURL: URL) async throws { try await load(modelURL: modelURL, model: .index9B) }
    func load(modelURL: URL, model: TranslationModel) async throws {
        trace.record("mt-load-start", model.rawValue)
        try await real.load(modelURL: modelURL, model: model); trace.record("mt-loaded", model.rawValue)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: { _ in }, partial: { _ in })
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                   progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: progress, partial: { _ in })
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                   progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        trace.record("mt-scalar-start", text)
        let value = try await real.translate(text: text, source: source, target: target,
            progress: { [trace] value in trace.record("mt-progress"); progress(value) },
            partial: { [trace] value in trace.record("mt-partial", value); partial(value) })
        trace.record("mt-finished", value.text); return value
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, document: TranslationDocument,
                   progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        trace.record("mt-scalar-start", text)
        let value = try await real.translate(text: text, source: source, target: target, document: document,
            progress: { [trace] value in trace.record("mt-progress"); progress(value) },
            partial: { [trace] value in trace.record("mt-partial", value); partial(value) })
        trace.record("mt-finished", value.text); return value
    }
    func cancel() { real.cancel() }
    func unload() async { await real.unload(); trace.record("mt-unloaded") }
}
private struct E11TranslationFixture {
    let backend: any TranslationBackend
    // Candidate-only diagnostics are outside all measured intervals; historical APIs need none.
    let diagnostics: (@Sendable () async throws -> Data)?
}
@MainActor private final class E11CapturedPlayer: SpeechPlayback {
    let trace: E11Trace
    private(set) var samples: [Float] = []
    private(set) var sampleRate = 0
    private(set) var parts = 0
    init(_ trace: E11Trace) { self.trace = trace }
    func reset() { samples = []; sampleRate = 0; parts = 0 }
    func play(_ pcm: SpeechPCM) async throws {
        try e11Require(!pcm.samples.isEmpty && pcm.sampleRate > 0 &&
            pcm.samples.allSatisfy(\.isFinite) && (sampleRate == 0 || sampleRate == pcm.sampleRate),
            "Captured playback received invalid PCM")
        sampleRate = pcm.sampleRate; samples += pcm.samples; parts += 1
        trace.record("pcm-scheduled", String(pcm.samples.count))
    }
    func play(file: URL) async throws { throw MLXAcceptanceFailure.invalid("Unexpected file playback") }
    func stop() { trace.record("player-stop") }
    func pause() {}
    func resume() {}
    func setRate(_ rate: Float) {}
}
private struct E11MemorySample: Codable, Sendable {
    let uptime: Double
    let phase: String
    let appPID: Int32
    let appFootprintBytes: UInt64
    let appResidentBytes: UInt64
    let appLifetimeFootprintPeakBytes: UInt64
    let appLifetimeResidentPeakBytes: UInt64
    let workerPID: Int32?
    let workerResidentBytes: UInt64?
    let workerProbeCode: Int32?
    let thermalState: Int
    static func capture(phase: String, workerPID: Int32?) throws -> Self {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        try e11Require(code == KERN_SUCCESS, "App memory probe failed")
        var resident: UInt64?, workerCode: Int32?
        if let workerPID {
            var task = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            let copied = withUnsafeMutablePointer(to: &task) { proc_pidinfo(workerPID, PROC_PIDTASKINFO, 0, $0, size) }
            workerCode = copied == size ? 0 : errno
            if copied == size { resident = task.pti_resident_size }
        }
        return Self(uptime: ProcessInfo.processInfo.systemUptime, phase: phase,
            appPID: ProcessInfo.processInfo.processIdentifier, appFootprintBytes: info.phys_footprint,
            appResidentBytes: info.resident_size,
            appLifetimeFootprintPeakBytes: UInt64(max(0, info.ledger_phys_footprint_peak)),
            appLifetimeResidentPeakBytes: info.resident_size_peak,
            workerPID: workerPID, workerResidentBytes: resident, workerProbeCode: workerCode,
            thermalState: ProcessInfo.processInfo.thermalState.rawValue)
    }
}
private actor E11MemorySampler {
    private var samples: [E11MemorySample] = []
    private var phase = "created"
    private var workerPID: Int32?
    private var failure: String?
    @discardableResult func mark(_ phase: String, workerPID: Int32?) throws -> E11MemorySample {
        self.phase = phase; self.workerPID = workerPID
        return try capture()
    }
    @discardableResult private func capture() throws -> E11MemorySample {
        try e11Require(samples.count < 36_000, "E11 memory trace reached one-hour bound")
        let value = try E11MemorySample.capture(phase: phase, workerPID: workerPID)
        samples.append(value); return value
    }
    func run() async {
        while !Task.isCancelled {
            do { try capture(); try await Task.sleep(nanoseconds: 100_000_000) }
            catch is CancellationError { return }
            catch { failure = String(describing: error); return }
        }
    }
    func values() throws -> [E11MemorySample] {
        try e11Require(failure == nil, "Memory sampling failed: " + (failure ?? ""))
        return samples
    }
}
private struct E11Profile {
    let name: String
    let model: TranslationModel
    let source: SpeechLanguage
    let pathKey: String
}
extension MacMLXIntegrationTests {
    /// Real hosted app, actual recognition -> production ConversationPipeline -> real
    /// translation -> real synthesis. The capture player deliberately does not play audio.
    @MainActor func testE11ClosedAudioSelectedBackendsAndCombinedMemory() async throws {
        let context = try e11Context("fullchain")
        let warmPasses = Int(ProcessInfo.processInfo.environment["KAT_E11_WARM_PASSES"] ?? "1") ?? 0
        try e11Require((1...18).contains(warmPasses), "E11 warm passes must be an explicitly bounded 1...18")
        let passCount = warmPasses + 2 // First pass conditions; final pass tests explicit unload/reload.
        let profiles = [
            E11Profile(name: "index9b", model: .index9B, source: .russian, pathKey: "index"),
            E11Profile(name: "opus-big", model: .opusBig, source: .russian, pathKey: "big"),
            E11Profile(name: "opus-directions", model: .opusDirections, source: .spanish, pathKey: "directions")
        ]
        var allRows: [[String: Any]] = []
        var allProfiles: [[String: Any]] = []
        func report(_ status: String) throws {
            try e11Write(["schema": "kat.e11.fullchain.v1", "status": status,
                "variant": context.inputs.variant, "sourceRevision": context.inputs.sourceRevision,
                "inputReceiptSHA256": context.receiptSHA256,
                "appPID": ProcessInfo.processInfo.processIdentifier, "rows": allRows, "profiles": allProfiles,
                "warmPasses": warmPasses, "expectedRows": 6 * passCount,
                "requestedProfile": ["MLX": "greedy MTP2; chunking on; glossary off",
                     "OPUSBigVoice": "scalar RU-en/en-RU beam3; other scalar routes beam5; max512; no sampling",
                    "OPUSDirectionsVoice": "native scalar beam5; unchanged historical sampler",
                    "OPUSBigReady": "beam5, independent retained actual batch8 oracle",
                    "samplerEvidence": "pinned source and separate E09 actual generate observation; this fullchain does not instrument generate",
                    "directionCapacity": String(context.inputs.directionCapacity)],
                "scope": "hosted ConversationPipeline with real file ASR/MT/TTS; captured PCM scheduling",
                "liveMicrophone": false, "audiblePlayback": false, "OSPressureDeliveryTest": false,
                "qualityDecision": "requires separate review of complete ASR and MT answers",
                "timingClaim": "functional screen; no p95 or precise speed claim from this report alone",
                "memoryScope": "periodic100ms plus ASR/MT/TTS boundary samples; app TASK_VM_INFO and separate child RSS; never summed as unique memory or attributed exclusively to overlapping stages"],
                context.output.appendingPathComponent("report.json"))
        }
        try report("running")
        for profile in profiles {
            let trace = E11Trace(), worker = OpusGPUTranslationBackend()
            let translation = e11MakeTranslation(worker: worker, trace: trace)
            let asr = E11ObservedASR(trace), speech = E11ObservedSpeech(trace)
            let player = E11CapturedPlayer(trace)
            let pipeline = ConversationPipeline(asr: asr, translator: translation.backend, speech: speech, player: player)
            let model = profile.pathKey == "index" ? context.index : try context.path(profile.pathKey)
            let files = PipelineFiles(asr: try context.path("asr"), translation: model,
                voices: [.english: try context.path("lessac")], translationModel: profile.model, recognitionPreference: .whisper)
            let memory = E11MemorySampler()
            let sampling = Task { await memory.run() }
            var completed = false
            do {
                let fixtures = context.inputs.fixtures.filter { $0.source == profile.source.rawValue }
                try e11Require(fixtures.count == 2, "Expected two fixtures per source")
                var expected: [String: String] = [:]
                for pass in 0..<passCount {
                    let reload = pass == 0 || pass == passCount - 1
                    var prepareSeconds = 0.0
                    if reload {
                        if pass > 0 { await pipeline.unload() }
                        trace.setWorkerPID(nil)
                        try await memory.mark(profile.name + "-prepare-start", workerPID: nil)
                        let start = ProcessInfo.processInfo.systemUptime
                        await pipeline.prepare(files, memorySaving: false, recognitionLanguage: profile.source, resultMode: .voice)
                        prepareSeconds = ProcessInfo.processInfo.systemUptime - start
                        try e11Require(pipeline.isReady && !pipeline.isBusy && pipeline.isRecognitionReady,
                                                 "Actual voice preparation failed")
                    }
                    // Do not call queue.sync workerProcessIdentifier while its inference queue is busy.
                    let pid = worker.workerProcessIdentifier
                    trace.setWorkerPID(pid)
                    try e11Require(profile.model != .opusBig || pid != nil, "Big worker not observed")
                    try e11Require(profile.model == .opusBig || pid == nil, "Unexpected Big worker")
                    if profile.model == .opusDirections {
                        // This conditioning is explicitly text (no speech), excluded from voice wall time.
                        let conditioning = try await translation.backend.translate(text: "Keep both blue boxes near door seven.",
                            source: .english, target: .spanish)
                        try e11Require(!conditioning.text.isEmpty, "Forward direction conditioning failed")
                        trace.record("direction-text-conditioning", conditioning.text)
                    }
                    for fixture in fixtures {
                        let audio = try AudioFileImport.read(e11Contained(context.root, fixture.wav))
                        player.reset()
                        let before = trace.state
                        let label = profile.name + "-" + fixture.id + "-r" + String(pass)
                        try await memory.mark(label + "-run", workerPID: pid)
                        let start = ProcessInfo.processInfo.systemUptime
                        await pipeline.run(audio: audio, source: profile.source, target: .english, speakResult: true,
                            inputMode: "audio-file", thermal: AppModel.thermalState, resultMode: .voice)
                        let end = ProcessInfo.processInfo.systemUptime
                        try await memory.mark(label + "-drained", workerPID: pid)
                        let after = trace.state
                        let events = Array(after.events.dropFirst(before.events.count))
                        let transcript = pipeline.voiceFields.sourceText
                        let translated = pipeline.voiceFields.translatedText
                        let spoken = events.filter { $0.kind == "tts-start" }.map(\.text)
                        let pcmPath = context.output.appendingPathComponent(label + ".wav")
                        let pcm = SpeechPCM(samples: player.samples, sampleRate: player.sampleRate)
                        // Save raw answers even if a later functional assertion fails.
                        var row: [String: Any] = [
                            "id": label, "fixtureID": fixture.id, "profile": profile.name, "pass": pass,
                            "phase": pass == 0 ? "first-after-prepare" : pass == passCount - 1 ? "after-explicit-unload" : "warm",
                            "source": fixture.source, "target": fixture.target, "origin": fixture.origin,
                            "groundTruth": fixture.text, "asr": transcript, "translation": translated,
                            "speechInputs": spoken, "asrCalls": events.filter { $0.kind == "asr-finished" }.count,
                            "scalarCalls": after.scalarCalls - before.scalarCalls,
                            "readyCalls": after.readyCalls - before.readyCalls,
                            "runWallSeconds": end - start, "prepareSeconds": prepareSeconds,
                            "prepareChargedToThisRow": fixture.id == fixtures.first?.id,
                            "pcmSamples": player.samples.count, "pcmSampleRate": player.sampleRate, "pcmParts": player.parts,
                            "combinedResidencyObserved": events.contains { $0.kind == "tts-finished" && $0.asrLoaded && $0.mtLoaded && $0.ttsLoaded },
                            "events": try e11Object(events), "error": pipeline.voiceFields.error as Any? ?? NSNull()
                        ]
                        if let first = events.first(where: { $0.kind == "pcm-scheduled" }) {
                            row["firstPCMScheduledSeconds"] = first.uptime - start
                        }
                        if !player.samples.isEmpty && player.sampleRate > 0 {
                            try e11PCM(pcm, pcmPath)
                            row["pcmFile"] = pcmPath.lastPathComponent; row["pcmSHA256"] = try mlxAcceptanceSHA(pcmPath)
                            row["pcmDurationSeconds"] = Double(player.samples.count) / Double(player.sampleRate)
                            row["pcmPeakAmplitude"] = player.samples.map { abs($0) }.max() ?? 0
                        }
                        if let diagnostics = translation.diagnostics, profile.model == .opusDirections {
                            let firstData = try await diagnostics()
                            let first = try XCTUnwrap(try JSONSerialization.jsonObject(with: firstData) as? [String: Any])
                            let boundary = try await memory.mark(label + "-resident-directions", workerPID: nil)
                            let lastData = try await diagnostics()
                            let last = try XCTUnwrap(try JSONSerialization.jsonObject(with: lastData) as? [String: Any])
                            func hasPair(_ state: [String: Any]) -> Bool {
                                state["configuredCapacity"] as? Int == 2 && state["effectiveCapacity"] as? Int == 2 &&
                                state["liveContexts"] as? Int == 2 && state["preparedContexts"] as? Int == 2 &&
                                state["pressureState"] as? String == "normal" &&
                                state["memoryPressureSourceRegistered"] as? Bool == true &&
                                (state["activeContextID"] == nil || state["activeContextID"] is NSNull)
                            }
                            row["directionDiagnosticsBeforeMemory"] = first
                            row["directionDiagnosticsAfterMemory"] = last
                            row["directionResidentMemorySample"] = try e11Object(boundary)
                            row["directionPairObserved"] = hasPair(first) && hasPair(last) &&
                                first["frees"] as? Int == last["frees"] as? Int &&
                                first["prepareCalls"] as? Int == last["prepareCalls"] as? Int
                        }
                        allRows.append(row); try report("running")
                        if profile.model == .opusDirections && context.inputs.variant == "selected-combination" {
                            try e11Require(row["directionPairObserved"] as? Bool == true,
                                "Two actual directions must bracket the combined resident memory sample")
                        }
                        try e11Require(after.boundaryFailure == nil && !after.boundaryMemory.isEmpty,
                            "Missing stage-boundary memory evidence")
                        try e11Require(pipeline.voiceFields.error == nil && !pipeline.isBusy &&
                            !transcript.isEmpty && !translated.isEmpty, "Actual file chain did not complete")
                        try e11Require(events.filter { $0.kind == "asr-finished" }.count == 1 &&
                            events.first(where: { $0.kind == "asr-finished" })?.text.trimmingCharacters(in: .whitespacesAndNewlines) == transcript,
                            "Pipeline must use the actual recognizer output")
                        try e11Require(after.scalarCalls - before.scalarCalls == 1 &&
                            after.readyCalls == before.readyCalls, "Audio Voice must use exactly one scalar request")
                        try e11Require(e11Words(spoken.joined(separator: " ")) == e11Words(translated),
                            "Synthesized text must preserve every translated word in order")
                        try e11Require(!player.samples.isEmpty && player.samples.allSatisfy(\.isFinite) &&
                            (player.samples.map { abs($0) }.max() ?? 0) > 0, "Empty/silent/invalid synthesized audio")
                        try e11Require(events.contains { $0.kind == "tts-finished" &&
                            $0.asrLoaded && $0.mtLoaded && $0.ttsLoaded }, "No observed ASR+MT+TTS resident interval")
                        try e11Require(after.events.count < 50_000, "Event trace truncated")
                        // Output equality is a recorded control property, not a gate on ASR stochasticity.
                        if let previous = expected[fixture.id] {
                            allRows[allRows.count - 1]["sameTranslationAsFirstPass"] = translated == previous
                        } else { expected[fixture.id] = translated }
                        prepareSeconds = 0 // Never charge one cold load to both fixtures.
                    }
                }
                await pipeline.unload()
                try await memory.mark(profile.name + "-unloaded", workerPID: nil)
                try e11Require(!pipeline.isReady && !trace.state.asrLoaded &&
                    !trace.state.mtLoaded && !trace.state.ttsLoaded && worker.workerProcessIdentifier == nil,
                    "Explicit unload did not release all observed backends")
                completed = true
            } catch {
                await pipeline.unload()
                sampling.cancel(); await sampling.value
                let samples = try? await memory.values()
                allProfiles.append(["profile": profile.name, "status": "failed", "error": String(describing: error),
                    "memory": (try? e11Object(samples ?? [])) ?? [],
                    "events": (try? e11Object(trace.state.events)) ?? [],
                    "stageBoundaryMemory": (try? e11Object(trace.state.boundaryMemory)) ?? []])
                try? report("failed")
                throw error
            }
            sampling.cancel(); await sampling.value
            let samples = try await memory.values()
            try e11Require(completed && !samples.isEmpty, "Missing completed profile/memory evidence")
            if profile.model == .opusBig {
                try e11Require(samples.contains { $0.workerPID != nil && ($0.workerResidentBytes ?? 0) > 0 },
                    "Big child memory unavailable; preserve failure and arrange a separate permitted probe")
            }
            allProfiles.append(["profile": profile.name, "status": "passed", "memory": try e11Object(samples),
                "events": try e11Object(trace.state.events), "stageBoundaryMemory": try e11Object(trace.state.boundaryMemory)])
            try report("running")
        }
        try e11Require(allRows.count == 6 * passCount && allProfiles.count == 3, "Incomplete E11 matrix")
        try report("passed")
        print("E11_FULLCHAIN_OK rows=\(allRows.count) profiles=3 warmPasses=\(warmPasses) liveMicrophone=false audiblePlayback=false")
    }
}

// END E11 COMMON HARNESS

// BEGIN E11 VARIANT SUPPORT
// Selected-only E05/E06/E09 assertions. Historical B0/Bn files and controls stay unchanged.
import AppKit

private final class E11CandidateTranslation: TranslationBackend, @unchecked Sendable {
    let common: E11CommonTranslation
    let real: RoutedTranslationBackend
    let trace: E11Trace
    init(real: RoutedTranslationBackend, trace: E11Trace) {
        self.real = real; self.trace = trace
        common = E11CommonTranslation(real: real, trace: trace)
    }
    func load(modelURL: URL) async throws { try await common.load(modelURL: modelURL) }
    func load(modelURL: URL, model: TranslationModel) async throws { try await common.load(modelURL: modelURL, model: model) }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await common.translate(text: text, source: source, target: target)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                   progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        try await common.translate(text: text, source: source, target: target, progress: progress)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                   progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await common.translate(text: text, source: source, target: target, progress: progress, partial: partial)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, document: TranslationDocument,
                   progress: @escaping @Sendable (TranslationProgress) -> Void,
                   partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        try await common.translate(text: text, source: source, target: target, document: document, progress: progress, partial: partial)
    }
    func translateReady(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                        progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                        completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult {
        trace.record("mt-ready-start", texts.joined(separator: "\n\n"))
        let value = try await real.translateReady(texts: texts, source: source, target: target,
            progress: { [trace] index, value in trace.record("mt-progress"); progress(index, value) },
            completed: { [trace] index, value in trace.record("mt-ready-item", value.text); completed(index, value) })
        trace.record("mt-ready-finished", String(value.items.count))
        return value
    }
    func cancel() { common.cancel() }
    func unload() async { await common.unload() }
}
private func e11MakeTranslation(worker: OpusGPUTranslationBackend, trace: E11Trace) -> E11TranslationFixture {
    // Match the accepted production policy; use existing diagnostic API outside timing.
    let directions = OpusTranslationBackend(directionCapacity: 2)
    let index = MLXTranslationBackend(glossaryEnabled: { false }, chunkingEnabled: { true })
    let router = RoutedTranslationBackend(llama: index, opus: worker, opusDirections: directions)
    return E11TranslationFixture(backend: E11CandidateTranslation(real: router, trace: trace),
        diagnostics: { try JSONEncoder().encode(await directions.cacheDiagnostics()) })
}
@MainActor private func e11OCRImage(_ paragraphs: [String]) throws -> CGImage {
    // Eight known Big lines are kept wide and separate; native fresh two-block geometry stays unchanged.
    let width: CGFloat = paragraphs.count > 2 ? 3600 : 1800
    let height: CGFloat = paragraphs.count > 2 ? CGFloat(paragraphs.count * 160 + 120) : 520
    let fontSize: CGFloat = paragraphs.count > 2 ? 36 : 42
    let image = NSImage(size: NSSize(width: width, height: height))
    image.lockFocus()
    NSColor.white.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
    let style = NSMutableParagraphStyle(); style.lineBreakMode = .byWordWrapping
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: fontSize, weight: .regular), .foregroundColor: NSColor.black,
        .paragraphStyle: style
    ]
    for (index, text) in paragraphs.enumerated() {
        let y: CGFloat = paragraphs.count > 2 ? height - 130 - CGFloat(index * 160) : CGFloat(335 - index * 205)
        (text as NSString).draw(in: NSRect(x: 70, y: y, width: width - 160, height: paragraphs.count > 2 ? 110 : 145), withAttributes: attributes)
    }
    image.unlockFocus()
    var rect = NSRect(origin: .zero, size: image.size)
    return try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
}
extension MacMLXIntegrationTests {
    /// Actual Text readiness and Apple Vision OCR after real speech. App lifecycle
    /// handlers are called explicitly; this does not assert OS notification delivery.
    @MainActor func testE11ReadyTextOCRAndLifecycleAfterSpeech() async throws {
        let context = try e11Context("interactions")
        try e11Require(context.inputs.variant == "selected-combination" &&
            context.inputs.directionCapacity == 2, "Candidate-only checks require the selected combination")
        let trace = E11Trace(), worker = OpusGPUTranslationBackend()
        let translation = e11MakeTranslation(worker: worker, trace: trace)
        let asr = E11ObservedASR(trace), speech = E11ObservedSpeech(trace)
        let player = E11CapturedPlayer(trace)
        let pipeline = ConversationPipeline(asr: asr, translator: translation.backend, speech: speech, player: player)
        let memory = E11MemorySampler()
        var rows: [[String: Any]] = []
        var app: AppModel?
        let defaults = UserDefaults.standard
        let keys = ["automaticSpeechText", "historyRecordText", "historyRecordAudio", "automaticLanguage", "kat.e11.sentinel"]
        let savedDefaults = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in savedDefaults {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        for key in keys.dropLast() { defaults.set(false, forKey: key) }
        let sentinel = UUID().uuidString
        defaults.set(sentinel, forKey: "kat.e11.sentinel")
        let sentinelURL = ModelDownloader.root.appendingPathComponent("e11-preservation-" + sentinel + ".txt")
        try e11Require(!FileManager.default.fileExists(atPath: sentinelURL.path), "Fresh research sentinel required")
        try FileManager.default.createDirectory(at: ModelDownloader.root, withIntermediateDirectories: true)
        try sentinel.write(to: sentinelURL, atomically: true, encoding: .utf8)
        let sentinelSHA = try mlxAcceptanceSHA(sentinelURL)
        let sampling = Task { await memory.run() }
        func save(_ status: String, memory values: [E11MemorySample] = []) throws {
            try e11Write(["schema": "kat.e11.interactions.v1", "status": status, "inputReceiptSHA256": context.receiptSHA256,
                "rows": rows, "events": try e11Object(trace.state.events), "memory": try e11Object(values),
                "stageBoundaryMemory": try e11Object(trace.state.boundaryMemory),
                "appPID": ProcessInfo.processInfo.processIdentifier,
                "liveMicrophone": false, "audiblePlayback": false, "actualOSPressureDelivery": false,
                "lifecycle": "explicit AppModel method calls in a guarded disposable host",
                "preservation": "owned research sentinel only; not a production in-place update test",
                "ocr": "own rendered image through real HybridOCR Apple Vision",
                "bigTextOCRCorpus": "known E05 exact eight inputs and actual batch8/beam5 outputs",
                "nativeTextOCRCorpus": "fresh unchanged native scalar5/ready2 parity cases",
                "opusSamplerPolicy": context.inputs.opusOracles.policy.revision],
                context.output.appendingPathComponent("report.json"))
        }
        func files(_ model: TranslationModel, _ key: String) throws -> PipelineFiles {
            PipelineFiles(asr: try context.path("asr"),
                translation: key == "index" ? context.index : try context.path(key),
                voices: [.english: try context.path("lessac")], translationModel: model, recognitionPreference: .whisper)
        }
        func voice(_ fixture: E11AudioFixture, _ name: String) async throws {
            let audio = try AudioFileImport.read(e11Contained(context.root, fixture.wav))
            player.reset(); let before = trace.state
            let pid = worker.workerProcessIdentifier
            trace.setWorkerPID(pid)
            try await memory.mark(name + "-voice", workerPID: pid)
            let start = ProcessInfo.processInfo.systemUptime
            await pipeline.run(audio: audio, source: try e11Language(fixture.source), target: .english,
                speakResult: true, inputMode: "audio-file", thermal: AppModel.thermalState, resultMode: .voice)
            let after = trace.state, events = Array(trace.state.events.dropFirst(before.events.count))
            let inputs = events.filter { $0.kind == "tts-start" }.map(\.text)
            let output = context.output.appendingPathComponent(name + ".wav")
            var row: [String: Any] = ["kind": "voice-before-interaction", "id": name, "fixture": fixture.id,
                "source": fixture.text, "asr": pipeline.voiceFields.sourceText,
                "translation": pipeline.voiceFields.translatedText, "speechInputs": inputs,
                "runWallSeconds": ProcessInfo.processInfo.systemUptime - start,
                "readyCalls": after.readyCalls - before.readyCalls, "scalarCalls": after.scalarCalls - before.scalarCalls]
            if !player.samples.isEmpty && player.sampleRate > 0 {
                try e11PCM(SpeechPCM(samples: player.samples, sampleRate: player.sampleRate), output)
                row["pcmSHA256"] = try mlxAcceptanceSHA(output); row["pcmFile"] = output.lastPathComponent
            }
            rows.append(row); try save("running")
            try e11Require(pipeline.voiceFields.error == nil && !pipeline.voiceFields.sourceText.isEmpty &&
                !pipeline.voiceFields.translatedText.isEmpty && !player.samples.isEmpty, "Real pre-interaction voice failed")
            try e11Require(after.readyCalls == before.readyCalls && after.scalarCalls == before.scalarCalls + 1,
                "Voice changed to ready batching")
            try e11Require(e11Words(inputs.joined(separator: " ")) == e11Words(pipeline.voiceFields.translatedText),
                "Speech words were lost/repeated")
        }
        do {
            try e11Require(context.inputs.textSegments.count == 8 && context.inputs.ocrText.count == 2,
                "Pinned fresh Text/OCR corpus changed")
            for (model, key, language, target) in [
                (TranslationModel.opusBig, "big", SpeechLanguage.russian, SpeechLanguage.russian),
                (.opusDirections, "directions", .spanish, .spanish)
            ] {
                let fixture = try XCTUnwrap(context.inputs.fixtures.first { $0.source == language.rawValue })
                let selected = try files(model, key)
                trace.setWorkerPID(nil)
                await pipeline.prepare(selected, memorySaving: false, recognitionLanguage: language, resultMode: .voice)
                try e11Require(pipeline.isReady && pipeline.isRecognitionReady, "Combined profile preparation failed")
                try await voice(fixture, key + "-before-ready")
                let pid = worker.workerProcessIdentifier
                if model == .opusDirections {
                    _ = try await translation.backend.translate(text: "Keep both blue boxes near door seven.",
                        source: .english, target: .spanish)
                    let data = try await XCTUnwrap(translation.diagnostics)()
                    let state = try JSONDecoder().decode(OpusCacheSnapshot.self, from: data)
                    rows.append(["kind": "direction-residency-after-speech", "state": try e11Object(state)])
                    try save("running")
                    try e11Require(state.configuredCapacity == 2 && state.preparedContexts == 2 &&
                        state.liveContexts == 2 && state.activeContextID == nil &&
                        state.pressureState == .normal && state.memoryPressureSourceRegistered,
                        "Two resident directions not observed under normal pressure")
                }
                // Follow the normal mode boundary: Text releases recognition before requesting ready work.
                await pipeline.setRecognitionNeeded(false)
                let bigOracle = context.inputs.opusOracles
                let texts = model == .opusBig ? bigOracle.ready.inputs : context.inputs.textSegments
                var expectedReady: [String] = []
                if model == .opusBig {
                    // Scalar3/5 has its own actual bridge oracle; never infer ready5 output from scalar.
                    for oracle in bigOracle.scalar {
                        let value = try await translation.backend.translate(text: oracle.text,
                            source: try e11Language(oracle.source), target: try e11Language(oracle.target))
                        rows.append(["kind": "known-scalar-bridge", "id": oracle.id, "source": oracle.text,
                            "sourceLanguage": oracle.source, "targetLanguage": oracle.target,
                            "expectedBeamFromPinnedPolicy": oracle.beam, "translation": value.text,
                            "expectedTranslation": oracle.expected, "actualGenerateInstrumented": false])
                        try save("running")
                        try e11Require(value.text == oracle.expected, "Actual selected scalar output differs from bridge oracle")
                    }
                    expectedReady = bigOracle.ready.outputs
                } else {
                    // This explicit unchanged native domain retains the existing scalar5/ready2 contract.
                    for text in texts {
                        expectedReady.append(try await translation.backend.translate(text: text, source: .english, target: target).text)
                    }
                }
                let beforeReady = trace.state
                try await memory.mark(key + "-text", workerPID: pid)
                await pipeline.run(audio: nil, text: texts.joined(separator: "\n\n"),
                    source: .english, target: target, speakResult: false, inputMode: "text",
                    thermal: AppModel.thermalState, resultMode: .text)
                let textResult = pipeline.textFields.translatedText
                rows.append(["kind": "ready-text", "model": model.rawValue, "sources": texts,
                    "reference": expectedReady, "referenceKind": model == .opusBig ?
                        "known-retained-E05-batch8-beam5" : "fresh-unchanged-native-scalar5-ready2",
                    "textOutput": textResult, "readyCalls": trace.state.readyCalls - beforeReady.readyCalls])
                try save("running")
                try e11Require(pipeline.textFields.error == nil && !textResult.isEmpty &&
                    trace.state.readyCalls == beforeReady.readyCalls + 1 &&
                    trace.state.scalarCalls == beforeReady.scalarCalls &&
                    textResult == expectedReady.joined(separator: "\n\n"), "Text ready path/exact reference failed")
                // End one owner before transferring the same actual router to ImageTranslationSession.
                await pipeline.unload()
                try e11Require(worker.workerProcessIdentifier == nil, "Voice/Text owner did not release worker")
                let ocr = HybridOCR(), image = ImageTranslationSession(backend: translation.backend)
                do {
                    let ocrReference = model == .opusBig ? bigOracle.ready.inputs : context.inputs.ocrText
                    let cg = try e11OCRImage(ocrReference)
                    let png = try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
                    let pngURL = context.output.appendingPathComponent(key + "-ocr-source.png")
                    try png.write(to: pngURL)
                    let observed = try await ocr.recognize(cg, source: .english, forceOpen: false, modelURL: nil)
                    rows.append(["kind": "actual-ocr", "engine": observed.engine,
                        "sourceImage": pngURL.lastPathComponent, "imageSHA256": try mlxAcceptanceSHA(pngURL),
                        "reference": ocrReference, "knownSource": model == .opusBig,
                        "recognitionSeconds": observed.processingSeconds,
                        "blocks": observed.blocks.map { ["text": $0.text,
                            "box": [$0.box.x, $0.box.y, $0.box.width, $0.box.height]] as [String: Any] }])
                    try save("running")
                    try e11Require(observed.engine == "Apple Vision" && observed.blocks.count >= 2,
                        "Real OCR did not produce both separately placed blocks")
                    if model == .opusBig {
                        // Fail on actual recognition differences; never substitute the known source blocks.
                        try e11Require(observed.blocks.map(\.text) == bigOracle.ready.inputs,
                            "Actual Vision must recover the exact eight known inputs in order before using the retained batch8 oracle")
                    }
                    await image.prepare(try XCTUnwrap(selected.translation), model: model)
                    try e11Require(image.ready, "Image translator preparation failed")
                    let imagePID = worker.workerProcessIdentifier
                    trace.setWorkerPID(imagePID)
                    try await memory.mark(key + "-ocr-translation", workerPID: imagePID)
                    var expectedOCR: [String] = []
                    if model == .opusBig {
                        expectedOCR = bigOracle.ready.outputs
                    } else {
                        for block in observed.blocks {
                            expectedOCR.append(try await translation.backend.translate(text: block.text, source: .english, target: target).text)
                        }
                    }
                    let beforeImage = trace.state
                    image.submit(observed.blocks, source: .english, target: target, recognitionSeconds: observed.processingSeconds)
                    await image.waitForIdle()
                    rows.append(["kind": "ready-ocr", "model": model.rawValue,
                        "originals": image.translated.map(\.original), "translations": image.translated.map(\.translation),
                        "reference": expectedOCR, "referenceKind": model == .opusBig ?
                            "known-retained-E05-batch8-beam5" : "fresh-unchanged-native-scalar5-ready2",
                        "readyCalls": trace.state.readyCalls - beforeImage.readyCalls])
                    try save("running")
                    try e11Require(image.complete && image.error == nil &&
                        image.translated.map(\.original) == observed.blocks.map(\.text) &&
                        image.translated.map(\.box) == observed.blocks.map(\.box) &&
                        image.translated.map(\.translation) == expectedOCR &&
                        trace.state.readyCalls > beforeImage.readyCalls, "Actual OCR ready order/box/exact reference failed")
                    await image.close(); await ocr.unload()
                } catch { await image.close(); await ocr.unload(); throw error }
                try e11Require(worker.workerProcessIdentifier == nil, "Image close did not release worker")
            }
            // Lifecycle of the selected large translator after actual ASR/TTS, with no GUI/default-store lookup.
            let indexFiles = try files(.index9B, "index")
            let ru = try XCTUnwrap(context.inputs.fixtures.first { $0.source == "ru" })
            await pipeline.prepare(indexFiles, memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
            try e11Require(pipeline.isReady && pipeline.isRecognitionReady, "Index reload for lifecycle failed")
            try await voice(ru, "index-before-lifecycle")
            let expectedVoice = pipeline.voiceFields.translatedText
            let ownedApp = AppModel(session: pipeline); app = ownedApp
            pipeline.showsTranslationPartials = true
            let before = trace.state
            // Explicit cancellation stress, separated from the fresh quality corpus.
            let stress = Array(repeating: context.inputs.textSegments.joined(separator: "\n\n"), count: 6).joined(separator: "\n\n")
            let request = Task {
                await pipeline.run(audio: nil, text: stress, source: .english, target: .russian,
                    speakResult: false, inputMode: "text", thermal: AppModel.thermalState, resultMode: .text)
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 45
            while trace.state.partialCalls == before.partialCalls &&
                    ProcessInfo.processInfo.systemUptime < deadline && !Task.isCancelled {
                if !pipeline.isBusy { await Task.yield() }
                try await Task.sleep(nanoseconds: 10_000_000)
                if !pipeline.isBusy && trace.state.scalarCalls > before.scalarCalls { break }
            }
            let observedBusyPartial = pipeline.isBusy && trace.state.partialCalls > before.partialCalls
            ownedApp.background() // Injected Mac lifecycle callback, not an actual OS transition.
            await request.value
            let drained = trace.state
            try await Task.sleep(nanoseconds: 150_000_000)
            rows.append(["kind": "injected-background-cancel", "observedBusyPartial": observedBusyPartial,
                "latePartialCallbacks": trace.state.partialCalls - drained.partialCalls,
                "isBusyAfterDrain": pipeline.isBusy, "actualOSTransition": false])
            try save("running")
            try e11Require(observedBusyPartial, "Cancellation coverage inconclusive: no busy MLX partial observed")
            try e11Require(!pipeline.isBusy && pipeline.isReady && pipeline.textFields.partialTranslation == nil &&
                trace.state.partialCalls == drained.partialCalls, "Cancellation did not drain presentation")
            try await voice(ru, "index-after-cancel")
            try e11Require(pipeline.voiceFields.translatedText == expectedVoice, "Cancellation contaminated reuse")
            await ownedApp.memoryWarning() // Explicit handler injection; no OS pressure is generated.
            let pressureState = trace.state
            rows.append(["kind": "injected-memory-warning", "asrLoaded": pressureState.asrLoaded,
                "mtLoaded": pressureState.mtLoaded, "ttsLoaded": pressureState.ttsLoaded,
                "isReady": pipeline.isReady, "actualOSPressureDelivery": false])
            try save("running")
            try e11Require(!pressureState.asrLoaded && pressureState.mtLoaded && pipeline.isReady,
                "Idle large-model memory relief did not release recognition safely")
            await pipeline.prepare(indexFiles, memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
            try await voice(ru, "index-after-memory-relief")
            await ownedApp.unload()
            try e11Require(!pipeline.isReady && !pipeline.isBusy && !trace.state.mtLoaded &&
                !trace.state.asrLoaded && !trace.state.ttsLoaded, "App unload failed")
            await pipeline.prepare(indexFiles, memorySaving: false, recognitionLanguage: .russian, resultMode: .voice)
            try await voice(ru, "index-after-app-unload")
            await ownedApp.shutdown()
            try e11Require(ownedApp.isShuttingDown && !pipeline.isReady && !pipeline.isBusy,
                "Terminal app shutdown did not drain")
            let count = trace.state.scalarCalls
            await ownedApp.load(resultMode: .text)
            await ownedApp.translateText("Please keep the blue boxes here.")
            try e11Require(trace.state.scalarCalls == count, "Shutdown admitted new translation work")
            try e11Require(try mlxAcceptanceSHA(sentinelURL) == sentinelSHA &&
                defaults.string(forKey: "kat.e11.sentinel") == sentinel, "Owned research data/default sentinel changed")
            rows.append(["kind": "lifecycle-complete", "explicitUnloadReload": true, "shutdown": true,
                "researchSentinelPreserved": true, "productionUpdateAcceptance": false])
            try e11Require(trace.state.boundaryFailure == nil, "Stage memory boundary failure")
            try await memory.mark("shutdown", workerPID: nil)
            sampling.cancel(); await sampling.value
            try save("passed", memory: await memory.values())
            print("E11_INTERACTIONS_OK readyText=true actualOCR=true voiceScalar=true lifecycle=injected sentinel=research-only")
        } catch {
            if let app { await app.shutdown() } else { await pipeline.unload() }
            sampling.cancel(); await sampling.value
            rows.append(["kind": "failure", "error": String(describing: error)])
            try? save("failed", memory: (try? await memory.values()) ?? [])
            throw error
        }
    }
}

// END E11 VARIANT SUPPORT
