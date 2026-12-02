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
