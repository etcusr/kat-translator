import Foundation

// Compile the real segmenter, stream and translation loop with deterministic
// model doubles. Neither audio hardware nor installed models are required.
enum PipelineError: Error { case noSpeech, modelLoad, inference }
enum WhisperError: Error { case noSpeech }
enum AudioError: Error { case invalidFormat }
enum ModelDescriptor { static let turbo = (id: "whisper", bytes: 0) }
enum RecognitionCatalog { static let ultraID = "ultra" }
struct CapturedAudio { let samples: [Float] }
enum SpeechLanguage { case english, russian }
struct LanguageSelection {}
enum AppModel { static func savedLanguages() -> LanguageSelection { .init() } }
enum CompactPack { static let voxAvailable = true }
enum PackageDownloadCoordinator {
    static let shared = PackageDownloadCoordinatorStub()
    struct PackageDownloadCoordinatorStub {
        var vox: Self { self }
        var store: Self { self }
        let model = 1
        func installedURL(for: Int) async throws -> URL? { URL(fileURLWithPath: "/unused") }
    }
}

@MainActor final class Probe {
    static var current = Probe()
    var asrLoads = 0, voxLoads = 0, speechCalls = 0, translations = 0
    var asrActive = false, voxActive = false
    var fault = ""
    var lengths = [Int]()
}

@MainActor protocol ASRBackend {
    func load(modelURL: URL) async throws
    func unload() async
}

@MainActor final class Speech: ASRBackend {
    func load(modelURL: URL) async throws {
        let p = Probe.current
        precondition(!p.voxActive && !p.asrActive)
        p.asrActive = true
        p.asrLoads += 1
    }
    func unload() async { Probe.current.asrActive = false }
}

@MainActor enum RussianDictation {
    static func selectedModel() async throws -> (backend: any ASRBackend, url: URL, id: String) {
        (Speech(), URL(fileURLWithPath: "/unused"), ModelDescriptor.turbo.id)
    }
    static func transcribe(_ audio: CapturedAudio, using: any ASRBackend) async throws -> String {
        let p = Probe.current
        precondition(p.asrActive && !p.voxActive)
        p.speechCalls += 1
        p.lengths.append(audio.samples.count)
        return "фраза-\(p.speechCalls)"
    }
}

@MainActor final class VoxTranslationBackend {
    struct Result { let text: String }
    init(useMetal: Bool) { precondition(!useMetal) }
    nonisolated func cancel() {}
    func load(modelURL: URL) async throws {
        let p = Probe.current
        precondition(!p.asrActive && !p.voxActive)
        p.voxLoads += 1
        p.voxActive = true
    }
    func unload() async { Probe.current.voxActive = false }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> Result {
        let p = Probe.current
        precondition(p.voxActive && !p.asrActive)
        p.translations += 1
        precondition(text == "фраза-\(p.translations)")
        if p.translations == 3 {
            if p.fault == "missing" { return Result(text: "  ") }
            if p.fault == "cancel" { withUnsafeCurrentTask { $0?.cancel() } }
        }
        return Result(text: "  phrase-\(p.translations)\n")
    }
}

enum ChatTranslateReply {
    static func destination(_ languages: LanguageSelection) throws -> SpeechLanguage { .english }
    // TRANSLATE
}

struct RecordingSink {
    let samples: [Float]
    func dictationWindow(from start: Int) async -> (samples: [Float], speechEnd: Int, pause: Int?) {
        precondition(start == 0)
        return (Array(samples.prefix(13 * 16_000)), 12 * 16_000, 12 * 16_000)
    }
}

@main enum ChatDrain {
    @MainActor static func run(fault: String) async throws {
        let p = Probe()
        Probe.current = p
        p.fault = fault
        let live = ChatDictationStream()
        let audio = CapturedAudio(samples: [Float](repeating: 0.1, count: 89 * 16_000))
        _ = try await live.advance(RecordingSink(samples: audio.samples), update: {})
        precondition(live.original == "фраза-1" && live.translated == "phrase-1")
        do {
            let reply = try await live.finish(audio)
            precondition(fault != "cancel")
            let indices = 1...p.speechCalls
            precondition(reply.original == indices.map { "фраза-\($0)" }.joined(separator: " "))
            let expected = indices.map { "phrase-\($0)" }.joined(separator: " ")
            precondition(reply.translated == (fault.isEmpty ? expected : nil))
            precondition(live.cursor == audio.samples.count && p.lengths.reduce(0, +) == live.cursor)
        } catch is CancellationError {
            precondition(fault == "cancel" && p.translations == 3)
        }
        precondition(p.speechCalls >= 5 && p.asrLoads == 2 && p.voxLoads == 2)
        precondition(!p.asrActive && !p.voxActive)
    }

    static func main() async throws {
        for fault in ["", "missing", "cancel"] {
            try await Task { try await run(fault: fault) }.value
        }
        print("PASS: live prefix and final backlog")
    }
}
