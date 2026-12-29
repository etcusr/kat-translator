import Foundation
import AVFoundation
import SpeechRecognitionRuntime
import OfflineCore
final class SpeechCancelFlag: @unchecked Sendable {
    let pointer: OpaquePointer
    init() throws { guard let p = wt_cancel_create() else { throw PipelineError.modelLoad }; pointer = p }
    func cancel() { wt_cancel_set(pointer) }
    var cancelled: Bool { wt_abort(UnsafeMutableRawPointer(pointer)) }
    deinit { wt_cancel_free(pointer) }
}
private final class LegacySherpaSpeechBackend: SpeechSynthesisBackend, @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.openoffline.synthesis", qos: .userInitiated)
    private var omniVoice: OmniVoiceSynthesis?
    private var context: OpaquePointer?
    private var wayuContext: UnsafeMutableRawPointer?
    private var wayuDirectory: URL?
    private var wayuVoice = WayuVoice.defaultVoice
    private var diagnosticModel = ""
    private var mmsText: MMSSpeechText?
    private var supertonic = false
    private var languageCode = "en"
    private let lock = NSLock()
    private var flag: SpeechCancelFlag?
    #if os(macOS)
    // Only the existing synthesis queue can access these native contexts.
    // The active key distinguishes a cached context from an uncached owner.
    private struct PiperKey: Hashable {
        let directory: String, language: String
        let modelBytes: Int, modelDate: Date, tokenBytes: Int, tokenDate: Date
    }
    private var piperCache = CompactVoiceCache<PiperKey, OpaquePointer>()
    private var activePiper: PiperKey?
    private var memoryPressureAt: Double?
    private var pressureMonitor: DispatchSourceMemoryPressure?

    init() {
        let monitor = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: queue)
        monitor.setEventHandler { [weak self] in
            guard let self else { return }
            self.memoryPressureAt = ProcessInfo.processInfo.systemUptime
            // Preserve a running voice; release only inactive cached contexts.
            self.piperCache.discard(except: self.activePiper).forEach { SherpaOnnxDestroyOfflineTts($0) }
        }
        pressureMonitor = monitor
        monitor.resume()
    }

    private func mayRetainPiper(_ directory: URL) -> Bool {
        guard directory.lastPathComponent.hasPrefix("vits-piper-") else { return false }
        let process = ProcessInfo.processInfo
        return CompactVoiceResidencyPolicy.allows(physicalMemory: process.physicalMemory,
            memorySaving: UserDefaults.standard.bool(forKey: "memorySaving"),
            lowPower: process.isLowPowerModeEnabled,
            thermalHeadroom: [.nominal, .fair].contains(process.thermalState),
            secondsSinceMemoryPressure: memoryPressureAt.map { process.systemUptime - $0 } ?? .infinity)
    }

    private func piperKey(directory: URL, language: SpeechLanguage, model: URL, tokens: URL) -> PiperKey? {
        guard let m = try? model.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]),
              let t = try? tokens.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey,.contentModificationDateKey]),
              m.isRegularFile == true, t.isRegularFile == true,
              let modelBytes = m.fileSize, let modelDate = m.contentModificationDate,
              let tokenBytes = t.fileSize, let tokenDate = t.contentModificationDate,
              modelBytes > 0, modelBytes <= CompactVoiceResidencyPolicy.maximumModelBytes else { return nil }
        return PiperKey(directory: directory.standardizedFileURL.path, language: language.rawValue,
            modelBytes: modelBytes, modelDate: modelDate, tokenBytes: tokenBytes, tokenDate: tokenDate)
    }

    private func releaseLegacyContext(retainCached: Bool) {
        if let context, activePiper == nil { SherpaOnnxDestroyOfflineTts(context) }
        context = nil; activePiper = nil
        if !retainCached { piperCache.discard().forEach { SherpaOnnxDestroyOfflineTts($0) } }
    }
    #endif

    func load(directory: URL, language: SpeechLanguage) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in queue.async {
            self.diagnosticModel = directory.lastPathComponent + ":" + language.rawValue
            let loadStart = Date.timeIntervalSinceReferenceDate
            SpeechMemoryTrace.record("load.begin", model: self.diagnosticModel)
            defer { SpeechMemoryTrace.record("load.end", model: self.diagnosticModel, seconds: Date.timeIntervalSinceReferenceDate - loadStart, code: self.context != nil || self.wayuContext != nil || self.omniVoice != nil ? 0 : -1) }
            self.omniVoice = nil
            #if os(macOS)
            let retainPiper = self.mayRetainPiper(directory)
            self.releaseLegacyContext(retainCached: retainPiper)
            #else
            if let context = self.context { SherpaOnnxDestroyOfflineTts(context); self.context = nil }
            #endif
            if let wayu = self.wayuContext { ot_wayu_free(wayu); self.wayuContext = nil }
            self.wayuDirectory = nil; self.mmsText = nil
            if language == .thai, let fragment = directory.fragment, fragment.hasPrefix("wayu:") || fragment == "makham" {
                guard ot_wayu_frontend_init(Bundle.main.resourcePath ?? Bundle.main.bundlePath) != 0 else { c.resume(throwing: PipelineError.modelLoad); return }
                self.wayuVoice = WayuVoice(rawValue: String(fragment.dropFirst(5))) ?? WayuVoice.defaultVoice
                self.wayuDirectory = directory
                // Only widen the ORT worker pool on capable phones with thermal headroom.
                var threads: Int32 = 2
                #if os(iOS) && !targetEnvironment(simulator)
                let device = ProcessInfo.processInfo
                if device.activeProcessorCount >= 6, device.physicalMemory >= 8_000_000_000,
                   device.thermalState == .nominal, !device.isLowPowerModeEnabled,
                   !UserDefaults.standard.bool(forKey: "memorySaving") {
                    threads = 4
                }
                #endif
                if fragment == "makham" {
                    self.wayuContext = ot_makham_load(directory.appendingPathComponent("makham-female.bin").path, threads)
                } else {
                    self.wayuContext = ot_wayu_load_with_threads(
                        directory.appendingPathComponent("wayu-prosody.bin").path,
                        directory.appendingPathComponent("wayu-curves.bin").path,
                        directory.appendingPathComponent("wayu-decoder.bin").path, threads)
                }
                if self.wayuContext == nil { c.resume(throwing: PipelineError.modelLoad) } else { c.resume() }
                return
            }
            if directory.lastPathComponent == "omnivoice-q8-base" {
                do {
                    guard let definition = AdditionalVoiceCatalog.catalog.package(containing: "omnivoice-q8-base"), definition.supports(language.rawValue) else { throw PipelineError.voiceUnavailable }
                    self.omniVoice = try OmniVoiceSynthesis(directory: directory, language: definition.runtimeLanguage(language.rawValue))
                    c.resume()
                } catch { c.resume(throwing: error) }
                return
            }
            if language == .thai { c.resume(throwing: PipelineError.modelLoad); return }
            self.languageCode = language.rawValue
            self.supertonic = FileManager.default.fileExists(atPath: directory.appendingPathComponent("tts.json").path)
            if self.supertonic {
                self.context = ot_supertonic_create(directory.path)
                if self.context == nil { c.resume(throwing: PipelineError.modelLoad) } else { c.resume() }
                return
            }
            guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil),
                  files.filter({ $0.pathExtension == "onnx" }).count == 1,
                  let model = files.first(where: { $0.pathExtension == "onnx" })?.lastPathComponent else {
                c.resume(throwing: PipelineError.modelLoad); return
            }
            if directory.lastPathComponent.hasPrefix("mms-tts-") {
                guard let tokens = try? String(contentsOf: directory.appendingPathComponent("tokens.txt"), encoding: .utf8) else {
                    c.resume(throwing: PipelineError.modelLoad); return
                }
                self.mmsText = MMSSpeechText(tokens: tokens)
            }
            var data = directory.appendingPathComponent("espeak-ng-data").path
            if directory.lastPathComponent.hasPrefix("piper-"), !FileManager.default.fileExists(atPath: data) {
                guard let bundled = Bundle.main.url(forResource: "espeak-ng-data", withExtension: nil) else {
                    c.resume(throwing: PipelineError.modelLoad); return
                }
                data = bundled.path
            }
            let modelURL = directory.appendingPathComponent(model)
            let tokensURL = directory.appendingPathComponent("tokens.txt")
            #if os(macOS)
            let key = retainPiper ? self.piperKey(directory: directory, language: language, model: modelURL, tokens: tokensURL) : nil
            if let key, let cached = self.piperCache.reuse(key) {
                self.context = cached; self.activePiper = key
                SpeechMemoryTrace.record("load.reuse", model: self.diagnosticModel, code: Int32(self.piperCache.count))
                c.resume(); return
            }
            // If eligibility or file stamps changed, no stale inactive context survives.
            if key == nil { self.piperCache.discard().forEach { SherpaOnnxDestroyOfflineTts($0) } }
            #endif
            self.context = ot_tts_create(modelURL.path, tokensURL.path, FileManager.default.fileExists(atPath: data) ? data : "")
            #if os(macOS)
            if let key, let created = self.context {
                self.activePiper = key
                self.piperCache.insert(created, for: key).forEach { SherpaOnnxDestroyOfflineTts($0) }
            }
            #endif
            if self.context == nil {
                #if os(macOS)
                self.piperCache.discard().forEach { SherpaOnnxDestroyOfflineTts($0) }
                #endif
                c.resume(throwing: PipelineError.modelLoad)
            } else { c.resume() }
        } }
    }
    private func setFlag(_ value: SpeechCancelFlag?) { lock.lock(); defer { lock.unlock() }; flag = value }
    func cancel() { lock.lock(); defer { lock.unlock() }; flag?.cancel() }
    func synthesize(text: String) async throws -> SpeechPCM {
        try Task.checkCancellation()
        let flag = try SpeechCancelFlag(); setFlag(flag); defer { setFlag(nil) }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in self.queue.async {
                if let omni = self.omniVoice {
                    let start = Date.timeIntervalSinceReferenceDate
                    SpeechMemoryTrace.record("synthesis.begin", model: self.diagnosticModel)
                    do {
                        let pcm = try omni.synthesize(text, flag: flag)
                        SpeechMemoryTrace.record("synthesis.end", model: self.diagnosticModel, seconds: Date.timeIntervalSinceReferenceDate - start, code: Int32(pcm.samples.count))
                        continuation.resume(returning: pcm)
                    } catch {
                        SpeechMemoryTrace.record("synthesis.end", model: self.diagnosticModel, seconds: Date.timeIntervalSinceReferenceDate - start, code: flag.cancelled ? -5 : -1)
                        continuation.resume(throwing: error)
                    }
                    return
                }
                if let wayu = self.wayuContext, let directory = self.wayuDirectory {
                    do {
                        guard !flag.cancelled else { throw CancellationError() }
                        var tokens = [Int64](repeating: 0, count: 502)
                        let length = ot_wayu_frontend_tokens(text, &tokens, Int32(tokens.count))
                        guard length > 2 else { throw length == -2 ? PipelineError.tooLong : WayuSpeechError.pronunciation }
                        guard !flag.cancelled else { throw CancellationError() }
                        var count: Int32 = 0
                        let output: UnsafeMutablePointer<Float>?
                        if directory.fragment == "makham" {
                            output = ot_makham_generate(wayu, &tokens, length, &count, UnsafeMutableRawPointer(flag.pointer))
                        } else {
                            var style = [Float](repeating: 0, count: 256)
                            guard ot_wayu_frontend_style(directory.appendingPathComponent("wayu-styles.bin").path, self.wayuVoice.rawValue, length - 2, &style) != 0 else { throw PipelineError.modelLoad }
                            guard !flag.cancelled else { throw CancellationError() }
                            output = ot_wayu_generate(wayu, &tokens, length, &style, &count, UnsafeMutableRawPointer(flag.pointer))
                        }
                        guard let output else {
                            if flag.cancelled { throw CancellationError() }
                            throw count == -2 ? PipelineError.tooLong : PipelineError.invalidAudio
                        }
                        defer { ot_wayu_audio_free(output) }
                        guard !flag.cancelled else { throw CancellationError() }
                        continuation.resume(returning: SpeechPCM(samples: Array(UnsafeBufferPointer(start: output, count: Int(count))), sampleRate: 24000))
                    } catch { continuation.resume(throwing: error) }
                    return
                }
                guard let context = self.context, !flag.cancelled else { continuation.resume(throwing: CancellationError()); return }
                // Voices read "16-е" as digits plus a letter; spell such ordinals out first.
                let text = self.languageCode == "ru" ? RussianSpeechText.expandOrdinals(text) : text
                let input: String
                do { input = try self.mmsText?.prepare(text, language: self.languageCode) ?? text }
                catch { continuation.resume(throwing: error); return }
                let synthesisStart = Date.timeIntervalSinceReferenceDate
                SpeechMemoryTrace.record("synthesis.begin", model: self.diagnosticModel)
                let output = self.supertonic
                    ? ot_supertonic_generate(context, text, self.languageCode, UnsafeMutableRawPointer(flag.pointer))
                    : ot_tts_generate(context, input, UnsafeMutableRawPointer(flag.pointer))
                SpeechMemoryTrace.record("synthesis.end", model: self.diagnosticModel, seconds: Date.timeIntervalSinceReferenceDate - synthesisStart, code: output?.pointee.n ?? -1)
                guard let output else { continuation.resume(throwing: flag.cancelled ? CancellationError() : PipelineError.invalidAudio); return }
                defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(output) }
                guard !flag.cancelled else { continuation.resume(throwing: CancellationError()); return }
                let n = Int(output.pointee.n); let rate = Int(output.pointee.sample_rate)
                guard rate > 0, n > 0, let samples = output.pointee.samples else { continuation.resume(throwing: PipelineError.invalidAudio); return }
                guard n <= rate * 60 else { continuation.resume(throwing: PipelineError.tooLong); return }
                let pcm = Array(UnsafeBufferPointer(start: samples, count: n))
                guard pcm.allSatisfy(\.isFinite) else { continuation.resume(throwing: PipelineError.invalidAudio); return }
                continuation.resume(returning: SpeechPCM(samples: pcm, sampleRate: rate))
            } }
        } onCancel: { flag.cancel() }
    }
    func unload() async {
        cancel()
        await withCheckedContinuation { c in queue.async {
            self.omniVoice = nil; self.mmsText = nil
            #if os(macOS)
            self.releaseLegacyContext(retainCached: false)
            #else
            if let p = self.context { SherpaOnnxDestroyOfflineTts(p); self.context = nil }
            #endif
            if let p = self.wayuContext { ot_wayu_free(p); self.wayuContext = nil }; self.wayuDirectory = nil
            c.resume()
        } }
    }
    deinit {
        #if os(macOS)
        pressureMonitor?.cancel()
        releaseLegacyContext(retainCached: false)
        #else
        if let context { SherpaOnnxDestroyOfflineTts(context) }
        #endif
        if let wayuContext { ot_wayu_free(wayuContext) }
    }
}

