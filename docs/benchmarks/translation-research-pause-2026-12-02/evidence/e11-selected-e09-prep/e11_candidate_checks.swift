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
                    await image.prepare(selected.translation, model: model)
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
