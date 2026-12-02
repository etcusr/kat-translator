import XCTest
import Darwin
import CryptoKit
import OfflineCore
@testable import Kat_translator

final class OpusGPUIntegrationTests: XCTestCase {
    func testRealMetalDirectionsCancellationAndReuse() async throws {
        guard ProcessInfo.processInfo.environment["KAT_OPUS_GPU_TEST"] == "1" else { throw XCTSkip("Opt-in GPU weights") }
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["KAT_OPUS_GPU_PATH"])
        let backend = OpusGPUTranslationBackend()
        try await backend.load(modelURL: URL(fileURLWithPath: path))
        for (source, target, text) in [(SpeechLanguage.english, SpeechLanguage.russian, "Hello, how are you?"),
            (.english, .lang_uk, "Hello, how are you?"), (.english, .lang_be, "Hello, how are you?"),
            (.russian, .english, "Я хотел бы забронировать номер в отеле."),
            (.lang_uk, .english, "Я хотів би забронювати номер у готелі."),
            (.lang_be, .english, "Я хацеў бы забраніраваць нумар у гатэлі.")] {
            let result = try await backend.translate(text: text, source: source, target: target)
            XCTAssertFalse(result.text.isEmpty); XCTAssertNotEqual(result.text, text)
            print("OPUS_GPU_DIRECTION \(source.rawValue) \(target.rawValue) \(result.text)")
        }
        // Audit 22.10 (B25): both directions stay loaded, so a dialogue turn does not reload a model.
        let pid = try XCTUnwrap(backend.workerProcessIdentifier)
        for (source, target, text) in [(SpeechLanguage.english, SpeechLanguage.russian, "Hello, how are you?"),
            (.russian, .english, "Я хотел бы забронировать номер в отеле.")] {
            let start = ProcessInfo.processInfo.systemUptime
            _ = try await backend.translate(text: text, source: source, target: target)
            let seconds = ProcessInfo.processInfo.systemUptime - start
            print("OPUS_GPU_SWITCH \(source.rawValue) \(target.rawValue) \(seconds)")
            XCTAssertLessThan(seconds, 1)
        }
        let task = Task { try await backend.translate(text: String(repeating: "This is a long translation. ", count: 100), source: .english, target: .russian) }
        try await Task.sleep(nanoseconds: 500_000_000)
        let cancelStart = ProcessInfo.processInfo.systemUptime; task.cancel()
        do { _ = try await task.value; XCTFail("Cancellation ignored") } catch is CancellationError {} catch { XCTFail("Wrong cancellation: \(error)") }
        let cancelSeconds = ProcessInfo.processInfo.systemUptime - cancelStart
        print("OPUS_GPU_CANCEL \(cancelSeconds)")
        XCTAssertLessThan(cancelSeconds, 1)
        XCTAssertEqual(backend.workerProcessIdentifier, pid, "Cancellation must keep the warm worker")
        let text = "He hastened to clarify that this assumption was purely preliminary and required careful verification."
        let againStart = ProcessInfo.processInfo.systemUptime
        let again = try await backend.translate(text: text, source: .english, target: .russian)
        print("OPUS_GPU_AFTER_CANCEL \(ProcessInfo.processInfo.systemUptime - againStart)")
        XCTAssertFalse(again.text.isEmpty)
        XCTAssertEqual(backend.workerProcessIdentifier, pid)
        await backend.unload()
        let router = RoutedTranslationBackend()
        try await router.load(modelURL: URL(fileURLWithPath: path), model: .opusBig)
        let routed = try await router.translate(text: text, source: .english, target: .russian)
        XCTAssertEqual(routed.text, again.text)
        await router.unload()
        print("OPUS_GPU_INTEGRATION_OK device=mps:0 fp16=true sixDirections=true cancel=true reuse=true routed=true")
    }
    private func requireE05Resources() throws {
        let environment = ProcessInfo.processInfo.environment
        let receiptPath = try XCTUnwrap(environment["KAT_E05_RESOURCE_RECEIPT"])
        let receiptSHA = try XCTUnwrap(environment["KAT_E05_RESOURCE_SHA256"])
        let data = try Data(contentsOf: URL(fileURLWithPath: receiptPath))
        func sha(_ bytes: Data) -> String { SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() }
        guard sha(data) == receiptSHA.lowercased() else {
            XCTFail("E05 resource receipt changed"); throw PipelineError.inference
        }
        let receipt = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let files = try XCTUnwrap(receipt["files"] as? [String: String])
        guard receipt["schema"] as? Int == 1, !files.isEmpty,
              files.keys.contains(where: { $0.hasSuffix("/OpusPython/opus_gpu.py") }),
              files.keys.contains(where: { $0.contains("OpusRuntime.framework/") && $0.hasSuffix("/OpusRuntime") }) else {
            XCTFail("Missing pinned E05 worker/native resource"); throw PipelineError.inference
        }
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents").standardizedFileURL
        for (relative, expected) in files.sorted(by: { $0.key < $1.key }) {
            guard !relative.hasPrefix("/"), !relative.split(separator: "/").contains("..") else { throw PipelineError.inference }
            let file = contents.appendingPathComponent(relative).standardizedFileURL
            guard file.path.hasPrefix(contents.path + "/"), sha(try Data(contentsOf: file)) == expected.lowercased() else {
                XCTFail("Packed E05 resource changed: " + relative); throw PipelineError.inference
            }
        }
        print("E05_APP_RESOURCE_PINS_OK", receiptSHA, files.count)
    }

    private func recordE05(_ name: String, sources: [String], outputs: [String]) throws {
        let data = try JSONSerialization.data(withJSONObject: ["name": name, "sources": sources, "outputs": outputs], options: [.sortedKeys])
        print("E05_APP_OUTPUT", String(decoding: data, as: UTF8.self))
    }

    @MainActor func testRealReadyBatchesTextOCRAndScalarVoiceParity() async throws {
        guard ProcessInfo.processInfo.environment["KAT_OPUS_GPU_TEST"] == "1" else { throw XCTSkip("Opt-in E05 GPU weights") }
        try requireE05Resources()
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["KAT_OPUS_GPU_PATH"])
        // Selector retained; selected scalar3 and ready5 now have independent known oracles.
        let packedWorker = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/OpusPython/opus_gpu.py")
        let workerSHA = SHA256.hash(data: try Data(contentsOf: packedWorker)).map { String(format: "%02x", $0) }.joined()
        guard workerSHA == "db439c4bcb33ad700670bf4f967539cf7bc35cef46f1bb4e5de6ccd8640871a8" else {
            XCTFail("This live selected-profile test requires the admitted E09 worker; historical E05 uses its frozen test source")
            throw PipelineError.inference
        }
        let worker = OpusGPUTranslationBackend()
        let router = RoutedTranslationBackend(opus: worker)
        let image = ImageTranslationSession(backend: router)
        do {
        await image.prepare(URL(fileURLWithPath: path), model: .opusBig)
        XCTAssertTrue(image.ready)
        // Known E05 batch8/beam5 sources and actual outputs; scalar uses separate bridge cards.
        let texts = [
            "Machine 42 must remain switched off until the inspection is complete.",
            "Replace the blue cable, but keep the red connector.",
            "If the pressure exceeds 3.2 bar, close valve B before opening valve A.",
            "The final inspection is scheduled for Thursday, not Tuesday.",
            "The ferry departs from pier 6 at 21:10.",
            "The ticket includes a bicycle but does not include a car.",
            "Passengers who arrive after boarding closes must contact Lea at the desk.",
            "Do not cancel the return journey when changing the outward date."
        ]
        // Retained actual E05 app-outputs SHA4af199ec…; no output is computed from scalar here.
        let expectedReady = [
            "Машина 42 должна оставаться выключенной до тех пор, пока проверка не будет завершена.",
            "Замените синий кабель, но сохраните красный разъем.",
            "Если давление превышает 3,2 бара, то перед открытием клапана А закрывают клапан В.",
            "Окончательная проверка назначена на четверг, а не на вторник.",
            "Паром отправляется с пирса 6 в 21:10.",
            "Билет включает в себя велосипед, но не включает в себя автомобиль.",
            "Пассажиры, прибывающие после закрытия посадки, должны связаться с Леа за стойкой.",
            "Не отменяйте обратный рейс при изменении даты выезда."
        ]
        // Actual successful E09 bridge decision SHA2dd6ec16…; each scalar output is independent.
        let scalarCases: [(SpeechLanguage, SpeechLanguage, String, String)] = [
            (.english, .russian, "Leave the blue box in room 204, but do not open it.", "Оставьте синюю коробку в комнате 204, но не открывайте ее."),
            (.russian, .english, "Оставьте синюю коробку в комнате 204, но не открывайте её.", "Leave the blue box in room 204, but do not open it.")
        ]
        var scalarOutputs: [String] = []
        for (source, target, text, expected) in scalarCases {
            let result = try await router.translate(text: text, source: source, target: target)
            scalarOutputs.append(result.text)
            XCTAssertEqual(result.text, expected, "Scalar must match its actual bridge oracle")
        }
        try recordE05("big-selected-scalar-oracles", sources: scalarCases.map { $0.2 }, outputs: scalarOutputs)
        let pid = try XCTUnwrap(worker.workerProcessIdentifier)
        let document = texts.joined(separator: "\n\n")
        let ready = try await router.translateReady(texts: [document], source: .english, target: .russian,
            progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(ready.items.count, 1)
        XCTAssertEqual(ready.items.first?.text, expectedReady.joined(separator: "\n\n"))
        let blocks = texts.enumerated().map { index, text in
            ImageTextBlock(text: text, box: .init(x: 0, y: Double(index) / 8, width: 1, height: 0.1))
        }
        image.submit(blocks, source: .english, target: .russian)
        await image.waitForIdle()
        XCTAssertTrue(image.complete); XCTAssertNil(image.error)
        XCTAssertEqual(image.translated.map(\.original), texts)
        XCTAssertEqual(image.translated.map(\.translation), expectedReady)
        XCTAssertEqual(image.translated.map(\.box), blocks.map(\.box))
        // Request-level cancellation; the separate worker probe observes the native generation phase.
        let cancelled = Task {
            try await router.translateReady(texts: Array(repeating: document, count: 8), source: .english, target: .russian,
                progress: { _, _ in }, completed: { _, _ in })
        }
        try await Task.sleep(nanoseconds: 100_000_000); cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Ready request ignored cancellation") }
        catch is CancellationError {} catch { XCTFail("Wrong ready cancellation: \(error)") }
        let voice = try await router.translate(text: scalarCases[0].2, source: scalarCases[0].0, target: scalarCases[0].1)
        XCTAssertEqual(voice.text, scalarCases[0].3, "Voice's scalar API must preserve its independent oracle after cancellation")
        XCTAssertEqual(worker.workerProcessIdentifier, pid)
        try recordE05("big-scalar-and-ocr", sources: texts, outputs: image.translated.map(\.translation))
        try recordE05("big-ready-text", sources: [document], outputs: ready.items.map(\.text))
        await image.close()
        XCTAssertNil(worker.workerProcessIdentifier)
        print("E05_APP_BIG_READY_OK text=true ocr=true scalar=true independentProfileOracles=true cancellation=request-level reuse=true")
        } catch {
            await image.close()
            throw error
        }
    }

    func testRealDirectionsReadyBatchAndScalarParity() async throws {
        guard ProcessInfo.processInfo.environment["KAT_OPUS_DIRECTIONS_TEST"] == "1" else { throw XCTSkip("Opt-in E05 direction packages") }
        try requireE05Resources()
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["KAT_OPUS_DIRECTIONS_PATH"])
        let backend = RoutedTranslationBackend()
        try await backend.load(modelURL: URL(fileURLWithPath: path), model: .opusDirections)
        // Frozen E05 delivery fixture. The separate quality review retains the known sensor wording change.
        let texts = [
            "В накладной указаны семь шкафов и четырнадцать полок.",
            "Шкаф с синей меткой оставьте в комнате 308.",
            "Ирина подписывает акт только после того, как Павел проверит замки.",
            "Если повреждена упаковка, сфотографируйте её до вскрытия."
        ]
        var scalar: [String] = []
        for text in texts {
            let result = try await backend.translate(text: text, source: .russian, target: .german)
            scalar.append(result.text)
        }
        let ready = try await backend.translateReady(texts: texts, source: .russian, target: .german,
            progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(ready.items.map(\.text), scalar, "Swift pointers, batch2 order, and scalar native output must agree")
        let long = texts.joined(separator: "\n\n")
        let cancelled = Task {
            try await backend.translateReady(texts: Array(repeating: long, count: 8), source: .russian, target: .german,
                progress: { _, _ in }, completed: { _, _ in })
        }
        try await Task.sleep(nanoseconds: 100_000_000); cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Native ready request ignored cancellation") }
        catch is CancellationError {} catch { XCTFail("Wrong native cancellation: \(error)") }
        let again = try await backend.translate(text: texts[0], source: .russian, target: .german)
        XCTAssertEqual(again.text, scalar[0])
        let reverse = "Am Mittwoch öffnet die Ausstellung erst um 10:45 Uhr."
        let reverseScalar = try await backend.translate(text: reverse, source: .german, target: .russian)
        let reverseReady = try await backend.translateReady(texts: [reverse], source: .german, target: .russian,
            progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(reverseReady.items.first?.text, reverseScalar.text)
        try recordE05("directions-ready", sources: texts, outputs: ready.items.map(\.text))
        try recordE05("directions-reverse", sources: [reverse], outputs: reverseReady.items.map(\.text))
        await backend.unload()
        print("E05_APP_DIRECTIONS_READY_OK batch=2 scalar=true cancellation=request-level recovery=true")
    }

}