private enum WayuSpeechError: LocalizedError {
    case pronunciation
    var errorDescription: String? { L10n.text("Не удалось озвучить часть тайского текста. Перевод сохранён.") }
}

/// A local, opt-in Pocket voice. All returned PCM (including Piper fallback)
/// uses 24 kHz so a single saved/streamed utterance never mixes sample rates.
/// The legacy engine stays unchanged for all existing voice selections.
final class SherpaSpeechBackend: SpeechSynthesisBackend, @unchecked Sendable {
    private let legacy = LegacySherpaSpeechBackend()
    private let lock = NSLock()
    private var pocket: ProductPocketBackend?

    private var activePocket: ProductPocketBackend? { lock.withLock { pocket } }
    func load(directory: URL, language: SpeechLanguage) async throws {
        if let old = activePocket {
            await old.unload()
            lock.withLock { if pocket === old { pocket = nil } }
        }
        try Task.checkCancellation()
        guard directory.lastPathComponent == PocketVoiceCatalog.id else {
            try await legacy.load(directory: directory, language: language)
            return
        }
        guard language == .english, let fallbackID = PocketVoiceCatalog.fallbackID(for: directory) else {
            throw PipelineError.voiceUnavailable
        }
        await legacy.unload()
        try Task.checkCancellation()
        let next = ProductPocketBackend(fallbackID: fallbackID)
        lock.withLock { pocket = next }
        do { try await next.load(directory: directory, language: language) }
        catch {
            await next.unload()
            lock.withLock { if pocket === next { pocket = nil } }
            throw error
        }
    }
    func synthesize(text: String) async throws -> SpeechPCM {
        if let pocket = activePocket { return try await pocket.synthesize(text: text) }
        return try await legacy.synthesize(text: text)
    }
    func cancel() { activePocket?.cancel(); legacy.cancel() }
    func unload() async {
        if let old = activePocket {
            await old.unload()
            lock.withLock { if pocket === old { pocket = nil } }
        }
        await legacy.unload()
    }
    // Diagnostic only; never inferred from an audio buffer or a filename.
    var pocketRoute: String? { activePocket?.lastRoute }
}

