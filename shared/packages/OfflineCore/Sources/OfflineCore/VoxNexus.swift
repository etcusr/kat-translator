import Foundation
import Darwin

/// Only languages present both in the pinned GGUF and Kat's enabled catalog.
public enum VoxNexus {
    public static let filename = "VoxNexus-MT-0.6B-Q4_0.gguf"
    public static let languages = Set("ar bn cs de en es fa fr gu he hi id it ja km ko mr ms my nl pl pt ru ta te th tl tr ur vi zh".split(separator: " ").map(String.init))
    public static let bytes: Int64 = 362_850_848
    public static let digest = "8e5bb02399d158d5d4ddf0f9a705115b60d8c2af4f301de43d2bcea7e2b9cd97"
    /// In compact Auto and manual Vox, use the same choice for display,
    /// download and inference. A package for the opposite direction cannot count.
    public static func modelForPair(source: SpeechLanguage?, target: SpeechLanguage,
                                    directionInstalled: Bool = false, directionHosted: Bool = false,
                                    installed: (TranslationModel) -> Bool) -> TranslationModel? {
        guard target.isEnabled, source?.isEnabled != false else { return nil }
        let language = source ?? target
        if TranslationModel.voxNexus.supports(source: language, target: target) { return .voxNexus }
        if directionInstalled { return .opusDirections }
        if source != nil && TranslationModel.opusBig.supports(source: language, target: target) {
            if installed(.opusBig) { return .opusBig }
        }
        let index = TranslationModel.index9B.supports(source: language, target: target)
        if index && installed(.index9B) { return .index9B }
        if directionHosted { return .opusDirections }
        if source != nil && TranslationModel.opusBig.supports(source: language, target: target) { return .opusBig }
        return index ? .index9B : nil
    }

    public static func coversAny(_ setup: LanguageSetup) -> Bool {
        guard languages.contains(setup.primaryID) else { return false }
        return setup.targetIDs.contains { $0 != setup.primaryID && languages.contains($0) }
    }

    public static var binary: URL? {
        #if os(macOS)
        let path = "libKatVoxRuntime.dylib"
        #else
        let path = "KatVoxRuntime.framework/KatVoxRuntime"
        #endif
        // iOS may deny the process execution permission check even for its own
        // signed dylibs. dyld validates the embedded framework when it is loaded.
        let frameworks = Bundle.main.privateFrameworksURL ?? Bundle.main.bundleURL.appendingPathComponent("Frameworks")
        let url = frameworks.appendingPathComponent(path)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// Models that come from an optional, first-party asset pack. The signed bundle
/// advertises packs only if they were prepared for this build.
public enum CompactTranslation {
    public static let tinyMemoryLimit: UInt64 = 4_500_000_000
    public static func preferred(source: SpeechLanguage, target: SpeechLanguage, strongDevice: Bool,
                                 memory: UInt64, available: (TranslationModel) -> Bool) -> TranslationModel? {
        guard source != target else { return nil }
        if strongDevice && TranslationModel.index9B.supports(source: source, target: target) { return .index9B }
        if TranslationModel.voxNexus.supports(source: source, target: target) && available(.voxNexus) { return .voxNexus }
        if memory < tinyMemoryLimit && TranslationModel.opusTiny.supports(source: source, target: target)
            && available(.opusTiny) { return .opusTiny }
        return nil
    }
}

private final class VoxLibrary: @unchecked Sendable {
    typealias Load = @convention(c) (UnsafePointer<CChar>, Int32) -> OpaquePointer?
    typealias Operation = @convention(c) (OpaquePointer) -> Void
    typealias Translate = @convention(c) (OpaquePointer, UnsafePointer<CChar>, UnsafePointer<CChar>,
        UnsafePointer<CChar>, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>, UnsafeMutablePointer<Double>) -> Int32
    let load: Load
    let release, cancel: Operation
    let translate: Translate
    // Keep the native image resident. The library registers Objective-C classes
    // and Metal backends. Only model contexts are released when switching.
    static let shared = try? VoxLibrary()
    private init() throws {
        guard let url = VoxNexus.binary, let library = dlopen(url.path, RTLD_LOCAL | RTLD_NOW),
              let open = dlsym(library, "kat_vox_load"), let close = dlsym(library, "kat_vox_free"),
              let stop = dlsym(library, "kat_vox_cancel"), let run = dlsym(library, "kat_vox_translate") else {
            throw PipelineError.modelLoad
        }
        load = unsafeBitCast(open, to: Load.self)
        release = unsafeBitCast(close, to: Operation.self)
        cancel = unsafeBitCast(stop, to: Operation.self)
        translate = unsafeBitCast(run, to: Translate.self)
    }
}

private final class VoxContext: @unchecked Sendable {
    let library: VoxLibrary
    let pointer: OpaquePointer
    init(url: URL, useMetal: Bool) throws {
        guard url.isFileURL, let lib = VoxLibrary.shared,
              let ptr = lib.load(url.path, useMetal ? 1 : 0) else { throw PipelineError.modelLoad }
        library = lib
        pointer = ptr
    }
    deinit { library.release(pointer) }
}

private final class VoxCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var context: VoxContext?
    private var generation: UInt64 = 0
    func install(_ new: VoxContext?) {
        lock.lock(); defer { lock.unlock() }
        context = new
    }
    func ticket() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        return generation
    }
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        if let context { context.library.cancel(context.pointer) }
    }
}

