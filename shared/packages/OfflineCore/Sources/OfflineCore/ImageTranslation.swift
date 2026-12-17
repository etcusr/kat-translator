import Foundation
import Combine

/// Normalized coordinates, with the origin at the top left of the upright image.
public struct ImageTextBox: Sendable, Equatable {
    public let x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        let right = min(1, max(0, x + width)), bottom = min(1, max(0, y + height))
        self.x = min(1, max(0, x)); self.y = min(1, max(0, y))
        self.width = max(0, right - self.x); self.height = max(0, bottom - self.y)
    }
}
public struct ImageTextBlock: Sendable, Equatable {
    public let text: String, box: ImageTextBox
    public init(text: String, box: ImageTextBox) { self.text = text; self.box = box }
}
public struct TranslatedImageBlock: Sendable {
    public let original: String, translation: String, box: ImageTextBox
}
/// One translator owns one native context. New scenes replace pending work rather than queueing frames.
@MainActor public final class ImageTranslationSession: ObservableObject {
    @Published public private(set) var translated: [TranslatedImageBlock] = []
    @Published public private(set) var partialTranslation: TranslatedImageBlock?
    @Published public private(set) var progress: TranslationProgress?
    public var showsTranslationPartials = false
    public var usesDocumentContext = false
    private var document: TranslationDocument?
    private var displayPartials = false
    public private(set) var model: TranslationModel = .index9B
    private var partialRequest: UUID?
    private var readyProgress: [String: TranslationProgress] = [:]
    public var displayedBlocks: [TranslatedImageBlock] {
        blocks.compactMap { block in
            if let finished = translated.first(where: { $0.original == block.text && $0.box == block.box }) { return finished }
            if let partialTranslation, partialTranslation.original == block.text, partialTranslation.box == block.box { return partialTranslation }
            return nil
        }
    }
    @Published public private(set) var ready = false
    @Published public private(set) var working = false
    @Published public private(set) var error: String?
    @Published public private(set) var complete = false
    @Published public private(set) var review: [VoxReview] = []
    @Published public private(set) var timing: TranslationTiming?
    private var scene = 0
    private var recognitionSeconds: Double?
    private var translationSeconds = 0.0
    private let backend: any TranslationBackend
    private var blocks: [ImageTextBlock] = []
    private var source: SpeechLanguage = .russian
    private var target: SpeechLanguage = .english
    private var cache: [String: String] = [:]
    private var order: [String] = []
    private var generation = 0
    private var job: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    public init(backend: any TranslationBackend) { self.backend = backend }
    private func key(_ text: String, _ source: SpeechLanguage, _ target: SpeechLanguage) -> String { (document?.id.uuidString ?? "") + source.rawValue + ">" + target.rawValue + ":" + text }
    public func prepare(_ url: URL, model: TranslationModel = .index9B) async {
        if let closing { await closing.value }
        guard job == nil, !ready else { return }
        generation += 1; let id = generation; working = true; error = nil; self.model = model
        let task = Task {
            defer { working = false; job = nil }
            do { try await backend.load(modelURL: url, model: model); try Task.checkCancellation(); guard id == generation else { return }; ready = true }
            catch is CancellationError {} catch { if id == generation { self.error = error.localizedDescription } }
        }
        job = task; await task.value
    }
    /// A complete remote scene is presented and archived like local OCR, without
    /// mixing its translations into the local block cache.
    public func acceptPlanImage(_ answer: PlanTranslation, target: SpeechLanguage, seconds: Double) {
        guard closing == nil, !answer.blocks.isEmpty else { return }
        if job != nil { generation += 1; job?.cancel(); backend.cancel() }
        scene += 1; partialRequest = nil; partialTranslation = nil; progress = nil
        readyProgress.removeAll(); document = nil; error = nil
        self.source = answer.language; self.target = target
        blocks = answer.blocks.map { ImageTextBlock(text: $0.original, box: $0.box) }
        review = []
        translated = answer.blocks
        timing = TranslationTiming(recognitionSeconds: nil, translationSeconds: seconds)
        complete = true
    }
    public func submit(_ blocks: [ImageTextBlock], source: SpeechLanguage, target: SpeechLanguage? = nil, recognitionSeconds: Double? = nil) {
        guard ready, closing == nil else { return }
        scene += 1; partialRequest = nil; partialTranslation = nil; progress = nil; readyProgress.removeAll()
        displayPartials = showsTranslationPartials && model == .index9B
        timing = nil; self.recognitionSeconds = recognitionSeconds; translationSeconds = 0
        self.blocks = blocks.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.box.width > 0 && $0.box.height > 0 }
        document = usesDocumentContext ? TranslationDocument(text: self.blocks.map(\.text).joined(separator: "\n\n")) : nil
        self.source = source; self.target = target ?? source.opposite; error = nil; publish()
        updateProgress()
        startIfNeeded()
    }
    private func publish() {
        translated = blocks.compactMap { block in
            guard let text = source == target ? block.text : cache[key(block.text, source, target)] else { return nil }
            return TranslatedImageBlock(original: block.text, translation: text, box: block.box)
        }
        complete = !blocks.isEmpty && translated.count == blocks.count
        // Compare corresponding boxes, so that a number moving to another label is noticed too.
        if complete && model == .voxNexus {
            let findings = Set(translated.flatMap {
                VoxReview.check($0.original, translation: $0.translation, source: source, target: target)
            })
            review = VoxReview.allCases.filter { findings.contains($0) }
        } else if !review.isEmpty { review = [] }
        timing = complete ? TranslationTiming(recognitionSeconds: recognitionSeconds, translationSeconds: translationSeconds) : nil
    }
    /// Parts are OCR blocks; backend chunks contribute only within their block's character weight.
    /// Keep one scene-wide denominator even when the backend retries or starts a new request.
    private func updateProgress(activeText: String? = nil, local: TranslationProgress? = nil) {
        guard !blocks.isEmpty, !complete else { progress = nil; return }
        var completed = 0, finished = 0
        let total = blocks.reduce(0) { $0 + $1.text.count }
        for block in blocks {
            if cache[key(block.text, source, target)] != nil {
                completed += block.text.count; finished += 1
            } else if let local = (block.text == activeText ? local : nil) ?? readyProgress[key(block.text, source, target)] {
                completed += Int(Double(block.text.count) * min(1, max(0, local.fraction)))
            }
        }
        progress = TranslationProgress(
            completedCharacters: min(total, max(progress?.completedCharacters ?? 0, completed)),
            totalCharacters: total, completedParts: finished, totalParts: blocks.count,
            revision: (progress?.revision ?? 0) + 1)
    }
    private func startIfNeeded() {
        guard job == nil, ready, !complete, !blocks.isEmpty else { return }
        let id = generation; working = true
        job = Task {
            defer { partialRequest = nil; partialTranslation = nil; progress = nil; readyProgress.removeAll(); working = false; job = nil }
            do {
                while id == generation, !Task.isCancelled,
                      let block = blocks.first(where: { cache[key($0.text, source, target)] == nil }) {
                    if [.opusBig, .opusTiny, .opusDirections].contains(model) {
                        try await translateReadyBlocks(generation: id)
                        continue
                    }
                    let language = source, destination = target, cacheKey = key(block.text, source, target), requestScene = scene
                    let request = UUID(), display = displayPartials
                    partialRequest = request
                    let document = self.document
                    let reportProgress: @Sendable (TranslationProgress) -> Void = { [weak self] value in
                        Task { @MainActor [weak self] in
                            guard let self, self.generation == id, self.scene == requestScene, self.partialRequest == request else { return }
                            self.updateProgress(activeText: block.text, local: value)
                        }
                    }
                    let reportPartial: @Sendable (String) -> Void = { [weak self] text in
                        Task { @MainActor [weak self] in
                            guard display, let self, self.generation == id, self.scene == requestScene, self.partialRequest == request else { return }
                            self.partialTranslation = TranslatedImageBlock(original: block.text, translation: text, box: block.box)
                        }
                    }
                    let result: TranslationResult
                    if let document {
                        result = try await backend.translate(text: block.text, source: language, target: destination, document: document, progress: reportProgress, partial: reportPartial)
                    } else {
                        result = try await backend.translate(text: block.text, source: language, target: destination, progress: reportProgress, partial: reportPartial)
                    }
                    partialRequest = nil; partialTranslation = nil
                    try Task.checkCancellation(); guard id == generation else { return }
                    guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PipelineError.inference }
                    if requestScene == scene { translationSeconds += max(0, result.processingSeconds) }
                    cache[cacheKey] = result.text; order.append(cacheKey)
                    evictOldCacheEntry()
                    publish()
                    updateProgress()
                }
            } catch is CancellationError {} catch { if id == generation { self.error = error.localizedDescription } }
        }
    }

    /// OCR has already produced these blocks. Never wait for another frame to fill a batch.
    private func translateReadyBlocks(generation id: Int) async throws {
        let language = source, destination = target, requestScene = scene
        var selection: [ImageTextBlock] = [], selectedKeys: [String] = [], seen: Set<String> = []
        for block in blocks {
            let cacheKey = key(block.text, language, destination)
            guard cache[cacheKey] == nil, seen.insert(cacheKey).inserted else { continue }
            selection.append(block); selectedKeys.append(cacheKey)
            if selection.count == 8 { break }
        }
        let selected = selection, keys = selectedKeys
        guard !selected.isEmpty else { return }
        let request = UUID()
        partialRequest = request; readyProgress.removeAll()
        let result = try await backend.translateReady(texts: selected.map(\.text), source: language, target: destination,
            progress: { [weak self] index, value in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == id, self.scene == requestScene, self.partialRequest == request,
                          selected.indices.contains(index), value.totalCharacters == selected[index].text.count else { return }
                    let cacheKey = keys[index]
                    if let previous = self.readyProgress[cacheKey],
                       value.revision < previous.revision || value.completedCharacters < previous.completedCharacters { return }
                    self.readyProgress[cacheKey] = value
                    self.updateProgress()
                }
            }, completed: { [weak self] index, item in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == id, self.scene == requestScene, self.partialRequest == request,
                          selected.indices.contains(index), !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    let cacheKey = keys[index]
                    if self.cache[cacheKey] == nil { self.order.append(cacheKey) }
                    self.cache[cacheKey] = item.text; self.readyProgress[cacheKey] = nil
                    self.evictOldCacheEntry(); self.publish(); self.updateProgress()
                }
            })
        try Task.checkCancellation()
        guard id == self.generation else { throw CancellationError() }
        guard result.items.count == selected.count,
              result.items.allSatisfy({ !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw PipelineError.inference }
        // The returned result is authoritative even if a callback task has not reached MainActor yet.
        if requestScene == scene { translationSeconds += max(0, result.processingSeconds) }
        for (index, item) in result.items.enumerated() {
            if cache[keys[index]] == nil { order.append(keys[index]) }
            cache[keys[index]] = item.text
            evictOldCacheEntry()
        }
        if partialRequest == request { partialRequest = nil }
        readyProgress.removeAll(); publish(); updateProgress()
    }

    private func evictOldCacheEntry() {
        // Keep the current scene, including identical text at different boxes.
        if order.count > 256, let victim = order.first(where: { candidate in !blocks.contains { key($0.text, source, target) == candidate } }) {
            cache[victim] = nil; order.removeAll { $0 == victim }
        }
    }

    public func clearScene() { scene += 1; partialRequest = nil; partialTranslation = nil; progress = nil; readyProgress.removeAll(); blocks = []; recognitionSeconds = nil; translationSeconds = 0; publish() }
    public func waitForIdle() async { await job?.value }
    public func close(preservingResult: Bool = false) async {
        if let closing { await closing.value; return }
        generation += 1; partialRequest = nil; partialTranslation = nil; progress = nil; readyProgress.removeAll(); ready = false; job?.cancel(); backend.cancel(); if !preservingResult { clearScene() }
        let previous = job
        let task = Task { await previous?.value; await backend.unload(); cache = [:]; order = []; closing = nil }
        closing = task; await task.value
    }
}