// E06 opt-in hosted-app tests. The E05 resource receipt schema is deliberately reused;
// only the test driver and Swift cache capacity vary. This does not exercise ASR/TTS.
private struct E06Turn: Codable, Sendable {
    let id: String
    let source: String
    let target: String
    let text: String
}
private struct E06Corpus: Decodable { let cases: [E06Turn] }

private struct E06AppMemorySample: Codable, Sendable {
    let uptime: Double
    let pid: Int32
    let footprintBytes: UInt64
    let residentBytes: UInt64
    let lifetimeFootprintPeakBytes: UInt64
    let lifetimeResidentPeakBytes: UInt64
    let thermalState: Int

    static func capture() throws -> Self {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let capacity = Int(count)
        let code = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard code == KERN_SUCCESS else { throw PipelineError.inference }
        return Self(uptime: ProcessInfo.processInfo.systemUptime,
            pid: ProcessInfo.processInfo.processIdentifier,
            footprintBytes: info.phys_footprint, residentBytes: info.resident_size,
            lifetimeFootprintPeakBytes: UInt64(max(0, info.ledger_phys_footprint_peak)),
            lifetimeResidentPeakBytes: info.resident_size_peak,
            thermalState: ProcessInfo.processInfo.thermalState.rawValue)
    }
}

