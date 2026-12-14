import Foundation
import Darwin
import OfflineCore

/// Loads a single recognizer at a time. The pipeline selects the file for the requested language.
final class RoutedASRBackend: ASRBackend, @unchecked Sendable {
    private let whisper = WhisperBackend()
    private let omni = OmnilingualBackend()
    private let coreML = CoreMLRecognitionBackend()
    private let psy2 = Psy2RecognitionBackend()
    #if KAT_TINYASR
    private let tiny = TinySpeechBackend()
    #endif
    private enum Route { case whisper, omni, coreML, psy2, tinyASR }
    private let lock = NSLock()
    private var current = Route.whisper
    private var route: Route {
        get { lock.lock(); defer { lock.unlock() }; return current }
        set { lock.lock(); current = newValue; lock.unlock() }
    }
    func load(modelURL: URL) async throws {
        await unload()
        let next: Route = TinyASRPack.allCases.contains(where: { $0.id == modelURL.lastPathComponent }) ? .tinyASR
            : [RecognitionCatalog.psy2MetalID, RecognitionCatalog.psy2SplitID].contains(modelURL.lastPathComponent) ? .psy2
            : modelURL.lastPathComponent == RecognitionCatalog.ultraID ? .coreML : modelURL.hasDirectoryPath ? .omni : .whisper
        route = next
        switch next {
        case .tinyASR:
            #if KAT_TINYASR
            try await tiny.load(modelURL: modelURL)
            #else
            throw PipelineError.recognitionUnavailable
            #endif
        case .coreML: try await coreML.load(modelURL: modelURL)
        case .omni: try await omni.load(modelURL: modelURL)
        case .whisper: try await whisper.load(modelURL: modelURL)
        case .psy2: try await psy2.load(modelURL: modelURL)
        }
    }
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        switch route {
        case .tinyASR:
            #if KAT_TINYASR
            return try await tiny.transcribe(audio, language: language)
            #else
            throw PipelineError.recognitionUnavailable
            #endif
        case .coreML: return try await coreML.transcribe(audio, language: language)
        case .omni: return try await omni.transcribe(audio, language: language)
        case .whisper: return try await whisper.transcribe(audio, language: language)
        case .psy2: return try await psy2.transcribe(audio, language: language)
        }
    }
    func cancel() {
        #if KAT_TINYASR
        tiny.cancel()
        #endif
        whisper.cancel(); omni.cancel(); coreML.cancel(); psy2.cancel()
    }
    func unload() async {
        cancel()
        #if KAT_TINYASR
        await tiny.unload()
        #endif
        await whisper.unload(); await omni.unload(); await coreML.unload(); await psy2.unload()
    }
}