private final class ProductPocketBackend: SpeechSynthesisBackend, @unchecked Sendable {
    private let fallbackID: String
    private let fallback = LegacySherpaSpeechBackend()
    private let lock = NSLock()
    private var manager: PocketTtsSmallManager?
    private var fallbackDirectory: URL?
    private var loading: (UUID, Task<(PocketTtsSmallManager, URL), Error>)?
    private var active: (UUID, Task<SpeechPCM, Error>)?
    private var closing: (UUID, Task<Void, Never>)?
    private var route = ""
    var lastRoute: String { lock.withLock { route } }

    init(fallbackID: String) { self.fallbackID = fallbackID }

    func load(directory: URL, language: SpeechLanguage) async throws {
        try Task.checkCancellation()
        guard language == .english, PocketVoiceCatalog.fallbackIDs.contains(fallbackID),
              directory.lastPathComponent == PocketVoiceCatalog.id,
              PocketVoiceCatalog.fallbackID(for: directory) == fallbackID else { throw PipelineError.voiceUnavailable }
        // Strip the app-owned route metadata before comparing verified file paths.
        let local = URL(fileURLWithPath: directory.path, isDirectory: true)
        let root = local.deletingLastPathComponent()
        let id = UUID()
        let task = try lock.withLock {
            guard closing == nil, loading == nil, active == nil, manager == nil else { throw PipelineError.modelLoad }
            let work = Task {
                guard let verified = try await PocketVoiceCatalog.verifiedDirectory(root: root, package: PocketVoiceCatalog.manifest),
                      verified.standardizedFileURL.path == local.standardizedFileURL.path else { throw PackageError.integrity }
                let manifests = try PocketVoiceCatalog.manifests()
                guard let manifest = manifests.first(where: { $0.id == self.fallbackID }),
                      let directory = try await PocketVoiceCatalog.verifiedDirectory(root: root, package: manifest),
                      directory.standardizedFileURL.path == root.appendingPathComponent(self.fallbackID).standardizedFileURL.path
                else { throw PipelineError.voiceUnavailable }
                try Task.checkCancellation()
                KatFluidAudio.ensureLocalOnly()
                let m = PocketTtsSmallManager(model: .english2m, defaultVoice: "alba", computeUnits: .cpuAndNeuralEngine, mimiPrecision: .fp32)
                try await m.load(from: verified)
                try Task.checkCancellation()
                return (m, directory)
            }
            loading = (id, work)
            return work
        }
        defer { lock.withLock { if loading?.0 == id { loading = nil } } }
        let value = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        try Task.checkCancellation()
        try lock.withLock {
            guard loading?.0 == id, closing == nil, !task.isCancelled else { throw CancellationError() }
            manager = value.0; fallbackDirectory = value.1; route = ""
        }
    }

