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
        let parent = URL(fileURLWithPath: "<HOME>/Library/Developer/Xcode/DerivedData/KatMLXAcceptance-20261202-r3")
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
