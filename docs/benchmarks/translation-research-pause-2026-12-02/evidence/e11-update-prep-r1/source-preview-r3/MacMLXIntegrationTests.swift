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
                    "OPUSVoice": "scalar; pinned historical/selected beam5 worker and native",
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
// Factory for fresh reconstructions of the frozen pre-E05 B0/Bn configuration.
// Uses only the old router initializer; actual capacity1 follows the historical source.
// Pin the accepted default chunk/glossary profile without changing persistent defaults.
private func e11MakeTranslation(worker: OpusGPUTranslationBackend, trace: E11Trace) -> E11TranslationFixture {
    let index = MLXTranslationBackend(glossaryEnabled: { false }, chunkingEnabled: { true })
    let router = RoutedTranslationBackend(llama: index, opus: worker)
    return E11TranslationFixture(backend: E11CommonTranslation(real: router, trace: trace), diagnostics: nil)
}

// END E11 VARIANT SUPPORT

// BEGIN OWNED E11 UPDATE FIXTURE
// Append only to a fresh owned Bn/selected acceptance source copy, after its existing
// MacMLXIntegrationTests. The registered production test file and old hosts stay frozen.
// This tests data continuity across reconstructed binary runs in one owned data root.
// It is not a production installation, live microphone, playback or timing benchmark.
import Foundation
import AVFoundation