    func synthesize(text: String) async throws -> SpeechPCM {
        try Task.checkCancellation()
        guard text.count <= 180 else { throw PipelineError.tooLong }
        let prepared = EnglishSpeechText.prepareForPocket(text).flatMap { $0.utf16.count <= 1024 ? $0 : nil }
        let id = UUID()
        let task = try lock.withLock {
            guard closing == nil, loading == nil, active == nil, let manager, let fallbackDirectory else { throw PipelineError.modelLoad }
            let work = Task { () throws -> SpeechPCM in
                try Task.checkCancellation()
                if let prepared {
                    let session = try await manager.makeSession(voice: "alba", seed: 42)
                    do {
                        try Task.checkCancellation()
                        session.enqueue(prepared); session.finish()
                        var samples: [Float] = []
                        for try await frame in session.frames {
                            try Task.checkCancellation()
                            guard frame.samples.allSatisfy(\.isFinite),
                                  samples.count + frame.samples.count <= 24_000 * 60 else { throw PipelineError.invalidAudio }
                            samples.append(contentsOf: frame.samples)
                        }
                        await session.cancel()
                        try Task.checkCancellation()
                        guard !samples.isEmpty else { throw PipelineError.invalidAudio }
                        return SpeechPCM(samples: samples, sampleRate: 24_000)
                    } catch { await session.cancel(); throw error }
                }
                // The original, unmodified fragment goes to the verified Piper
                // package, never to a network service or a guessed expansion.
                do {
                    try await self.fallback.load(directory: fallbackDirectory, language: .english)
                    try Task.checkCancellation()
                    let pcm = try await self.fallback.synthesize(text: text)
                    await self.fallback.unload()
                    try Task.checkCancellation()
                    return try Self.resample(pcm)
                } catch { await self.fallback.unload(); throw error }
            }
            active = (id, work); route = prepared == nil ? "piper:" + fallbackID : "pocket"
            return work
        }
        defer { lock.withLock { if active?.0 == id { active = nil } } }
        let pcm = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel(); self.fallback.cancel() }
        try Task.checkCancellation()
        try lock.withLock {
            guard closing == nil, active?.0 == id, !task.isCancelled else { throw CancellationError() }
        }
        return pcm
    }

    func cancel() {
        lock.withLock { loading?.1.cancel(); active?.1.cancel() }
        fallback.cancel()
    }
    func unload() async {
        // Coalesce unloads and invalidate the operation tickets before the
        // barrier is released. An older caller cannot re-publish its manager.
        let task = lock.withLock {
            if let closing { return closing.1 }
            let id = UUID(), oldLoad = loading?.1, oldRun = active?.1
            loading = nil; active = nil
            let task = Task {
                oldLoad?.cancel(); oldRun?.cancel(); self.fallback.cancel()
                _ = await oldLoad?.result; _ = await oldRun?.result
                await self.fallback.unload()
                self.lock.withLock {
                    if self.closing?.0 == id {
                        self.manager = nil; self.fallbackDirectory = nil; self.route = ""; self.closing = nil
                    }
                }
            }
            closing = (id, task)
            return task
        }
        await task.value
    }

    private static func resample(_ pcm: SpeechPCM) throws -> SpeechPCM {
        try Task.checkCancellation()
        guard pcm.sampleRate > 0, pcm.sampleRate <= 192_000, !pcm.samples.isEmpty,
              pcm.samples.count <= pcm.sampleRate * 60, pcm.samples.allSatisfy(\.isFinite) else { throw PipelineError.invalidAudio }
        if pcm.sampleRate == 24_000 { return pcm }
        guard let inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(pcm.sampleRate), channels: 1, interleaved: false),
              let outputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat),
              let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(pcm.samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(ceil(Double(pcm.samples.count) * 24_000 / Double(pcm.sampleRate))) + 256),
              let channel = input.floatChannelData?[0] else { throw PipelineError.invalidAudio }
        input.frameLength = AVAudioFrameCount(pcm.samples.count)
        pcm.samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
        var sent = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, flag in
            if sent { flag.pointee = .endOfStream; return nil }
            sent = true; flag.pointee = .haveData; return input
        }
        try Task.checkCancellation()
        guard status != .error, error == nil, output.frameLength > 0,
              output.frameLength <= 24_000 * 60, let samples = output.floatChannelData?[0] else { throw PipelineError.invalidAudio }
        let result = Array(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
        guard result.allSatisfy(\.isFinite) else { throw PipelineError.invalidAudio }
        return SpeechPCM(samples: result, sampleRate: 24_000)
    }
}