/// Native work is serialized on the actor. Cancellation may interrupt native
/// inference from any thread, including while the actor is occupied.
public actor VoxTranslationBackend: TranslationBackend {
    private var context: VoxContext?
    private let interruption = VoxCancellation()
    private let metal: Bool
    public init(useMetal: Bool = true) { metal = useMetal }

    public func load(modelURL: URL) async throws {
        let ticket = interruption.ticket()
        interruption.install(nil)
        context = nil
        try Task.checkCancellation()
        let loaded = try VoxContext(url: modelURL, useMetal: metal)
        try Task.checkCancellation()
        guard interruption.ticket() == ticket else { throw CancellationError() }
        context = loaded
        interruption.install(loaded)
    }
    public func load(modelURL: URL, model: TranslationModel) async throws {
        guard model == .voxNexus else { throw PipelineError.modelLoad }
        try await load(modelURL: modelURL)
    }
    public nonisolated func cancel() { interruption.cancel() }
    public func unload() async {
        interruption.install(nil)
        context = nil
    }
    public func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: { _ in })
    }
    public func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                          progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        try await translate(text: text, source: source, target: target, progress: progress, partial: { _ in })
    }
    public func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                          progress: @escaping @Sendable (TranslationProgress) -> Void,
                          partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        guard let context else { throw PipelineError.modelLoad }
        guard TranslationModel.voxNexus.supports(source: source, target: target) else { throw PipelineError.modelLanguageUnavailable }
        guard !text.utf8.contains(0), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PipelineError.unsupportedText
        }
        if source == target { return .init(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1) }
        let start = ProcessInfo.processInfo.systemUptime
        let ticket = interruption.ticket()
        var work = TranslationWork(pieces: [text])
        var result = ""
        var first: Double?
        progress(work.progress)
        while let piece = work.current {
            try Task.checkCancellation()
            guard ticket == interruption.ticket() else { throw CancellationError() }
            let input = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if input.isEmpty { work.completeCurrent(); progress(work.progress); continue }
            var output: UnsafeMutablePointer<CChar>?
            var seconds = 0.0
            let offset = ProcessInfo.processInfo.systemUptime - start
            let code = context.library.translate(context.pointer, input, source.rawValue, target.rawValue, &output, &seconds)
            defer { if let output { free(output) } }
            try Task.checkCancellation()
            guard ticket == interruption.ticket(), code != 7 else { throw CancellationError() }
            if code == 5 {
                // Both encoder overflow and truncated generation must be retried.
                guard input.count > 1 else { throw PipelineError.tooLong }
                try work.splitCurrent()
                progress(work.progress)
                continue
            }
            if code == 4 { throw PipelineError.modelLanguageUnavailable }
            guard code == 0, let output, let answer = String(validatingUTF8: output),
                  !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PipelineError.inference }
            if first == nil { first = offset + seconds }
            if !result.isEmpty { result += piece.prefix(while: \.isWhitespace).contains("\n") ? "\n\n" : " " }
            result += answer
            work.completeCurrent()
            progress(work.progress)
            partial(result)
        }
        return .init(text: result, firstTokenSeconds: first, processingSeconds: ProcessInfo.processInfo.systemUptime - start,
                     fragments: work.progress.completedParts)
    }
}