private final class RecognitionCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.lock(); value = true; lock.unlock() }
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}
final class OmnilingualBackend: ASRBackend, @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.openoffline.omnilingual", qos: .userInitiated)
    private var context: OpaquePointer?
    private let lock = NSLock()
    private var active: RecognitionCancellation?
    func load(modelURL: URL) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in queue.async {
            if let context = self.context { SherpaOnnxDestroyOfflineRecognizer(context); self.context = nil }
            self.context = ot_omni_create(modelURL.appendingPathComponent("model.int8.onnx").path,
                modelURL.appendingPathComponent("tokens.txt").path)
            if self.context == nil { c.resume(throwing: PipelineError.modelLoad) } else { c.resume() }
        } }
    }
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        try Task.checkCancellation()
        guard let language, RecognitionCatalog.omnilingualCodes[language.rawValue] != nil else { throw PipelineError.recognitionUnavailable }
        guard !audio.samples.isEmpty else { throw PipelineError.noSpeech }
        let flag = RecognitionCancellation()
        setActive(flag)
        defer { setActive(nil) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in queue.async {
                do {
                    guard let context = self.context else { throw PipelineError.modelLoad }
                    let start = ProcessInfo.processInfo.systemUptime
                    var pieces: [String] = []
                    // Bound each synchronous ONNX decode; cancellation is observed between chunks.
                    for range in RecognitionChunks.ranges(samples: audio.samples, sampleRate: 16000) {
                        guard !flag.cancelled else { throw CancellationError() }
                        guard let stream = SherpaOnnxCreateOfflineStream(context) else { throw PipelineError.inference }
                        defer { SherpaOnnxDestroyOfflineStream(stream) }
                        audio.samples.withUnsafeBufferPointer {
                            SherpaOnnxAcceptWaveformOffline(stream, 16000, $0.baseAddress!.advanced(by: range.lowerBound), Int32(range.count))
                        }
                        SherpaOnnxDecodeOfflineStream(context, stream)
                        guard !flag.cancelled else { throw CancellationError() }
                        guard let result = SherpaOnnxGetOfflineStreamResult(stream) else { throw PipelineError.inference }
                        defer { SherpaOnnxDestroyOfflineRecognizerResult(result) }
                        if let text = result.pointee.text {
                            let text = String(cString: text).trimmingCharacters(in: .whitespacesAndNewlines)
                            if !text.isEmpty { pieces.append(text) }
                        }
                    }
                    guard !pieces.isEmpty else { throw PipelineError.noSpeech }
                    c.resume(returning: ASRResult(text: pieces.joined(separator: language == .lang_zh_Hant ? "" : " "), language: language,
                        processingSeconds: ProcessInfo.processInfo.systemUptime - start))
                } catch { c.resume(throwing: error) }
            } }
        } onCancel: { flag.cancel() }
    }
    private func setActive(_ flag: RecognitionCancellation?) { lock.lock(); active = flag; lock.unlock() }
    func cancel() { lock.lock(); active?.cancel(); lock.unlock() }
    func unload() async {
        cancel()
        await withCheckedContinuation { c in queue.async {
            if let context = self.context { SherpaOnnxDestroyOfflineRecognizer(context); self.context = nil }
            c.resume()
        } }
    }
    deinit { if let context { SherpaOnnxDestroyOfflineRecognizer(context) } }
}

/// Optional, bundle-owned ABI. Only a deliberately staged local build can
/// instantiate this runtime. Model directories cannot supply executable code.
final class Psy2NativeAPI: @unchecked Sendable {
    typealias Version = @convention(c) () -> Int32
    typealias Load = @convention(c) (UnsafePointer<CChar>, Int32) -> UnsafeMutableRawPointer?
    typealias Begin = @convention(c) (UnsafeMutableRawPointer) -> Int32
    typealias Run = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<Float>, Int32, UnsafeMutablePointer<CChar>, Int) -> Int32
    typealias Control = @convention(c) (UnsafeMutableRawPointer) -> Void
    let library: UnsafeMutableRawPointer
    let load: Load
    let begin: Begin
    let run: Run
    let cancel: Control
    let free: Control

    private struct Marker: Decodable { let schema, abi: Int; let platform: String }
    static var bundledBinary: URL? {
        #if arch(arm64)
        guard #available(macOS 15.0, iOS 18.0, *),
              let marker = Bundle.main.url(forResource: "Psy2Experimental", withExtension: "json"),
              let data = try? Data(contentsOf: marker),
              let value = try? JSONDecoder().decode(Marker.self, from: data),
              value.schema == 2, value.abi == 2,
              let root = Bundle.main.privateFrameworksURL else { return nil }
        #if os(macOS)
        guard value.platform == "mac" else { return nil }
        let file = root.appendingPathComponent("libKatPsy2Experimental.dylib")
        #else
        guard value.platform == "ios" else { return nil }
        let file = root.appendingPathComponent("KatPsy2Experimental.framework/KatPsy2Experimental")
        #endif
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink == false else { return nil }
        return file
        #else
        return nil
        #endif
    }

    init() throws {
        guard let file = Self.bundledBinary,
              let handle = dlopen(file.path, RTLD_LOCAL | RTLD_NOW) else { throw PipelineError.modelLoad }
        func symbol<T>(_ name: String, _ type: T.Type) throws -> T {
            guard let p = dlsym(handle, "kat_psy2_" + name) else { throw PipelineError.modelLoad }
            return unsafeBitCast(p, to: T.self)
        }
        do {
            let version = try symbol("abi_version", Version.self)
            guard version() == 2 else { throw PipelineError.modelLoad }
            load = try symbol("load", Load.self)
            begin = try symbol("begin", Begin.self)
            run = try symbol("run", Run.self)
            cancel = try symbol("cancel", Control.self)
            free = try symbol("free", Control.self)
            library = handle
        } catch { dlclose(handle); throw error }
    }
    deinit { dlclose(library) }
}