/// One owned task samples the hosted app; the actor bounds and isolates its buffer.
private actor E06AppMemorySampler {
    private var values: [E06AppMemorySample] = []
    private var failure: String?
    func capture() throws -> E06AppMemorySample {
        guard values.count < 4096 else { throw PipelineError.inference }
        let value = try E06AppMemorySample.capture()
        values.append(value)
        return value
    }
    func run() async {
        while !Task.isCancelled {
            do {
                _ = try capture()
                try await Task.sleep(nanoseconds: 100_000_000)
            } catch is CancellationError { return }
            catch { failure = String(describing: error); return }
        }
    }
    func between(_ start: Double, _ end: Double) -> [E06AppMemorySample] {
        values.filter { $0.uptime >= start && $0.uptime <= end }
    }
    func finish() throws -> [E06AppMemorySample] {
        guard failure == nil else { throw PipelineError.inference }
        return values
    }
}

extension OpusGPUIntegrationTests {
    private func e06Object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
    private func e06Record(_ value: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        print("E06_APP_JSON", String(decoding: data, as: UTF8.self))
    }
    private func e06Language(_ code: String) throws -> SpeechLanguage {
        switch code {
        case "en": return .english
        case "es": return .spanish
        case "ru": return .russian
        case "de": return .german
        default: throw PipelineError.inference
        }
    }
    private func e06Inputs() throws -> (URL, [E06Turn]) {
        let env = ProcessInfo.processInfo.environment
        guard env["KAT_E06_APP_TEST"] == "1" else { throw XCTSkip("Opt-in E06 public direction fixtures") }
        try requireE05Resources()
        let root = URL(fileURLWithPath: try XCTUnwrap(env["KAT_OPUS_DIRECTIONS_PATH"]))
        let data = try Data(contentsOf: URL(fileURLWithPath: try XCTUnwrap(env["KAT_E06_CORPUS_PATH"])))
        let expected = try XCTUnwrap(env["KAT_E06_CORPUS_SHA256"])
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(expected, "2688770bf149a312e84ccb6de3826ab0ae54565c8c44ac02b5d46be8de647ee1")
        guard digest == expected else { throw PipelineError.inference }
        let turns = try JSONDecoder().decode(E06Corpus.self, from: data).cases
        guard turns.map(\.id) == ["e06-en-es-one", "e06-es-en-one", "e06-en-es-two", "e06-es-en-two"],
              turns.map({ $0.source + "-" + $0.target }) == ["en-es", "es-en", "en-es", "es-en"] else {
            throw PipelineError.inference
        }
        return (root, turns)
    }

