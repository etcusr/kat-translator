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
    private struct Word: Decodable {
        var text: String
        let join: Bool?
        let start: Double?
        let end: Double?
    }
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
        let compactEnglish = language == .english && model.pack == .east
        let samples = TinyASRPack.decoderSamples(audio.samples, compactEnglish: compactEnglish)
        let beam: UInt32 = compactEnglish ? 3 : 4
        func decode(_ input: [Float]) throws -> [Word] {
            try cancellation.check(token)
            var error = [CChar](repeating: 0, count: 512)
            guard let handle = tinyasr_file_new(model.pointer, code, beam, &error, 512) else {
                throw PipelineError.modelLoad
            }
            defer { tinyasr_file_free(handle) }
            guard let actual = tinyasr_file_lang(handle), String(cString: actual) == code else {
                throw PipelineError.recognitionUnavailable
            }
            let decoder = JSONDecoder()
            var words = [Word]()
            func drain() throws {
                while true {
                    try cancellation.check(token)
                    guard let result = tinyasr_file_next(handle) else { break }
                    let json = Data(bytes: result, count: strlen(result))
                    words += try decoder.decode([Word].self, from: json)
                }
            }
            // The input is a finished recording, not live audio. The v10
            // incremental drain can omit speech at a chunk onset; supply the
            // complete recording before requesting any finalized words.
            try cancellation.check(token)
            input.withUnsafeBufferPointer { pcm in
                tinyasr_file_push(handle, pcm.baseAddress, pcm.count)
            }
            tinyasr_file_finish(handle)
            try drain()
            return words
        }
        var words = try decode(samples)
        if language == .russian {
            confirmSplitName(in: &words, samples: samples, decode: decode)
        }
        try cancellation.check(token)
        var text = ""
        for word in words {
            if !text.isEmpty && word.join != true { text.append(" ") }
            text.append(word.text)
        }
        return ASRResult(text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                         language: language, processingSeconds: ProcessInfo.processInfo.systemUptime - start,
                         engineID: model.pack.id)
    }

    // Recheck at most one ambiguous hotel name. A real preposition ("с видом")
    // must not be joined just because the words have no pause between them.
    private func confirmSplitName(in words: inout [Word], samples: [Float],
                                  decode: ([Float]) throws -> [Word]) {
        guard words.count >= 3 else { return }
        for i in 0..<(words.count - 2) {
            let hotel = words[i], prefix = words[i + 1], rest = words[i + 2]
            guard ["отель", "отеле", "отеля", "гостиницу", "гостинице"].contains(hotel.text.lowercased()),
                  prefix.text == "с", rest.text.count >= 3, rest.text.allSatisfy({ $0.isLowercase }),
                  let begin = hotel.start, let end = rest.end, let split = prefix.end, let next = rest.start,
                  abs(next - split) <= 0.04, begin >= 0, end > begin, end - begin <= 2,
                  end <= Double(samples.count) / 16_000 else { continue }
            // Keep the preceding short preposition intact. Cutting through it
            // changes token boundaries even with the same decoder settings.
            var from = begin
            if i > 0, ["в", "к", "из", "у", "до"].contains(words[i - 1].text.lowercased()),
               let previous = words[i - 1].start, previous >= 0, previous < begin, begin - previous <= 0.5 {
                from = previous
            }
            let lo = Int((from * 16_000).rounded())
            let hi = min(samples.count, Int((end * 16_000).rounded()) + 16_000)
            let pad = [Float](repeating: 0, count: TinyASRPack.leadSamples)
            let excerpt = pad + Array(samples[lo..<hi]) + pad
            let candidate = prefix.text.uppercased() + rest.text
            guard let second = try? decode(excerpt) else { return }
            let tokens = second.map { $0.text.trimmingCharacters(in: .punctuationCharacters) }
                .filter { !$0.isEmpty }
            guard zip(tokens, tokens.dropFirst()).contains(where: { lhs, rhs in
                lhs.lowercased() == hotel.text.lowercased() && rhs == candidate
            }) else { return }
            // Never take a number or other words from the truncated excerpt.
            words[i + 1].text = candidate
            words.remove(at: i + 2)
            return
        }
    }
}
#endif
