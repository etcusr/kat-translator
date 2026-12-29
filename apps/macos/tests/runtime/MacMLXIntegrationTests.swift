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
    func testUkrainianSourceHintIsCountedBeforeGeneration() throws {
        let text = "Дякую за допомогу!"
        let request = MLXTranslationPlan.request(text, source: .lang_uk, target: .russian)
        XCTAssertTrue(request.prefix.contains("Ukrainian into Russian"))
        XCTAssertEqual(request.text, text)
        XCTAssertEqual(request.suffix, TranslationModel.index9B.suffix)
        var prompts: [String] = []
        _ = try MLXTranslationPlan.prepare(text, source: .lang_uk, target: .russian,
            candidate: nil, smallChunks: true, cancelled: { false }) { prefix, _, _ in
                if !prefix.isEmpty { prompts.append(prefix) }
                return 16
            }
        XCTAssertEqual(prompts, [request.prefix])
        let reverse = MLXTranslationPlan.request("Спасибо!", source: .russian, target: .lang_uk)
        XCTAssertEqual(reverse.prefix, TranslationModel.index9B.prefix(source: .russian, target: .lang_uk))
    }

    func testFinnishSourceHintIsCountedBeforeGeneration() throws {
        let text = "Lumi on viisivuotias tyttö."
        let request = MLXTranslationPlan.request(text, source: .lang_fi, target: .english)
        XCTAssertTrue(request.prefix.contains("Finnish into English"))
        XCTAssertEqual(request.text, text)
        XCTAssertEqual(request.suffix, TranslationModel.index9B.suffix)
        var prompts: [String] = []
        _ = try MLXTranslationPlan.prepare(text, source: .lang_fi, target: .english,
            candidate: nil, smallChunks: true, cancelled: { false }) { prefix, _, _ in
                if !prefix.isEmpty { prompts.append(prefix) }
                return 16
            }
        XCTAssertEqual(prompts, [request.prefix])
        for (from, to) in [(SpeechLanguage.lang_fi, SpeechLanguage.russian), (.russian, .english)] {
            let other = MLXTranslationPlan.request(text, source: from, target: to)
            XCTAssertEqual(other.prefix, TranslationModel.index9B.prefix(source: from, target: to))
        }
    }

    func testStreamingChunkCompletionOnlyFillsMissingOrCorrectedEndings() {
        let probe = MLXPartialProbe()
        let first = MLXPartialReporter(completed: "", report: { probe.receive($0) })
        first.receive("Hello.")
        first.finish("Hello.")
        let next = MLXPartialReporter(completed: "Hello.", separator: "\n\n", report: { probe.receive($0) })
        next.receive("World")
        next.finish("World!")
        let silent = MLXPartialReporter(completed: "Hello.\n\nWorld!", report: { probe.receive($0) })
        silent.finish("Again.")
        XCTAssertEqual(probe.values, ["Hello.", "Hello.\n\nWorld", "Hello.\n\nWorld!", "Hello.\n\nWorld! Again."])
    }

    func testStreamingChunkUsesTargetSpacingAndPreservesHardBreaks() {
        let probe = MLXPartialProbe()
        let next = MLXPartialReporter(completed: "駅です。", report: { probe.receive($0) })
        next.receive("次")
        next.finish("次は上海です。")
        let paragraph = MLXPartialReporter(completed: "到达了。", separator: "\n\n", report: { probe.receive($0) })
        paragraph.finish("请下车。")
        XCTAssertEqual(probe.values, ["駅です。次", "駅です。次は上海です。", "到达了。\n\n请下车。"])
    }

    func testVoxOverflowRetainsOneLineBreakInStreamAndResult() async throws {
        guard ProcessInfo.processInfo.environment["KAT_AUTO_ROUTING_INTEGRATION"] == "1" else {
            throw XCTSkip("Opt-in bundled VoxNexus model")
        }
        let engine = VoxTranslationBackend()
        try await engine.load(modelURL: try XCTUnwrap(CompactPack.bundledVoxURL))
        // Two equally long records exceed the pinned encoder's token budget.
        // The middle split falls between the period and a single line break.
        let source = (1...2).map { line in
            (1...14).map { "Train \(line)0\($0) leaves the station at 12:45 and arrives in Moscow at 16:30." }
                .joined(separator: " ")
        }.joined(separator: "\n")
        let probe = MLXPartialProbe()
        let result = try await engine.translateProvisional(text: source, source: .english, target: .chinese,
            progress: { _ in }, partial: { probe.receive($0) })
        await engine.unload()
        XCTAssertGreaterThan(result.fragments, 1)
        XCTAssertEqual(result.text.filter(\.isNewline).count, 1)
        XCTAssertEqual(result.text.split(whereSeparator: \.isNewline).count, 2)
        XCTAssertEqual(probe.values.last, result.text)
    }

    func testPreflightReusesOnlyUnchangedSourceTokens() throws {
        for input in ["Hello.", "  Hello.\n"] {
            var sources: [String] = [], prompts = 0
            let plan = try MLXTranslationPlan.prepare(input, source: .english, target: .russian,
                candidate: nil, smallChunks: true, cancelled: { false }) { prefix, text, suffix in
                    if prefix.isEmpty && suffix.isEmpty { sources.append(text) } else { prompts += 1 }
                    return prefix.count + text.count + suffix.count
                }
            XCTAssertEqual(plan.pieces, [input])
            XCTAssertEqual(prompts, 1)
            XCTAssertEqual(sources, input == "Hello." ? [input] : [input, "Hello."])
        }
    }

    func testPreflightStopsAtCancellationOrTokenizerFailure() {
        let input = String(repeating: "Test. ", count: 500)
        for cancel in [true, false] {
            var calls = 0
            XCTAssertThrowsError(try MLXTranslationPlan.prepare(input, source: .english, target: .russian,
                candidate: nil, smallChunks: false, cancelled: { cancel && calls > 0 }) { _, _, _ in
                    calls += 1
                    return cancel ? 2000 : -1
                }) { error in
                    if cancel { XCTAssertTrue(error is CancellationError) }
                    else if case PipelineError.inference = error { }
                    else { XCTFail("Unexpected preflight error: \(error)") }
                }
            XCTAssertEqual(calls, 1)
        }
    }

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
            let flag = try! MLXTranslationFlag()
            if precancel { flag.cancel() }
            let timer = DispatchGroup()
            if during {
                timer.enter()
                DispatchQueue.global().asyncAfter(deadline: .now()+0.05) { flag.cancel(); timer.leave() }
            }
            var out = [CChar](repeating: 0, count: capacity); var first = -1.0
            let code = withExtendedLifetime(flag) {
                kat_mlx_run(engine, request.prefix, text, request.suffix, flag.pointer, &out, out.count, &first)
            }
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
        XCTAssertEqual(snapshots.last, routed.text)
        XCTAssertEqual(snapshots.filter { $0 == routed.text }.count, 1, "Do not repeat the last streamed text at the chunk boundary")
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
        do {
            _ = try await backend.translate(text: request.text, source: .russian, target: .english, progress: { update in
                if update.completedParts == update.totalParts { backend.cancel() }
            })
            XCTFail("Cancellation at the final progress update must not return success")
        } catch is CancellationError { }
        let afterCancel = try await backend.translate(text: request.text, source: .russian, target: .english)
        XCTAssertEqual(afterCancel.text, clean.1)
        XCTAssertEqual(cancelledPartials.values.count, 1, "Reused engine must not call an old request")
        await backend.releaseIdleMemory()
        let afterPressure = try await backend.translate(text: request.text, source: .russian, target: .english)
        XCTAssertEqual(afterPressure.text, clean.1, "An idle release must preserve the selected model and translation")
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