    /// One block per fresh xcodebuild test-without-building invocation and app PID.
    func testRealDirectionResidencyMeasuredBlock() async throws {
        let (root, turns) = try e06Inputs()
        let env = ProcessInfo.processInfo.environment
        let capacity = try XCTUnwrap(Int(try XCTUnwrap(env["KAT_E06_CAPACITY"])))
        guard (1...2).contains(capacity) else { throw PipelineError.inference }
        let block = try XCTUnwrap(env["KAT_E06_BLOCK_ID"])
        let native = OpusTranslationBackend(directionCapacity: capacity, recordCacheEvents: false)
        let idleWorker = OpusGPUTranslationBackend()
        let router = RoutedTranslationBackend(opus: idleWorker, opusDirections: native)
        let sampler = E06AppMemorySampler()
        let samplingTask = Task(priority: .utility) { await sampler.run() }
        var references: [String: String] = [:]
        var measured = 0
        do {
            try await router.load(modelURL: root, model: .opusDirections)
            XCTAssertNil(idleWorker.workerProcessIdentifier)
            let initial = await native.cacheDiagnostics()
            XCTAssertEqual(initial.memoryPressureSourceRegistered, capacity > 1)
            XCTAssertEqual(initial.configuredCapacity, capacity)
            try e06Record(["type": "metadata", "block": block, "capacity": capacity,
                "pid": ProcessInfo.processInfo.processIdentifier, "worker_pid": NSNull(),
                "corpus_sha256": env["KAT_E06_CORPUS_SHA256"]!,
                "fixture_root": root.path, "expected_measured": 40,
                "scope": "Hosted Mac app process with this MT fixture; no ASR or TTS",
                "time_scope": "Awaited actual routed scalar request including queue, package lookup, create and prepare",
                "memory_interval_seconds": 0.1, "cache_events_recorded": false,
                "first_token_seconds": NSNull(), "initial_cache": try e06Object(initial)])
            let phases: [(String, Int, [E06Turn])] =
                [("warmup", 0, [turns[2], turns[3]]), ("conditioning", 0, turns)] +
                (1...10).map { ("measurement", $0, turns) }
            for (phase, pass, items) in phases {
                for turn in items {
                    let beforeCache = await native.cacheDiagnostics()
                    let beforeMemory = try await sampler.capture()
                    guard beforeMemory.thermalState < 2 else { throw PipelineError.inference }
                    let source = try e06Language(turn.source), target = try e06Language(turn.target)
                    let started = ProcessInfo.processInfo.systemUptime
                    let result = try await router.translate(text: turn.text, source: source, target: target)
                    let finished = ProcessInfo.processInfo.systemUptime
                    let afterMemory = try await sampler.capture()
                    let afterCache = await native.cacheDiagnostics()
                    let samples = await sampler.between(beforeMemory.uptime, afterMemory.uptime)
                    XCTAssertFalse(result.text.isEmpty)
                    if let reference = references[turn.id] { XCTAssertEqual(result.text, reference) }
                    else { references[turn.id] = result.text }
                    XCTAssertTrue(samples.allSatisfy { $0.thermalState < 2 })
                    XCTAssertEqual(afterCache.pressureState, .normal)
                    // A system .normal notification is allowed. Warning/critical trimming is caught
                    // by normal state, resident/live bounds and exact per-request prepare/hit assertions.
                    XCTAssertEqual(afterCache.injectedPressureEvents, 0)
                    XCTAssertLessThanOrEqual(afterCache.peakLiveContexts, capacity)
                    if phase != "warmup" {
                        XCTAssertEqual(afterCache.liveContexts, capacity)
                        XCTAssertEqual(afterCache.preparedContexts, capacity)
                    }
                    XCTAssertNil(afterCache.activeContextID)
                    XCTAssertTrue(afterCache.events.isEmpty)
                    let prepares = afterCache.prepareSuccesses - beforeCache.prepareSuccesses
                    let calls = afterCache.prepareCalls - beforeCache.prepareCalls
                    let creates = afterCache.creates - beforeCache.creates
                    let hits = afterCache.cacheHits - beforeCache.cacheHits
                    if phase == "measurement" {
                        measured += 1
                        XCTAssertEqual(prepares, capacity == 1 ? 1 : 0)
                        XCTAssertEqual(calls, prepares)
                        XCTAssertEqual(creates, prepares)
                        XCTAssertEqual(hits, capacity == 2 ? 1 : 0)
                    }
                    try e06Record(["type": "result", "block": block, "capacity": capacity,
                        "phase": phase, "pass_number": pass, "id": turn.id,
                        "input": try e06Object(turn), "output": result.text, "code": 0,
                        "full_request_seconds": finished - started,
                        "backend_processing_seconds": result.processingSeconds,
                        "first_token_seconds": NSNull(), "include_in_performance": phase == "measurement",
                        "app_pid": ProcessInfo.processInfo.processIdentifier, "worker_pid": NSNull(),
                        "memory_samples": try e06Object(samples),
                        "cache_before": try e06Object(beforeCache), "cache_after": try e06Object(afterCache),
                        "prepare_success_delta": prepares, "prepare_call_delta": calls,
                        "create_delta": creates, "cache_hit_delta": hits])
                }
            }
            XCTAssertEqual(measured, 40)
            let beforeUnload = await native.cacheDiagnostics()
            await router.unload()
            let afterUnload = await native.cacheDiagnostics()
            let afterUnloadMemory = try await sampler.capture()
            XCTAssertEqual(afterUnload.liveContexts, 0)
            XCTAssertEqual(afterUnload.creates, afterUnload.frees)
            XCTAssertNil(idleWorker.workerProcessIdentifier)
            samplingTask.cancel(); await samplingTask.value
            let allSamples = try await sampler.finish()
            try e06Record(["type": "completed", "block": block, "capacity": capacity,
                "pid": ProcessInfo.processInfo.processIdentifier, "measured": measured,
                "warmup": 2, "conditioning": 4, "before_unload": try e06Object(beforeUnload),
                "after_unload": try e06Object(afterUnload), "after_unload_memory": try e06Object(afterUnloadMemory),
                "all_memory_samples": try e06Object(allSamples), "worker_pid": NSNull()])
        } catch {
            samplingTask.cancel(); await samplingTask.value
            await router.unload()
            try? e06Record(["type": "failed", "block": block, "error": String(describing: error)])
            throw error
        }
    }

