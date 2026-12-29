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
    private var pendingCaptions: ImageCaptionGroup?
    private var contextPrefix = ""
    private var displayPartials = false
    public private(set) var model: TranslationModel = .index9B
    private var partialRequest: UUID?
    private struct DisplayKey: Hashable {
        let text: String
        let x: Double, y: Double, width: Double, height: Double
        init(_ text: String, _ box: ImageTextBox) {
            self.text = text; x = box.x; y = box.y; width = box.width; height = box.height
        }
    }
    public var displayedBlocks: [TranslatedImageBlock] {
        // A small scene avoids hash-table allocation. Dense OCR pages should
        // not scan every finished box again for every displayed box.
        if blocks.count <= 64 || translated.count <= 64 {
            return blocks.compactMap { block in
                if let finished = translated.first(where: { $0.original == block.text && $0.box == block.box }) { return finished }
                if let partialTranslation, partialTranslation.original == block.text, partialTranslation.box == block.box { return partialTranslation }
                return nil
            }
        }
        var finished: [DisplayKey: TranslatedImageBlock] = [:]
        finished.reserveCapacity(translated.count)
        for block in translated {
            let key = DisplayKey(block.original, block.box)
            if finished[key] == nil { finished[key] = block } // Preserve first-match semantics.
        }
        return blocks.compactMap { block in
            if let result = finished[DisplayKey(block.text, block.box)] { return result }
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
    private var protectedKeys: Set<String>?
    private var weights: [String: (length: Int, occurrences: Int)] = [:]
    private var totalCharacters = 0
    private var finishedCharacters = 0
    private var generation = 0
    private var job: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    public init(backend: any TranslationBackend) { self.backend = backend }
    private func key(_ text: String, _ source: SpeechLanguage, _ target: SpeechLanguage) -> String { contextPrefix + source.rawValue + ">" + target.rawValue + ":" + text }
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
        document = nil; pendingCaptions = nil; contextPrefix = ""
        error = nil; protectedKeys = nil; weights = [:]
        self.source = answer.language; self.target = target
        blocks = answer.blocks.map { ImageTextBlock(text: $0.original, box: $0.box) }
        review = []
        translated = answer.blocks
        timing = TranslationTiming(recognitionSeconds: nil, translationSeconds: seconds)
        complete = true
    }
    /// Repeated live OCR must not rewind the current block, redraw the same
    /// overlay or invalidate progress callbacks. A moved label is a new frame.
    public func submitLiveFrame(_ blocks: [ImageTextBlock], source: SpeechLanguage, target: SpeechLanguage,
                                recognitionSeconds: Double) {
        guard ready, closing == nil else { return }
        if !usesDocumentContext, document == nil, error == nil, complete || working,
           source == self.source, target == self.target, blocks == self.blocks { return }
        submit(blocks, source: source, target: target, recognitionSeconds: recognitionSeconds)
    }

    public func submit(_ blocks: [ImageTextBlock], source: SpeechLanguage, target: SpeechLanguage? = nil,
                       recognitionSeconds: Double? = nil, contextualCaptions: Bool = false) {
        guard ready, closing == nil else { return }
        scene += 1; partialRequest = nil; partialTranslation = nil; progress = nil
        displayPartials = showsTranslationPartials && model == .index9B
        timing = nil; self.recognitionSeconds = recognitionSeconds; translationSeconds = 0
        self.blocks = blocks.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.box.width > 0 && $0.box.height > 0 }
        document = usesDocumentContext ? TranslationDocument(text: self.blocks.map(\.text).joined(separator: "\n\n")) : nil
        pendingCaptions = contextualCaptions && model == .index9B && document == nil ? ImageCaptionGroup(self.blocks) : nil
        contextPrefix = document?.id.uuidString ?? (pendingCaptions == nil ? "" : UUID().uuidString)
        self.source = source; self.target = target ?? source.opposite; error = nil
        protectedKeys = nil
        weights = [:]
        totalCharacters = 0
        for block in self.blocks {
            let count = block.text.count
            weights[block.text, default: (count, 0)].occurrences += 1
            totalCharacters += count
        }
        trimCache()
        publish()
        updateProgress()
        startIfNeeded()
    }
    private func publish() {
        finishedCharacters = 0
        translated = blocks.compactMap { block in
            guard let text = source == target ? block.text : cache[key(block.text, source, target)] else { return nil }
            finishedCharacters += weights[block.text]?.length ?? 0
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
        // A backend can report many times per block. Count identical labels
        // together without rescanning the entire OCR page on the main actor.
        var completed = finishedCharacters
        if let activeText, let local, let weight = weights[activeText] {
            completed += Int(Double(weight.length) * min(1, max(0, local.fraction))) * weight.occurrences
        }
        let visible = min(totalCharacters, max(progress?.completedCharacters ?? 0, completed))
        if progress?.completedCharacters == visible, progress?.completedParts == translated.count { return }
        progress = TranslationProgress(
            completedCharacters: visible, totalCharacters: totalCharacters,
            completedParts: translated.count, totalParts: blocks.count,
            revision: (progress?.revision ?? 0) + 1)
    }
    private func startIfNeeded() {
        guard job == nil, ready, !complete, !blocks.isEmpty else { return }
        let id = generation; working = true
        job = Task { [self] in
            defer { partialRequest = nil; partialTranslation = nil; progress = nil; working = false; job = nil }
            while id == generation, !Task.isCancelled, !complete,
                  let block = blocks.first(where: { cache[key($0.text, source, target)] == nil }) {
                if let group = pendingCaptions {
                    pendingCaptions = nil
                    let requested = scene
                    let result = try? await backend.translate(text: group.input, source: source, target: target)
                    guard id == generation, !Task.isCancelled else { return }
                    guard requested == scene, let result else { continue }
                    translationSeconds += max(0, result.processingSeconds)
                    guard let lines = group.aligned(result.text) else { continue }
                    for (original, text) in zip(group.originals, lines) {
                        let id = key(original, source, target)
                        cache[id] = text
                        order.append(id)
                    }
                    trimCache()
                    publish()
                    updateProgress()
                    continue
                }
                let language = source, destination = target, cacheKey = key(block.text, source, target), requestScene = scene
                do {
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
                        guard display else { return }
                        Task { @MainActor [weak self] in
                            guard let self, self.generation == id, self.scene == requestScene, self.partialRequest == request else { return }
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
                    trimCache()
                    publish()
                    updateProgress()
                } catch {
                    guard id == generation, !Task.isCancelled else { return }
                    // A new import can replace the scene while the previous
                    // block is still running. Its failure belongs to that block.
                    if requestScene != scene { continue }
                    if !(error is CancellationError) { self.error = error.localizedDescription }
                    return
                }
            }
        }
    }

    private func trimCache() {
        var excess = order.count - 256
        guard excess > 0 else { return }
        // A dense page can use more entries than the idle cache limit.
        // Keep all visible labels and trim the old page in a single pass.
        if protectedKeys == nil {
            protectedKeys = Set(blocks.map { key($0.text, source, target) })
        }
        guard let protectedKeys else { return }
        order.removeAll { candidate in
            guard excess > 0, !protectedKeys.contains(candidate) else { return false }
            cache[candidate] = nil
            excess -= 1
            return true
        }
    }

    public func clearScene() {
        scene += 1; partialRequest = nil; partialTranslation = nil; progress = nil
        pendingCaptions = nil; contextPrefix = ""
        blocks = []; document = nil; protectedKeys = nil; weights = [:]; totalCharacters = 0
        recognitionSeconds = nil; translationSeconds = 0; error = nil
        trimCache()
        publish()
    }
    public func waitForIdle() async { await job?.value }
    public func close(preservingResult: Bool = false) async {
        if let closing { await closing.value; return }
        generation += 1; partialRequest = nil; partialTranslation = nil; progress = nil; ready = false; job?.cancel(); backend.cancel(); if !preservingResult { clearScene() }
        let previous = job
        let task = Task { await previous?.value; await backend.unload(); cache = [:]; order = []; protectedKeys = nil; closing = nil }
        closing = task; await task.value
    }
}