private struct E11UpdateFile: Codable, Equatable {
    let bytes: Int64
    let sha256: String
}
private struct E11UpdateInput: Decodable {
    let schema: String
    let phase: String
    let sourceRole: String
    let root: String
    let resources: [String: String]
    let packages: [String]
    let modelFiles: [String: E11UpdateFile]
    let audio: String
    let audioPin: E11UpdateFile
    let audioText: String
    let audioOrigin: String
}
private struct E11UpdateStoredFile: Codable, Equatable {
    let bytes: Int64
    let sha256: String
    let inode: UInt64
    let modified: Double
}
private struct E11UpdateSnapshot: Codable {
    let schema: String
    let phase: String
    let appPID: Int32
    let sourceRole: String
    let root: String
    let container: String
    let bundleID: String
    let originalDefaultsSHA256: String
    let preferences: Data
    let modelIDs: [String: String]
    let packages: [String: String]
    let files: [String: E11UpdateStoredFile]
    let entries: [HistoryEntry]
    let attachments: [String: E11UpdateFile]
    let translations: [String: String]
    let provenance: String
}
private struct E11UpdateContext {
    let input: E11UpdateInput
    let root: URL
    let output: URL
    let bundleID: String
    var data: URL { root.appendingPathComponent("test-data") }
    var control: URL { root.appendingPathComponent("update-control") }
    var originalDefaults: URL { control.appendingPathComponent("original-defaults.plist") }
    func url(_ relative: String) throws -> URL {
        try mlxAcceptanceRequire(!relative.hasPrefix("/") && !relative.split(separator: "/").contains(".."),
                                 "Unsafe update fixture path")
        let raw = root.appendingPathComponent(relative).standardizedFileURL
        let actual = raw.resolvingSymlinksInPath()
        try mlxAcceptanceRequire(actual.path.hasPrefix(root.path + "/") && actual.path == raw.path,
                                 "Update fixture must stay in the owned root without symlinks")
        return actual
    }
}
private let e11UpdatePreferenceKeys = [
    "selectedTranslationModel", "translationAuto", "translationSource", "translationTarget",
    "automaticLanguage", "automaticSpeechText", "memorySaving", "recognitionPreference",
    "historyRecordText", "historyRecordAudio", "historyRecordImages",
    "historyTextCount", "historyAudioCount", "historyImageCount",
    "historyTextDays", "historyAudioDays", "historyImageDays", "historyAppliedPolicy",
    "languageSetupCompleted", "languageSetup", "quickTranslationTarget", "downloadAllPending",
    "unfinishedAutomaticModelLoad"
]
private func e11UpdatePin(_ url: URL) throws -> E11UpdateFile {
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
    try mlxAcceptanceRequire(values.isRegularFile == true && values.isSymbolicLink == false,
                             "Update input is not a regular file")
    return E11UpdateFile(bytes: Int64(try XCTUnwrap(values.fileSize)), sha256: try mlxAcceptanceSHA(url))
}
private func e11UpdateFileState(_ url: URL) throws -> E11UpdateStoredFile {
    let pin = try e11UpdatePin(url)
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    let inode = try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber).uint64Value
    let modified = try XCTUnwrap(attributes[.modificationDate] as? Date).timeIntervalSince1970
    return E11UpdateStoredFile(bytes: pin.bytes, sha256: pin.sha256, inode: inode, modified: modified)
}
private func e11UpdateWrite<T: Encodable>(_ value: T, _ url: URL) throws {
    try mlxAcceptanceRequire(!FileManager.default.fileExists(atPath: url.path), "Refusing to overwrite update evidence")
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(value).write(to: url, options: .withoutOverwriting)
}
@MainActor private func e11UpdateContext(_ expectedPhase: String) throws -> E11UpdateContext {
    let env = ProcessInfo.processInfo.environment
    guard env["KAT_E11_UPDATE_ACCEPTANCE"] == "1" else { throw XCTSkip("Explicit owned update fixture required") }
    // Preserve the original full fixture guard, including the eight immutable Index files,
    // disposable container, data root, temporary path and active resource receipt.
    _ = try mlxAcceptanceModel()
    let root = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_HOST_ROOT"])).resolvingSymlinksInPath()
    try mlxAcceptanceRequire(root.lastPathComponent.hasPrefix("KatMLXAcceptance-E11-Update-"),
                             "Dedicated update host required")
    let receipt = URL(fileURLWithPath: try XCTUnwrap(env["KAT_E11_UPDATE_INPUT"])).resolvingSymlinksInPath()
    try mlxAcceptanceRequire(receipt.deletingLastPathComponent().path == root.appendingPathComponent("update-control").path,
                             "Wrong immutable update input receipt")
    let digest = try mlxAcceptanceSHA(receipt)
    try mlxAcceptanceRequire(digest == env["KAT_E11_UPDATE_INPUT_SHA256"], "Update input receipt changed")
    let input = try JSONDecoder().decode(E11UpdateInput.self, from: Data(contentsOf: receipt))
    try mlxAcceptanceRequire(input.schema == "kat.e11.update-input.v1" && input.phase == expectedPhase &&
                             input.phase == env["KAT_E11_UPDATE_PHASE"] && input.root == root.path,
                             "Wrong update phase")
    try mlxAcceptanceRequire(["bn-reconstruction", "selected-combination"].contains(input.sourceRole),
                             "Unexpected source role")
    try mlxAcceptanceRequire(expectedPhase != "seed" || input.sourceRole == "bn-reconstruction",
                             "Seed must use the historical Bn source")
    try mlxAcceptanceRequire(expectedPhase != "verify" || input.sourceRole == "selected-combination",
                             "Verify must use the selected source")
    try mlxAcceptanceRequire(expectedPhase != "rollback" || input.sourceRole == "bn-reconstruction",
                             "Rollback must reuse the retained Bn source")
    let output = root.appendingPathComponent("update-results/" + expectedPhase)
    try mlxAcceptanceRequire(!FileManager.default.fileExists(atPath: output.path), "Fresh update result required")
    let bundleID = try XCTUnwrap(Bundle.main.bundleIdentifier)
    let context = E11UpdateContext(input: input, root: root, output: output, bundleID: bundleID)
    let contents = Bundle.main.bundleURL.appendingPathComponent("Contents")
    try mlxAcceptanceRequire(Bundle.main.bundleURL.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
                             "Actual update app must be in the dedicated host")
    let executable = try XCTUnwrap(Bundle.main.executableURL).lastPathComponent
    let required = ["MacOS/" + executable, "Frameworks/OpusRuntime.framework/OpusRuntime",
                    "Resources/OpusPython/opus_gpu.py", "Resources/IndexPython/index_mlx.py",
                    "Resources/python/lib/python3.11/os.py"]
    try mlxAcceptanceRequire(required.allSatisfy { input.resources[$0] != nil } && input.resources.count > 100,
                             "Incomplete actual app resource seal")
    for (relative, expected) in input.resources {
        try mlxAcceptanceRequire(!relative.hasPrefix("/") && !relative.split(separator: "/").contains(".."),
                                 "Unsafe resource path")
        let value = try mlxAcceptanceSHA(contents.appendingPathComponent(relative))
        try mlxAcceptanceRequire(value == expected, "Wrong packaged update resource: " + relative)
    }
    try mlxAcceptanceRequire(input.packages.count == 4 && Set(input.packages).count == 4 &&
                             input.modelFiles.count == 36, "Expected Index8, Big18 and two five-file directions")
    try mlxAcceptanceRequire(input.audioOrigin == "own-synthetic-closed-audio", "Synthetic audio provenance required")
    let audio = try context.url(input.audio)
    let audioPin = try e11UpdatePin(audio)
    try mlxAcceptanceRequire(audioPin == input.audioPin, "Owned audio bytes changed")
    try mlxAcceptanceRequire(FileManager.default.fileExists(atPath: context.originalDefaults.path),
                             "Pre-AppModel original preference backup missing")
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
    return context
}
@MainActor private func e11UpdatePreferences(_ bundleID: String) throws -> Data {
    let domain = UserDefaults.standard.persistentDomain(forName: bundleID) ?? [:]
    let selected = domain.filter { e11UpdatePreferenceKeys.contains($0.key) }
    return try PropertyListSerialization.data(fromPropertyList: selected, format: .binary, options: 0)
}
private func e11UpdateSamePreferences(_ first: Data, _ second: Data) throws -> Bool {
    let a = try XCTUnwrap(PropertyListSerialization.propertyList(from: first, format: nil) as? NSDictionary)
    let b = try XCTUnwrap(PropertyListSerialization.propertyList(from: second, format: nil) as? NSDictionary)
    return a.isEqual(b)
}
@MainActor private func e11UpdatePackages(_ app: AppModel, _ context: E11UpdateContext) async throws -> [String: URL] {
    // Restore only the four owned packages through the real package APIs. The
    // unrelated retirement/global-download restore flow is not part of this fixture.
    let p = app.packages
    await p.indexMLX.restore()
    await p.opus.restore()
    for id in context.input.packages where id != MacIndexPackage.id && id != OpusPackage.packageID {
        let item = try XCTUnwrap(p.opusDirections.package(id))
        await item.restore()
    }
    var result: [String: URL] = [
        MacIndexPackage.id: try XCTUnwrap(p.indexMLX.directory),
        OpusPackage.packageID: try XCTUnwrap(p.opus.directory)
    ]
    for id in context.input.packages where result[id] == nil {
        result[id] = try XCTUnwrap(p.opusDirections.package(id)?.directory)
    }
    try mlxAcceptanceRequire(Set(result.keys) == Set(context.input.packages), "Actual package IDs differ")
    for (id, url) in result {
        let expected = context.data.appendingPathComponent("TranslationPackages/" + id).path
        try mlxAcceptanceRequire(url.resolvingSymlinksInPath().path == expected, "Package restored outside shared data")
    }
    try mlxAcceptanceRequire(p.translationURL(for: .index9B)?.path == result[MacIndexPackage.id]?.path &&
                             p.translationURL(for: .opusBig)?.path == result[OpusPackage.packageID]?.path &&
                             p.translationURL(for: .opusDirections)?.path == context.data.appendingPathComponent("TranslationPackages").path,
                             "Historical model IDs no longer resolve to the owned packages")
    try mlxAcceptanceRequire(p.opusDirections.installedRoute("en", "es") != nil &&
                             p.opusDirections.installedRoute("es", "en") != nil,
                             "Both actual direction routes must restore")
    try mlxAcceptanceRequire(p.downloaders.allSatisfy {
        $0.state.phase != .downloading && $0.state.phase != .checking && !$0.isManaging && $0.state.receivedBytes == 0
    }, "Unexpected download/verification transfer activity")
    return result
}
@MainActor private func e11UpdateTranslate(_ app: AppModel, text: String) async throws -> String {
    app.selectInputMode(.text)
    await app.load(resultMode: .text)
    try mlxAcceptanceRequire(app.session.isReady && !app.session.isBusy, "Restored actual Text route did not prepare")
    await app.translateText(text)
    let value = app.session.textFields.translatedText
    try mlxAcceptanceRequire(!app.session.isBusy && app.session.textFields.error == nil &&
                             app.session.textFields.sourceText == text && !value.isEmpty,
                             "Actual AppModel translation failed after restoring data")
    return value
}
@MainActor private func e11UpdateSnapshot(_ context: E11UpdateContext, app: AppModel,
                                        packages: [String: URL], translations: [String: String]) async throws -> E11UpdateSnapshot {
    var files: [String: E11UpdateStoredFile] = [:]
    for (relative, expected) in context.input.modelFiles {
        try mlxAcceptanceRequire(relative.hasPrefix("test-data/TranslationPackages/"), "Wrong model layout")
        let state = try e11UpdateFileState(context.url(relative))
        try mlxAcceptanceRequire(state.bytes == expected.bytes && state.sha256 == expected.sha256, "Installed model changed")
        files[relative] = state
    }
    var directories: [String: String] = [:]
    for (id, directory) in packages {
        directories[id] = directory.path
        let relative = "test-data/TranslationPackages/" + id + "/receipt.json"
        files[relative] = try e11UpdateFileState(context.url(relative))
    }
    await app.history.refresh()
    try mlxAcceptanceRequire(app.history.error == nil, "HistoryModel refresh failed")
    let entries = try await app.history.store.list()
    try mlxAcceptanceRequire(entries == app.history.entries, "UI history and actual store disagree")
    var attachments: [String: E11UpdateFile] = [:]
    for entry in entries where entry.hasAudio {
        let name = "test-data/History/" + entry.id.uuidString + ".m4a"
        let url = try context.url(name)
        attachments[name] = try e11UpdatePin(url)
        let audio = try AVAudioFile(forReading: url)
        try mlxAcceptanceRequire(audio.length > 0, "Stored original audio no longer decodes")
    }
    let preferences = try e11UpdatePreferences(context.bundleID)
    let originalSHA = try mlxAcceptanceSHA(context.originalDefaults)
    return E11UpdateSnapshot(schema: "kat.e11.update-snapshot.v1", phase: context.input.phase,
        appPID: ProcessInfo.processInfo.processIdentifier, sourceRole: context.input.sourceRole,
        root: context.root.path, container: URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path,
        bundleID: context.bundleID, originalDefaultsSHA256: originalSHA, preferences: preferences,
        modelIDs: ["index": TranslationModel.index9B.rawValue, "big": TranslationModel.opusBig.rawValue,
                   "directions": TranslationModel.opusDirections.rawValue],
        packages: directories, files: files, entries: entries, attachments: attachments,
        translations: translations,
        provenance: "Owned reconstructed-binary data continuity; synthetic original audio; no production installation/live microphone/playback claim")
}
private func e11UpdateCompare(_ old: E11UpdateSnapshot, _ current: E11UpdateSnapshot) throws {
    try mlxAcceptanceRequire(old.schema == current.schema && old.root == current.root &&
                             old.container == current.container && old.bundleID == current.bundleID,
                             "Data root/container identity changed")
    try mlxAcceptanceRequire(old.appPID != current.appPID, "A fresh actual app process is required")
    try mlxAcceptanceRequire(old.originalDefaultsSHA256 == current.originalDefaultsSHA256, "Original preference backup changed")
    let samePreferences = try e11UpdateSamePreferences(old.preferences, current.preferences)
    try mlxAcceptanceRequire(samePreferences, "Persistent selected settings were not preserved")
    try mlxAcceptanceRequire(old.modelIDs == current.modelIDs && old.packages == current.packages &&
                             old.files == current.files, "Model ID/path/hash/inode/receipt changed or was reinstalled")
    try mlxAcceptanceRequire(old.entries == current.entries && old.attachments == current.attachments,
                             "History IDs/dates/text/kind/audio attachments were not preserved")
}