    /// Functional route/LRU/cancel/pressure checks run separately from timed blocks.
    func testRealDirectionResidencyLifecycle() async throws {
        let (root, turns) = try e06Inputs()
        let native = OpusTranslationBackend(directionCapacity: 2, recordCacheEvents: true)
        let idleWorker = OpusGPUTranslationBackend()
        let router = RoutedTranslationBackend(opus: idleWorker, opusDirections: native)
        let third = E06Turn(id: "e06-pool-C", source: "ru", target: "de",
            text: "Отнесите белую коробку к двери номер шесть.")
        let sequence = [turns[0], turns[1], turns[0], third, turns[1]]
        var outputs: [String: String] = [:]
        do {
            try await router.load(modelURL: root, model: .opusDirections)
            for turn in sequence {
                let value = try await router.translate(text: turn.text,
                    source: try e06Language(turn.source), target: try e06Language(turn.target))
                XCTAssertFalse(value.text.isEmpty)
                if let previous = outputs[turn.id] { XCTAssertEqual(value.text, previous) }
                outputs[turn.id] = value.text
                try e06Record(["type": "functional_output", "case": "lru", "input": try e06Object(turn),
                    "output": value.text, "cache": try e06Object(await native.cacheDiagnostics())])
            }
            let lru = await native.cacheDiagnostics()
            XCTAssertEqual(lru.creates, 4); XCTAssertEqual(lru.prepareSuccesses, 4)
            XCTAssertEqual(lru.cacheHits, 1); XCTAssertEqual(lru.evictions, 2)
            XCTAssertEqual(lru.liveContexts, 2); XCTAssertEqual(lru.peakLiveContexts, 2)
            XCTAssertEqual(lru.events.filter { $0.kind == "evict" }.compactMap { $0.key?.direction },
                ["cat_oci_spa-en", "en-es"])
            XCTAssertTrue(lru.memoryPressureSourceRegistered)
            await router.unload()
            let unloaded = await native.cacheDiagnostics()
            XCTAssertEqual(unloaded.liveContexts, 0); XCTAssertEqual(unloaded.creates, unloaded.frees)
            try await router.load(modelURL: root, model: .opusDirections)
            for turn in turns.prefix(2) {
                let value = try await router.translate(text: turn.text,
                    source: try e06Language(turn.source), target: try e06Language(turn.target))
                XCTAssertEqual(value.text, outputs[turn.id])
            }

            // Progress proves a pinned request boundary, not a particular native decode step.
            let (progress, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let cancelTexts = Array(repeating: turns[0].text, count: 8)
            let request = Task {
                defer { continuation.finish() }
                return try await router.translateReady(texts: cancelTexts, source: .english, target: .spanish,
                    progress: { _, _ in continuation.yield(()) }, completed: { _, _ in })
            }
            let observed = await progress.first(where: { _ in true })
            XCTAssertNotNil(observed); request.cancel()
            do { _ = try await request.value; XCTFail("Pinned ready request ignored cancellation") }
            catch is CancellationError {} catch { XCTFail("Wrong cancellation: \(error)") }
            let recovered = try await router.translateReady(texts: cancelTexts, source: .english, target: .spanish,
                progress: { _, _ in }, completed: { _, _ in })
            XCTAssertEqual(recovered.items.map(\.text), Array(repeating: try XCTUnwrap(outputs[turns[0].id]), count: 8))
            let afterCancel = await native.cacheDiagnostics()
            XCTAssertEqual(afterCancel.liveContexts, 2)
            let reverse = try await router.translate(text: turns[1].text, source: .spanish, target: .english)
            XCTAssertEqual(reverse.text, outputs[turns[1].id])

            // Warning→normal while the request is pinned must still trim the spare and defer active free.
            let pressureTexts = Array(repeating: turns[0].text, count: 4)
            let pressured = try await router.translateReady(texts: pressureTexts, source: .english, target: .spanish,
                progress: { index, _ in
                    if index == 0 {
                        native.injectMemoryPressureForTesting(.warning)
                        native.injectMemoryPressureForTesting(.normal)
                    }
                }, completed: { _, _ in })
            XCTAssertEqual(pressured.items.map(\.text), Array(repeating: try XCTUnwrap(outputs[turns[0].id]), count: 4))
            let pressure = await native.cacheDiagnostics()
            XCTAssertGreaterThan(pressure.injectedPressureEvents, 0)
            XCTAssertEqual(pressure.pressureState, .normal)
            XCTAssertEqual(pressure.liveContexts, 0)
            XCTAssertNil(pressure.activeContextID)
            XCTAssertEqual(pressure.droppedEvents, 0)
            var pinned: Int?
            for event in pressure.events {
                if event.kind == "pin" { XCTAssertNil(pinned); pinned = event.contextID }
                if event.kind == "free" { XCTAssertNotEqual(event.contextID, pinned, "Pinned handle was freed") }
                if event.kind == "release" { XCTAssertEqual(event.contextID, pinned); pinned = nil }
                XCTAssertLessThanOrEqual(event.liveContexts, 2)
            }
            for turn in turns.prefix(2) {
                let value = try await router.translate(text: turn.text,
                    source: try e06Language(turn.source), target: try e06Language(turn.target))
                XCTAssertEqual(value.text, outputs[turn.id])
            }
            await router.unload()
            let final = await native.cacheDiagnostics()
            XCTAssertEqual(final.liveContexts, 0); XCTAssertEqual(final.creates, final.frees)
            XCTAssertNil(idleWorker.workerProcessIdentifier)
            try e06Record(["type": "functional_completed", "pid": ProcessInfo.processInfo.processIdentifier,
                "worker_pid": NSNull(), "lru": try e06Object(lru), "after_cancel": try e06Object(afterCancel),
                "pressure": try e06Object(pressure), "final": try e06Object(final),
                "cancel_recovery_outputs": recovered.items.map(\.text),
                "pressure_outputs": pressured.items.map(\.text),
                "cancellation_scope": "Observed request progress; no active-decode or cancellation-latency claim",
                "pressure_scope": "Injected pressure latch with real native handles; system delivery is a separate gate"])
        } catch {
            await router.unload()
            throw error
        }
    }
}


extension OpusGPUIntegrationTests {
    /// Queue-entry observation makes stale backend-wide cancellation deterministic.
    func testRealDirectionResidencyQueuedCancelRecovery() async throws {
        let (root, turns) = try e06Inputs()
        let (entered, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let release = DispatchSemaphore(value: 0)
        defer { release.signal(); continuation.finish() }
        let native = OpusTranslationBackend(directionCapacity: 2, recordCacheEvents: true,
            beforeRequestActivationForTesting: {
                continuation.yield(())
                // A failed driver cannot hold the backend queue indefinitely.
                _ = release.wait(timeout: .now() + 20)
            })
        let router = RoutedTranslationBackend(opusDirections: native)
        do {
            try await router.load(modelURL: root, model: .opusDirections)
            let pending = Task {
                defer { continuation.finish() }
                return try await router.translate(text: turns[0].text, source: .english, target: .spanish)
            }
            let observed = await entered.first(where: { _ in true })
            XCTAssertNotNil(observed)
            native.cancel()
            release.signal()
            do { _ = try await pending.value; XCTFail("Stale queued request ignored backend cancellation") }
            catch is CancellationError {} catch { XCTFail("Wrong queued cancellation: \(error)") }
            let cancelled = await native.cacheDiagnostics()
            XCTAssertEqual(cancelled.creates, 0)
            XCTAssertEqual(cancelled.prepareCalls, 0)
            XCTAssertEqual(cancelled.liveContexts, 0)
            // The initializer hook remains installed; provide the next request's permit explicitly.
            release.signal()
            let recovered = try await router.translate(text: turns[0].text, source: .english, target: .spanish)
            XCTAssertFalse(recovered.text.isEmpty)
            let recovery = await native.cacheDiagnostics()
            XCTAssertEqual(recovery.creates, 1)
            XCTAssertEqual(recovery.prepareSuccesses, 1)
            await router.unload()
            let unloaded = await native.cacheDiagnostics()
            XCTAssertEqual(unloaded.liveContexts, 0)
            XCTAssertEqual(unloaded.creates, unloaded.frees)
            try e06Record(["type": "queued_cancel_completed", "pid": ProcessInfo.processInfo.processIdentifier,
                "input": try e06Object(turns[0]), "recovery_output": recovered.text,
                "cancelled": try e06Object(cancelled), "recovery": try e06Object(recovery),
                "after_unload": try e06Object(unloaded),
                "scope": "Observed request queued before activation; no native load or decode was allowed"])
        } catch {
            release.signal()
            await router.unload()
            throw error
        }
    }
}

// E09 owned proposal: append only to the already registered OpusGPUIntegrationTests.swift.
// Three new gates + the existing testRealDirectionsReadyBatchAndScalarParity.
// No settings, UI, history, recorder, ASR or TTS mutation. These are functional gates, not timings.
private struct E09ScalarOracle: Decodable {
    let id: String
    let source: String
    let target: String
    let text: String
    let expected: String
    let beam: Int
    let tokenIDs: [Int]
}
private struct E09ReadyOracle: Decodable {
    let inputs: [String]
    let outputs: [String]
    let documentOutput: String
}
private struct E09ObserverInput: Decodable { let path: String; let sha256: String }
private struct E09AppOracle: Decodable {
    let schema: Int
    let candidateWorkerSHA256: String
    let modelRoot: String
    let scalar: [E09ScalarOracle]
    let ready: E09ReadyOracle
    let observer: E09ObserverInput
}
private struct E09AppContext {
    let oracle: E09AppOracle
    let host: URL
    let model: URL
    let worker: URL
    let observer: URL
}
extension OpusGPUIntegrationTests {
    private func e09Require(_ value: Bool, _ message: String) throws {
        if !value { XCTFail(message); throw PipelineError.inference }
    }
    private func e09SHA(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private func e09Language(_ code: String) throws -> SpeechLanguage {
        switch code {
        case "en": return .english
        case "ru": return .russian
        case "uk": return .lang_uk
        case "be": return .lang_be
        default: throw PipelineError.inference
        }
    }
    private func e09Record(_ value: [String: Any]) throws {
        var row = value
        row["appPID"] = ProcessInfo.processInfo.processIdentifier
        let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
        print("E09_APP_JSON", String(decoding: data, as: UTF8.self))
    }
    private func e09Context() throws -> E09AppContext {
        let env = ProcessInfo.processInfo.environment
        guard env["KAT_E09_APP_TEST"] == "1" else { throw XCTSkip("Opt-in E09 frozen app oracle") }
        try requireE05Resources()
        let host = URL(fileURLWithPath: try XCTUnwrap(env["KAT_ACCEPTANCE_HOST_ROOT"])).resolvingSymlinksInPath()
        let parent = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3")
        try e09Require(host.deletingLastPathComponent() == parent &&
                       host.lastPathComponent.hasPrefix("e05-e09-"), "Only the fresh E09 child host")
        try e09Require(Bundle.main.bundleIdentifier == "app.kattranslator.mlxacceptance.e0120261202.r3",
                       "Wrong disposable app identity")
        let path = URL(fileURLWithPath: try XCTUnwrap(env["KAT_E09_APP_ORACLE"])).resolvingSymlinksInPath()
        try e09Require(path.path.hasPrefix(host.path + "/"), "Oracle must be staged inside its own host")
        let data = try Data(contentsOf: path)
        try e09Require(e09SHA(data) == env["KAT_E09_APP_ORACLE_SHA256"], "Oracle receipt changed")
        let oracle = try JSONDecoder().decode(E09AppOracle.self, from: data)
        let expectedIDs = ["bridge-en-ru", "bridge-en-uk", "bridge-en-be",
                           "bridge-ru-en", "bridge-uk-en", "bridge-be-en"]
        try e09Require(oracle.schema == 1 && oracle.scalar.map(\.id) == expectedIDs, "Six exact routing oracles required")
        for item in oracle.scalar {
            let beam = (item.source == "en" && item.target == "ru") ||
                       (item.source == "ru" && item.target == "en") ? 3 : 5
            try e09Require(item.id == "bridge-" + item.source + "-" + item.target &&
                           item.beam == beam && !item.text.isEmpty && !item.expected.isEmpty &&
                           !item.tokenIDs.isEmpty, "Wrong per-route scalar profile oracle")
        }
        try e09Require(oracle.ready.inputs.count == 8 && oracle.ready.outputs.count == 8 &&
                       oracle.ready.outputs.allSatisfy({ !$0.isEmpty }) &&
                       oracle.ready.documentOutput == oracle.ready.outputs.joined(separator: "\n\n"),
                       "Require exact retained E05 batch8 and document oracles")
        let worker = try XCTUnwrap(Bundle.main.resourceURL).appendingPathComponent("OpusPython/opus_gpu.py")
        try e09Require(e09SHA(try Data(contentsOf: worker)) == oracle.candidateWorkerSHA256,
                       "Bundled worker differs from successful scalar bridge")
        let model = URL(fileURLWithPath: try XCTUnwrap(env["KAT_OPUS_GPU_PATH"])).resolvingSymlinksInPath()
        try e09Require(model.path == URL(fileURLWithPath: oracle.modelRoot).resolvingSymlinksInPath().path &&
                       model.path.hasPrefix(parent.path + "/"), "Wrong retained public model fixture")
        let observer = URL(fileURLWithPath: oracle.observer.path).resolvingSymlinksInPath()
        try e09Require(observer.path.hasPrefix(host.path + "/") &&
                       e09SHA(try Data(contentsOf: observer)) == oracle.observer.sha256, "Observer input changed")
        return E09AppContext(oracle: oracle, host: host, model: model, worker: worker, observer: observer)
    }

    func testE09DefaultScalarProfilesAndRecovery() async throws {
        let context = try e09Context()
        let worker = OpusGPUTranslationBackend() // Actual default packaged entry point, no observation hook.
        do {
            try await worker.load(modelURL: context.model)
            let pid = try XCTUnwrap(worker.workerProcessIdentifier)
            for item in context.oracle.scalar {
                let output = try await worker.translate(text: item.text, source: e09Language(item.source),
                                                        target: e09Language(item.target))
                try e09Require(output.text == item.expected, "Default scalar differs: " + item.id)
                try e09Record(["kind": "default-scalar", "id": item.id, "source": item.source,
                               "target": item.target, "text": item.text, "output": output.text,
                               "expectedBeam": item.beam, "beamObservation": "separate-observer-gate",
                               "workerPID": pid])
            }
            // Request-level cancellation. The timer does not establish a native generation phase.
            let task = Task {
                try await worker.translate(
                    text: String(repeating: "Keep the two blue boxes beside door seven until Thursday. ", count: 100),
                    source: .english, target: .russian)
            }
            try await Task.sleep(nanoseconds: 100_000_000)
            task.cancel()
            do { _ = try await task.value; XCTFail("Scalar request ignored cancellation") }
            catch is CancellationError {} catch { XCTFail("Wrong scalar cancellation: \(error)") }
            let recovery = context.oracle.scalar[0]
            let output = try await worker.translate(text: recovery.text, source: .english, target: .russian)
            try e09Require(output.text == recovery.expected && worker.workerProcessIdentifier == pid,
                           "Scalar3 cancellation did not retain the worker and exact next output")
            try e09Record(["kind": "scalar-cancel-reuse", "workerPID": pid, "output": output.text,
                           "cancellationScope": "request-level", "nativeDecodeCancellationObserved": false])
            await worker.unload()
            XCTAssertNil(worker.workerProcessIdentifier)
        } catch { await worker.unload(); throw error }
    }

    func testE09ObservedGenerateProfilesAndTextParity() async throws {
        let context = try e09Context()
        let runID = UUID().uuidString
        let folder = context.host.appendingPathComponent("e09-observed-" + runID, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let script = folder.appendingPathComponent("observe.py")
        try FileManager.default.copyItem(at: context.observer, to: script)
        let trace = folder.appendingPathComponent("trace.jsonl")
        let config: [String: Any] = [
            "schema": 1, "host_root": context.host.path, "model_root": context.model.path,
            "worker_path": context.worker.path, "worker_sha256": context.oracle.candidateWorkerSHA256,
            "observer_sha256": context.oracle.observer.sha256, "trace_path": trace.path, "run_id": runID
        ]
        let configData = try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys])
        try configData.write(to: folder.appendingPathComponent("observe.config.json"), options: .withoutOverwriting)
        let worker = OpusGPUTranslationBackend(script: script)
        do {
            try await worker.load(modelURL: context.model)
            let pid = try XCTUnwrap(worker.workerProcessIdentifier)
            for item in context.oracle.scalar {
                let output = try await worker.translate(text: item.text, source: e09Language(item.source),
                                                        target: e09Language(item.target))
                try e09Require(output.text == item.expected, "Observer changed returned text: " + item.id)
            }
            let ready = try await worker.translateReady(texts: context.oracle.ready.inputs,
                source: .english, target: .russian, progress: { _, _ in }, completed: { _, _ in })
            try e09Require(ready.items.map(\.text) == context.oracle.ready.outputs,
                           "Observed batch differs from actual retained batch5 oracle")
            await worker.unload()
            XCTAssertNil(worker.workerProcessIdentifier)
            let lines = try String(contentsOf: trace, encoding: .utf8).split(separator: "\n")
            let rows = try lines.map { line -> [String: Any] in
                try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            }
            try e09Require(rows.allSatisfy { ($0["pid"] as? Int) == Int(pid) && ($0["run_id"] as? String) == runID },
                           "Foreign observer event")
            let starts = rows.filter { $0["event"] as? String == "observer_ready" }
            try e09Require(starts.count == 1 && starts[0]["worker_sha256"] as? String == context.oracle.candidateWorkerSHA256 &&
                           starts[0]["config_sha256"] as? String == e09SHA(configData),
                           "Observer provenance incomplete")
            let generated = rows.filter { $0["event"] as? String == "generate_end" }
            try e09Require(generated.count == 7, "Expected six scalar generations and one batch8")
            var previousID = 0
            for (index, row) in generated.enumerated() {
                let request = try XCTUnwrap(row["request"] as? [String: Any])
                let requestID = try XCTUnwrap(request["id"] as? Int)
                try e09Require(requestID > previousID, "Request identifiers did not increase")
                previousID = requestID
                let shape = try XCTUnwrap(row["input_shape"] as? [Int])
                try e09Require(shape.count == 2 && shape[1] > 0 && shape[1] <= 480 &&
                               row["max_new_tokens"] as? Int == 512 && row["do_sample"] as? Bool == false &&
                               row["same_stopping_object"] as? Bool == true &&
                               (row["model_device"] as? String)?.hasPrefix("mps") == true &&
                               row["model_dtype"] as? String == "torch.float16",
                               "Actual generation profile/device changed")
                if index < 6 {
                    let item = context.oracle.scalar[index]
                    let tokens = try XCTUnwrap(row["raw_generated_token_ids"] as? [[Int]])
                    try e09Require(request["command"] as? String == "run" &&
                                   request["source"] as? String == item.source &&
                                   request["target"] as? String == item.target &&
                                   row["num_beams"] as? Int == item.beam && shape[0] == 1 &&
                                   tokens == [item.tokenIDs], "Observed scalar profile/token parity failed: " + item.id)
                } else {
                    try e09Require(request["command"] as? String == "run_batch" &&
                                   request["source"] as? String == "en" && request["target"] as? String == "ru" &&
                                   row["num_beams"] as? Int == 5 && shape[0] == 8,
                                   "Ready batch must remain actual beam5 with eight rows")
                }
            }
            let responses = rows.filter { $0["event"] as? String == "request_end" }
            try e09Require(responses.count == 7, "Every observed generation needs a returned response")
            for (index, row) in responses.enumerated() {
                let request = try XCTUnwrap(row["request"] as? [String: Any])
                let generatedRequest = try XCTUnwrap(generated[index]["request"] as? [String: Any])
                try e09Require(row["code"] as? Int == 0 && request["id"] as? Int == generatedRequest["id"] as? Int,
                               "Observed response does not belong to the successful generation")
                if index < 6 {
                    try e09Require(row["text"] as? String == context.oracle.scalar[index].expected,
                                   "Observer returned text differs from the app/reference result")
                } else {
                    let items = try XCTUnwrap(row["items"] as? [[String: Any]])
                    try e09Require(items.count == 8 && items.allSatisfy({ $0["code"] as? Int == 0 }) &&
                                   items.compactMap({ $0["text"] as? String }) == context.oracle.ready.outputs,
                                   "Observed ready response changed exact item outputs")
                }
            }
            let errors = rows.filter { $0["event"] as? String == "generate_error" }
            try e09Require(errors.isEmpty, "Observation pass contains failed generations")
            try e09Record(["kind": "actual-generate-profiles", "workerPID": pid, "trace": trace.path,
                           "traceSHA256": e09SHA(try Data(contentsOf: trace)),
                           "generations": generated.count, "unchangedReturnedText": true, "timingClaim": false])
        } catch { await worker.unload(); throw error }
    }

