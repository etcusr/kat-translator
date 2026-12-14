import Foundation
import OfflineCore

enum TinySpeech {
    #if KAT_TINYASR
    static let detector = Bundle.main.url(forResource: "tinyasr-vad", withExtension: "onnx")
    static let available = detector != nil
    #else
    static let available = false
    #endif

    static var packages: [RecognitionPackage] {
        guard available else { return [] }
        return TinyASRPack.allCases.map { pack in
            let part = VoicePackagePart(id: pack.id + "-tzf", path: "model.tzf.gz",
                remoteURL: pack.remoteURL, byteCount: pack.bytes, sha256: pack.sha256)
            return RecognitionPackage(id: pack.id, title: pack.title, license: "tinyasr · GPL-3.0-or-later",
                developmentFolder: pack.id, sourceURL: URL(string: "https://github.com/dkaraush/tinyasr/tree/" + pack.modelRevision)!,
                parts: [part])
        }
    }
}

#if KAT_TINYASR
import CryptoKit

/// The C API copies the model buffer and PCM. This actor owns one model and
/// decodes only one file at a time. Never use a partial hypothesis for translation.
private final class TinyModel {
    let pointer: OpaquePointer
    let pack: TinyASRPack

    init(directory: URL) throws {
        guard let pack = TinyASRPack.allCases.first(where: { $0.id == directory.lastPathComponent }),
              let detector = TinySpeech.detector else { throw PipelineError.modelLoad }
        let url = directory.appendingPathComponent("model.tzf.gz")
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard bytes.count == pack.bytes,
              SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == pack.sha256 else {
            throw ModelStoreError.invalidDigest
        }
        try Task.checkCancellation()
        var weights = Data(count: pack.expandedBytes)
        let inflated = weights.withUnsafeMutableBytes { dst in
            bytes.withUnsafeBytes { src in
                kat_tiny_inflate(src.baseAddress, src.count, dst.baseAddress, dst.count)
            }
        }
        guard inflated else { throw PipelineError.modelLoad }
        let vad = try Data(contentsOf: detector, options: .mappedIfSafe)
        var message = [CChar](repeating: 0, count: 512)
        let handle = weights.withUnsafeBytes { src in
            vad.withUnsafeBytes { aux in
                tinyasr_load(src.bindMemory(to: UInt8.self).baseAddress, src.count,
                             aux.bindMemory(to: UInt8.self).baseAddress, aux.count, &message, 512)
            }
        }
        guard let handle else { throw PipelineError.modelLoad }
        self.pointer = handle
        self.pack = pack
        #if os(iOS) && !targetEnvironment(simulator)
        // Four workers helped this compact pack on a six-core iPhone. Leave all other
        // packs and constrained devices on the existing two-worker path.
        let device = ProcessInfo.processInfo
        let fast = pack == .east && device.activeProcessorCount >= 6 &&
            device.physicalMemory >= 8_000_000_000 && device.thermalState == .nominal &&
            !device.isLowPowerModeEnabled && !UserDefaults.standard.bool(forKey: "memorySaving")
        tinyasr_set_threads(handle, fast ? 4 : 2)
        #else
        tinyasr_set_threads(handle, 2)
        #endif
    }
    deinit { tinyasr_free(pointer) }
}

private final class TinyCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0
    var current: UInt64 { lock.withLock { generation } }
    func cancel() { lock.withLock { generation &+= 1 } }
    func check(_ start: UInt64) throws {
        try Task.checkCancellation()
        if current != start { throw CancellationError() }
    }
}

actor TinySpeechBackend: ASRBackend {
    private struct Word: Decodable { let text: String; let join: Bool? }
    private var model: TinyModel?
    private nonisolated let cancellation = TinyCancellation()

    nonisolated func cancel() { cancellation.cancel() }
    func unload() async { model = nil }
    func load(modelURL: URL) async throws {
        let start = cancellation.current
        model = nil
        let loaded = try TinyModel(directory: modelURL)
        try cancellation.check(start)
        model = loaded
    }

    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        let start = ProcessInfo.processInfo.systemUptime
        let token = cancellation.current
        try cancellation.check(token)
        guard let model, let language, let code = model.pack.decoderCode(for: language) else {
            throw PipelineError.recognitionUnavailable
        }
        guard !audio.samples.isEmpty else { throw AudioError.invalidFormat }
        // The small English decoder in this pack benefits from a definite endpoint.
        // Supply silence as PCM without sleeping or making a second copy of long imports.
        let compactEnglish = language == .english && model.pack == .east
        var samples = audio.samples
        if compactEnglish && samples.count <= 30 * 16_000 {
            samples.append(contentsOf: repeatElement(Float.zero, count: 4_800))
        }
        let beam: UInt32 = compactEnglish ? 3 : 4
        let handle = samples.withUnsafeBufferPointer { pcm in
            tinyasr_file_new(model.pointer, pcm.baseAddress, pcm.count, code, beam)
        }
        guard let handle else { throw PipelineError.modelLoad }
        defer { tinyasr_file_free(handle) }
        guard let actual = tinyasr_file_lang(handle), String(cString: actual) == code else {
            throw PipelineError.recognitionUnavailable
        }
        let decoder = JSONDecoder()
        var text = ""
        while let result = tinyasr_file_next(handle) {
            try cancellation.check(token)
            let json = Data(bytes: result, count: strlen(result))
            let block = try decoder.decode([Word].self, from: json)
            for word in block {
                if !text.isEmpty && word.join != true { text.append(" ") }
                text.append(word.text)
            }
        }
        try cancellation.check(token)
        return ASRResult(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                         language: language, processingSeconds: ProcessInfo.processInfo.systemUptime - start,
                         engineID: model.pack.id)
    }
}
#endif