private func e11UpdateRequireTranslation(_ entry: HistoryEntry, source: String, translation: String) throws {
    try mlxAcceptanceRequire(entry.kind == .translation && entry.source == .english && entry.target == .spanish &&
                             entry.text?.original == source && entry.text?.translation == translation &&
                             !entry.hasAudio && !entry.hasImage,
                             "New stored Text entry does not match the actual EN-to-ES request and output")
}

extension MacMLXIntegrationTests {
    @MainActor func testE11OwnedUpdateSeed() async throws {
        let context = try e11UpdateContext("seed")
        let app = AppModel()
        var report: [String: String] = [:]
        do {
            try mlxAcceptanceRequire(!FileManager.default.fileExists(atPath: context.control.appendingPathComponent("baseline.snapshot.json").path),
                                     "Fresh baseline state required")
            let existing = try await app.history.store.list()
            try mlxAcceptanceRequire(existing.isEmpty, "Seed must use an empty owned history")
            let defaults = UserDefaults.standard
            defaults.set(false, forKey: "automaticSpeechText")
            defaults.set(false, forKey: "memorySaving")
            defaults.set(true, forKey: "historyRecordText")
            defaults.set(true, forKey: "historyRecordAudio")
            defaults.set(true, forKey: "historyRecordImages")
            for (key, value) in ["historyTextCount": 13, "historyAudioCount": 7, "historyImageCount": 5,
                                 "historyTextDays": 30, "historyAudioDays": 30, "historyImageDays": 30] {
                defaults.set(value, forKey: key)
            }
            app.packages.setAutoTranslation(false)
            app.languages = LanguageSelection(sourceID: "en", targetID: "es", automaticRequested: false)
            await app.selectTranslation(.opusDirections)
            await app.history.confirmPolicy()
            let packages = try await e11UpdatePackages(app, context)
            let source = "Please keep the two blue boxes beside door seven."
            let translated = try await e11UpdateTranslate(app, text: source)
            report[source] = translated
            await app.history.applyRecordingSettings()
            let audioURL = try context.url(context.input.audio)
            let savedAudioID = try await app.history.store.saveOriginalRecording(audioURL, text: context.input.audioText, language: .russian)
            let audioID = try XCTUnwrap(savedAudioID, "Own original-audio history was not saved")
            await app.shutdown()
            _ = defaults.synchronize()
            let snapshot = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: report)
            try mlxAcceptanceRequire(snapshot.entries.count == 2 && snapshot.attachments.count == 1,
                                     "Baseline must contain exactly the translation and own original audio")
            let recording = try XCTUnwrap(snapshot.entries.first { $0.id == audioID })
            try mlxAcceptanceRequire(recording.kind == .originalRecording && recording.hasAudio && !recording.hasImage &&
                                     recording.source == .russian && recording.target == .russian &&
                                     recording.text?.original == context.input.audioText && recording.text?.translation == "",
                                     "Original recording ID, label or language differs from the submitted owned audio")
            let attachment = "test-data/History/" + audioID.uuidString + ".m4a"
            try mlxAcceptanceRequire(snapshot.attachments[attachment] == context.input.audioPin,
                                     "Stored original recording bytes differ from the owned input")
            let textEntry = try XCTUnwrap(snapshot.entries.first { $0.id != audioID })
            try e11UpdateRequireTranslation(textEntry, source: source, translation: translated)
            try e11UpdateWrite(snapshot, context.control.appendingPathComponent("baseline.snapshot.json"))
            try e11UpdateWrite(snapshot, context.output.appendingPathComponent("report.json"))
        } catch {
            await app.shutdown()
            try? e11UpdateWrite(["status": "failed", "error": String(describing: error),
                                "phase": "seed", "cleanup": "Explicit owned preference restore required"], context.output.appendingPathComponent("failure.json"))
            throw error
        }
    }

    @MainActor func testE11OwnedUpdateVerify() async throws {
        let context = try e11UpdateContext("verify")
        let baseline = context.control.appendingPathComponent("baseline.snapshot.json")
        let baselineSHA = try mlxAcceptanceSHA(baseline)
        try mlxAcceptanceRequire(baselineSHA == ProcessInfo.processInfo.environment["KAT_E11_UPDATE_BASELINE_SHA256"],
                                 "Baseline snapshot changed after the seed run")
        let old = try JSONDecoder().decode(E11UpdateSnapshot.self, from: Data(contentsOf: baseline))
        let app = AppModel()
        do {
            let initialPreferences = try e11UpdatePreferences(context.bundleID)
            let samePreferences = try e11UpdateSamePreferences(old.preferences, initialPreferences)
            try mlxAcceptanceRequire(samePreferences && app.packages.selectedTranslation == .opusDirections &&
                                     !app.packages.autoTranslation && app.languages.sourceID == "en" &&
                                     app.languages.targetID == "es" && !app.languages.automaticRequested,
                                     "New binary did not restore actual saved selections")
            let packages = try await e11UpdatePackages(app, context)
            let initial = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: [:])
            try e11UpdateCompare(old, initial)
            try e11UpdateWrite(initial, context.output.appendingPathComponent("before-new-request.json"))
            let source = "Please leave the red box beside the blue table."
            let translated = try await e11UpdateTranslate(app, text: source)
            await app.shutdown()
            let after = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: [source: translated])
            try mlxAcceptanceRequire(after.entries.count == old.entries.count + 1 &&
                                     old.entries.allSatisfy { after.entries.contains($0) } &&
                                     after.files == old.files && after.attachments == old.attachments,
                                     "A fresh request damaged prior history or installed models")
            let oldIDs = Set(old.entries.map(\.id))
            let added = after.entries.filter { !oldIDs.contains($0.id) }
            try mlxAcceptanceRequire(added.count == 1, "Exactly one new history ID must be created")
            let addedEntry = try XCTUnwrap(added.first)
            try e11UpdateRequireTranslation(addedEntry, source: source, translation: translated)
            try e11UpdateWrite(after, context.control.appendingPathComponent("candidate.snapshot.json"))
            try e11UpdateWrite(after, context.output.appendingPathComponent("report.json"))
        } catch {
            await app.shutdown()
            try? e11UpdateWrite(["status": "failed", "error": String(describing: error),
                                "phase": "verify", "cleanup": "Explicit owned preference restore required"], context.output.appendingPathComponent("failure.json"))
            throw error
        }
    }

    @MainActor func testE11OwnedUpdateRollback() async throws {
        let context = try e11UpdateContext("rollback")
        let path = context.control.appendingPathComponent("candidate.snapshot.json")
        let digest = try mlxAcceptanceSHA(path)
        try mlxAcceptanceRequire(digest == ProcessInfo.processInfo.environment["KAT_E11_UPDATE_BASELINE_SHA256"],
                                 "Candidate state changed before rollback observation")
        let previous = try JSONDecoder().decode(E11UpdateSnapshot.self, from: Data(contentsOf: path))
        let app = AppModel()
        do {
            let packages = try await e11UpdatePackages(app, context)
            let restored = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: [:])
            try e11UpdateCompare(previous, restored)
            let source = "Please keep the receipt until Friday."
            let translated = try await e11UpdateTranslate(app, text: source)
            await app.shutdown()
            let final = try await e11UpdateSnapshot(context, app: app, packages: packages, translations: [source: translated])
            try mlxAcceptanceRequire(final.entries.count == previous.entries.count + 1 &&
                                     previous.entries.allSatisfy { final.entries.contains($0) } &&
                                     final.files == previous.files && final.attachments == previous.attachments,
                                     "Retained Bn binary did not preserve candidate-created data")
            let previousIDs = Set(previous.entries.map(\.id))
            let added = final.entries.filter { !previousIDs.contains($0.id) }
            try mlxAcceptanceRequire(added.count == 1, "Rollback request must create one new history ID")
            let addedEntry = try XCTUnwrap(added.first)
            try e11UpdateRequireTranslation(addedEntry, source: source, translation: translated)
            try e11UpdateWrite(final, context.output.appendingPathComponent("report.json"))
        } catch {
            await app.shutdown()
            try? e11UpdateWrite(["status": "failed", "error": String(describing: error),
                                "phase": "rollback", "cleanup": "Explicit owned preference restore required"], context.output.appendingPathComponent("failure.json"))
            throw error
        }
    }

    @MainActor func testE11OwnedUpdateRestorePreferences() throws {
        let context = try e11UpdateContext("cleanup")
        let original = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(contentsOf: context.originalDefaults), format: nil) as? [String: Any])
        // Root reserves this disposable test container through completion. Restore only
        // keys this fixture/startup can change; all other existing settings remain intact.
        for key in e11UpdatePreferenceKeys {
            if let value = original[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        _ = UserDefaults.standard.synchronize()
        let current = UserDefaults.standard.persistentDomain(forName: context.bundleID) ?? [:]
        let beforeSubset = original.filter { e11UpdatePreferenceKeys.contains($0.key) }
        let afterSubset = current.filter { e11UpdatePreferenceKeys.contains($0.key) }
        try mlxAcceptanceRequire(NSDictionary(dictionary: beforeSubset).isEqual(NSDictionary(dictionary: afterSubset)),
                                 "Owned preferences were not restored")
        try e11UpdateWrite(["status": "passed", "scope": "Only declared disposable-domain keys restored; data/history/models retained",
                            "originalDefaultsSHA256": try mlxAcceptanceSHA(context.originalDefaults)],
                           context.output.appendingPathComponent("report.json"))
    }
}


// END OWNED E11 UPDATE FIXTURE