    @MainActor func testE09ReadyBigTextOCRCancellationAndReuse() async throws {
        let context = try e09Context()
        let worker = OpusGPUTranslationBackend() // Default entry again, observation is a separate pass.
        let router = RoutedTranslationBackend(opus: worker)
        let image = ImageTranslationSession(backend: router)
        do {
            await image.prepare(context.model, model: .opusBig)
            try e09Require(image.ready, "Real Big image preparation failed")
            let pid = try XCTUnwrap(worker.workerProcessIdentifier)
            let inputs = context.oracle.ready.inputs
            let document = inputs.joined(separator: "\n\n")
            let ready = try await router.translateReady(texts: [document], source: .english, target: .russian,
                                                       progress: { _, _ in }, completed: { _, _ in })
            try e09Require(ready.items.map(\.text) == [context.oracle.ready.documentOutput],
                           "Ready Text differs from exact retained E05 batch5 document")
            let blocks = inputs.enumerated().map { index, text in
                ImageTextBlock(text: text, box: .init(x: 0, y: Double(index) / 8, width: 1, height: 0.1))
            }
            image.submit(blocks, source: .english, target: .russian)
            await image.waitForIdle()
            try e09Require(image.complete && image.error == nil &&
                           image.translated.map(\.original) == inputs &&
                           image.translated.map(\.translation) == context.oracle.ready.outputs &&
                           image.translated.map(\.box) == blocks.map(\.box),
                           "Real ready OCR order/boxes/batch5 outputs changed")
            let cancelled = Task {
                try await router.translateReady(texts: Array(repeating: document, count: 8),
                    source: .english, target: .russian, progress: { _, _ in }, completed: { _, _ in })
            }
            try await Task.sleep(nanoseconds: 100_000_000); cancelled.cancel()
            do { _ = try await cancelled.value; XCTFail("Ready request ignored cancellation") }
            catch is CancellationError {} catch { XCTFail("Wrong ready cancellation: \(error)") }
            let recovery = context.oracle.scalar[0]
            let scalar = try await router.translate(text: recovery.text, source: .english, target: .russian)
            try e09Require(scalar.text == recovery.expected && worker.workerProcessIdentifier == pid,
                           "Ready5 cancellation must allow exact scalar3 reuse in the same worker")
            try e09Record(["kind": "ready-big-text-ocr-reuse", "workerPID": pid,
                           "inputs": inputs, "outputs": image.translated.map(\.translation),
                           "documentOutput": ready.items.map(\.text), "scalarRecovery": scalar.text,
                           "readyOracle": "retained-actual-E05-batch5", "readyScalarCrossProfileEquality": false,
                           "cancellationScope": "request-level"])
            await image.close()
            XCTAssertNil(worker.workerProcessIdentifier)
        } catch { await image.close(); throw error }
    }
}