/// Owns the native context and joins every in-flight operation before free.
/// The same lock publishes request tickets and arms the native cancel flag.
/// A cancellation before the queued native call cannot be cleared at entry.
final class Psy2RecognitionBackend: ASRBackend, @unchecked Sendable {
    private final class Context: @unchecked Sendable {
        let api: Psy2NativeAPI
        let pointer: UnsafeMutableRawPointer
        let id: String
        init(api: Psy2NativeAPI, pointer: UnsafeMutableRawPointer, id: String) {
            self.api = api; self.pointer = pointer; self.id = id
        }
        deinit { api.free(pointer) }
    }
    private let queue = DispatchQueue(label: "org.openoffline.psy2", qos: .userInitiated)
    private let lock = NSLock()
    private var context: Context?
    private var loading: (UUID, Task<Void, Error>)?
    private var active: (UUID, Task<ASRResult, Error>)?
    private var closing: (UUID, Task<Void, Never>)?

    func load(modelURL: URL) async throws {
        try Task.checkCancellation()
        guard let definition = Psy2LocalCatalog.profiles.first(where: { $0.manifest.id == modelURL.lastPathComponent }),
              Psy2NativeAPI.bundledBinary != nil else { throw PipelineError.modelLoad }
        let id = UUID()
        let task = try lock.withLock {
            guard loading == nil, active == nil, closing == nil, context == nil else { throw PipelineError.modelLoad }
            let work = Task {
                // A receipt plus all pinned file stamps/hashes must match.
                let local = URL(fileURLWithPath: modelURL.path, isDirectory: true)
                guard let verified = try await Psy2LocalCatalog.verifiedDirectory(root: local.deletingLastPathComponent(), package: definition.manifest),
                      verified.standardizedFileURL.path == local.standardizedFileURL.path
                else { throw PackageError.integrity }
                try Task.checkCancellation()
                let api = try Psy2NativeAPI()
                let result = try await withCheckedThrowingContinuation { (c: CheckedContinuation<Context, Error>) in
                    self.queue.async {
                        guard self.lock.withLock({ self.loading?.0 == id && self.closing == nil && self.loading?.1.isCancelled == false })
                        else { c.resume(throwing: CancellationError()); return }
                        let model = verified.appendingPathComponent(Psy2LocalCatalog.modelFilename)
                        guard let ptr = model.path.withCString({ api.load($0, definition.nativeProfile) })
                        else { c.resume(throwing: PipelineError.modelLoad); return }
                        c.resume(returning: Context(api: api, pointer: ptr, id: definition.manifest.id))
                    }
                }
                try Task.checkCancellation()
                try self.lock.withLock {
                    guard self.loading?.0 == id, self.closing == nil, self.loading?.1.isCancelled == false else { throw CancellationError() }
                    self.context = result
                }
            }
            loading = (id, work)
            return work
        }
        defer { lock.withLock { if loading?.0 == id { loading = nil } } }
        do {
            try await withTaskCancellationHandler { try await task.value } onCancel: { self.cancelLoad(id) }
            try Task.checkCancellation()
        } catch {
            // A cancellation after context publication must not leave a
            // successfully loaded context behind for the caller's failed load.
            let failed = lock.withLock { () -> Context? in
                guard loading?.0 == id else { return nil }
                let old = context; context = nil; return old
            }
            if let failed { await release(failed) }
            throw error
        }
    }

    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        try Task.checkCancellation()
        guard let language, RecognitionCatalog.supportsPsy2(language) else { throw PipelineError.recognitionUnavailable }
        guard !audio.samples.isEmpty else { throw PipelineError.noSpeech }
        let id = UUID()
        let task = try lock.withLock {
            guard loading == nil, active == nil, closing == nil, let context else { throw PipelineError.modelLoad }
            let work = Task {
                let started = ProcessInfo.processInfo.systemUptime
                let samples = audio.samples
                // Keep the accepted single-utterance path; bound very long
                // recordings and native output allocation.
                let ranges = samples.count <= 16000 * 60 ? [0..<samples.count] : RecognitionChunks.ranges(samples: samples, sampleRate: 16000)
                var pieces: [String] = []
                for range in ranges {
                    try Task.checkCancellation()
                    let pcm = Array(samples[range])
                    let text = try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
                        self.queue.async {
                            let ready = self.lock.withLock {
                                guard self.active?.0 == id, self.active?.1.isCancelled == false,
                                      self.closing == nil else { return false }
                                return context.api.begin(context.pointer) == 0
                            }
                            guard ready else { c.resume(throwing: CancellationError()); return }
                            var out = [CChar](repeating: 0, count: 65536)
                            let rc = pcm.withUnsafeBufferPointer { p in
                                out.withUnsafeMutableBufferPointer { o in
                                    context.api.run(context.pointer, p.baseAddress!, Int32(p.count), o.baseAddress!, o.count)
                                }
                            }
                            if rc == 2 { c.resume(throwing: CancellationError()); return }
                            guard rc == 0, let decoded = String(validatingUTF8: out), !decoded.isEmpty else {
                                c.resume(throwing: PipelineError.inference); return
                            }
                            c.resume(returning: decoded)
                        }
                    }
                    try Task.checkCancellation()
                    pieces.append(text)
                }
                let text = pieces.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw PipelineError.noSpeech }
                // The user explicitly selects RU/EN. No claim that QVAC
                // forced or independently verified the language.
                return ASRResult(text: text, language: language, processingSeconds: ProcessInfo.processInfo.systemUptime - started, engineID: context.id)
            }
            active = (id, work)
            return work
        }
        defer { lock.withLock { if active?.0 == id { active = nil } } }
        let result = try await withTaskCancellationHandler { try await task.value } onCancel: { self.cancelRun(id) }
        try Task.checkCancellation()
        try lock.withLock {
            guard active?.0 == id, !task.isCancelled, closing == nil else { throw CancellationError() }
        }
        return result
    }

    private func cancelLoad(_ id: UUID) { lock.withLock { if loading?.0 == id { loading?.1.cancel() } } }
    private func cancelRun(_ id: UUID) {
        lock.withLock {
            guard active?.0 == id else { return }
            active?.1.cancel()
            if let context { context.api.cancel(context.pointer) }
        }
    }
    func cancel() {
        lock.withLock {
            loading?.1.cancel(); active?.1.cancel()
            if let context { context.api.cancel(context.pointer) }
        }
    }
    private func release(_ context: Context) async {
        // Keep the context alive through the serial native queue's barrier.
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            queue.async { withExtendedLifetime(context) {}; c.resume() }
        }
    }
    func unload() async {
        let job = lock.withLock {
            if let closing { return closing.1 }
            let id = UUID(), oldLoad = loading?.1, oldRun = active?.1
            oldLoad?.cancel(); oldRun?.cancel()
            if let context { context.api.cancel(context.pointer) }
            loading = nil; active = nil
            let work = Task {
                _ = await oldLoad?.result; _ = await oldRun?.result
                let old = self.lock.withLock { () -> Context? in
                    let old = self.context; self.context = nil; return old
                }
                if let old { await self.release(old) }
                self.lock.withLock { if self.closing?.0 == id { self.closing = nil } }
            }
            closing = (id, work)
            return work
        }
        await job.value
    }
}
