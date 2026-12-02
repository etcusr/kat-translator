import XCTest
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
        let worker = OpusGPUTranslationBackend()
        let router = RoutedTranslationBackend(opus: worker)
        let image = ImageTranslationSession(backend: router)
        await image.prepare(URL(fileURLWithPath: path), model: .opusBig)
        XCTAssertTrue(image.ready)
        // Frozen E05 en-maintenance + en-travel sources, known corpus; this is integration parity.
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
        var scalar: [String] = []
        for text in texts {
            let result = try await router.translate(text: text, source: .english, target: .russian)
            scalar.append(result.text)
        }
        let pid = try XCTUnwrap(worker.workerProcessIdentifier)
        let document = texts.joined(separator: "\n\n")
        let ready = try await router.translateReady(texts: [document], source: .english, target: .russian,
            progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(ready.items.count, 1)
        XCTAssertEqual(ready.items.first?.text, scalar.joined(separator: "\n\n"))
        let blocks = texts.enumerated().map { index, text in
            ImageTextBlock(text: text, box: .init(x: 0, y: Double(index) / 8, width: 1, height: 0.1))
        }
        image.submit(blocks, source: .english, target: .russian)
        await image.waitForIdle()
        XCTAssertTrue(image.complete); XCTAssertNil(image.error)
        XCTAssertEqual(image.translated.map(\.original), texts)
        XCTAssertEqual(image.translated.map(\.translation), scalar)
        XCTAssertEqual(image.translated.map(\.box), blocks.map(\.box))
        // Request-level cancellation; the separate worker probe observes the native generation phase.
        let cancelled = Task {
            try await router.translateReady(texts: Array(repeating: document, count: 8), source: .english, target: .russian,
                progress: { _, _ in }, completed: { _, _ in })
        }
        try await Task.sleep(nanoseconds: 100_000_000); cancelled.cancel()
        do { _ = try await cancelled.value; XCTFail("Ready request ignored cancellation") }
        catch is CancellationError {} catch { XCTFail("Wrong ready cancellation: \(error)") }
        let voice = try await router.translate(text: texts[0], source: .english, target: .russian)
        XCTAssertEqual(voice.text, scalar[0], "Voice's scalar API must still work after ready work and cancellation")
        XCTAssertEqual(worker.workerProcessIdentifier, pid)
        try recordE05("big-scalar-and-ocr", sources: texts, outputs: image.translated.map(\.translation))
        try recordE05("big-ready-text", sources: [document], outputs: ready.items.map(\.text))
        await image.close()
        XCTAssertNil(worker.workerProcessIdentifier)
        print("E05_APP_BIG_READY_OK text=true ocr=true scalar=true cancellation=request-level reuse=true")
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
