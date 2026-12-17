import Foundation
import UIKit
import Combine
import Photos
import OfflineCore

@MainActor final class CameraModel: ObservableObject {
    let translation = ImageTranslationSession(backend: RoutedTranslationBackend())
    let packages: PackageDownloadCoordinator
    @Published var source: SpeechLanguage = .english
    @Published var target: SpeechLanguage = .russian
    @Published var automaticSource = false
    @Published var pair: LanguagePair?
    @Published private(set) var needsDirection = false
    @Published var readingOrder: ImageReadingOrder = .standard
    @Published private(set) var readingOrderFallback = false
    @Published private(set) var takingPhoto = false
    @Published var forceOpenOCR = false
    @Published private(set) var frozen: UIImage?
    @Published private(set) var overlay: UIImage?
    @Published private(set) var error: String?
    @Published private(set) var message: String?
    @Published private(set) var engine = ""
    @Published private(set) var recognizing = false
    @Published private(set) var active = false
    @Published private(set) var opening = false
    private let history: HistoryModel?
    private var archivedScene: Int?
    private var archiving: Task<Void, Never>?
    var hasResult: Bool { frozen != nil }
    private var frame: CGImage?
    /// Signature of `frame`, so checks against the latest frame do not redraw it on the main actor (audit 22.10, iOS C3).
    private var frameSignature: [UInt8] = []
    private var anchor: [UInt8] = []
    private var ocrTask: Task<Void, Never>?
    private var startup: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    private var generation = 0
    private var scene = 0
    private var lastOCR = 0.0
    private let ocr = HybridOCR()
    private let activation = CameraActivationGate()
    private var observers = Set<AnyCancellable>()
    private var orientation: CameraFrameOrientation = .portrait
    private var orientationRevision = 0
    private var overlayRevision = 0
    private var pendingOverlay: (blocks: [TranslatedImageBlock], size: CGSize, revision: Int, scene: Int)?
    private var overlayTask: Task<Void, Never>?
    lazy var capture = CameraCapture { [weak self] image, signature, revision in await self?.receive(image, signature: signature, revision: revision) }
    func orient(_ value: CameraFrameOrientation) {
        guard value != orientation else { return }
        orientation = value; orientationRevision += 1
        capture.setOrientation(value, revision: orientationRevision)
        // Frozen/imported photos are already upright and must not be rotated a second time.
        guard frozen == nil else { return }
        scene += 1; ocrTask?.cancel(); translation.clearScene()
        frame = nil; overlay = nil; anchor = []; lastOCR = 0
    }
    func clearTextResult() {
        scene += 1; ocrTask?.cancel(); translation.clearScene(); overlay = nil; message = nil
    }
    init(packages: PackageDownloadCoordinator, history: HistoryModel? = nil) {
        self.packages = packages; self.history = history
        translation.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &observers)
        translation.$complete.filter { $0 }.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.archiveResultIfNeeded() }
        }.store(in: &observers)
        translation.$translated.sink { [weak self] blocks in self?.scheduleOverlay(blocks) }.store(in: &observers)
    }
    /// A frame-sized raster with text fitting for every block took the main actor on each block update.
    /// Render off it, one at a time; only the newest blocks of the current scene are shown (audit 22.10, iOS C2).
    private func scheduleOverlay(_ blocks: [TranslatedImageBlock]) {
        guard let frame else { return }
        overlayRevision += 1
        guard !blocks.isEmpty else { overlay = nil; return }
        pendingOverlay = (blocks, CGSize(width: frame.width, height: frame.height), overlayRevision, scene)
        guard overlayTask == nil else { return }
        overlayTask = Task {
            while let job = pendingOverlay {
                pendingOverlay = nil
                let image = await Task.detached(priority: .userInitiated) { CameraOverlay.render(size: job.size, blocks: job.blocks) }.value
                if job.revision == overlayRevision && job.scene == scene { overlay = image }
            }
            overlayTask = nil
        }
    }
    private var router: PlanRouter { ChatAccount.shared.router }
    private var selectedGeneration: Int?
    var needsOpenModel: Bool { pair == nil && !automaticSource && ((forceOpenOCR && packages.ocr(source) != nil) || !HybridOCR.supports(source)) }
    var canSave: Bool { frozen != nil && translation.complete && !recognizing && error == nil && !translation.translated.isEmpty }
    var canCapture: Bool { active && frame != nil && frozen == nil && !takingPhoto }
    private var localModel: TranslationModel {
        packages.modelForPair(source: automaticSource ? nil : source, target: target)
    }
    private var missingTranslator: String { L10n.text("Сначала скачайте модель перевода в разделе «Модели».") }
    var status: String {
        if router.enabled {
            if frozen == nil { return L10n.text("Сделайте или выберите снимок для отправки в ChatGPT.") }
            if recognizing { return L10n.text("Распознаю текст…") }
            return router.notice ?? "ChatGPT"
        }
        if (pair == nil && !automaticSource && !localModel.supports(source: source, target: target)) || !TranslationLanguage.details(target).connected(to: localModel) { return PipelineError.modelLanguageUnavailable.localizedDescription }
        if opening { return L10n.text("Готовлю перевод с камеры…") }
        if takingPhoto { return L10n.text("Снимаю…") }
        if needsOpenModel && packages.ocr(source) == nil { return L10n.text("Распознавание этого языка камерой пока не подключено. Используйте текстовый режим.") }
        if needsOpenModel && packages.ocr(source)?.installedURL == nil { return L10n.text("Скачайте OCR-пакет в настройках распознавания") }
        if recognizing { return L10n.text("Распознаю текст…") }
        if translation.working { return L10n.text("Перевожу надписи…") }
        if translation.complete { return frozen == nil ? L10n.text("Перевод обновляется при изменении текста") : L10n.text("Перевод снимка готов") }
        return frozen == nil ? L10n.text("Наведите камеру на текст") : L10n.text("Текст не найден")
    }
    /// The OCR package behind the status hint, so the camera can download it in place.
    var statusShortcut: PackageShortcut? {
        status == L10n.text("Скачайте OCR-пакет в настройках распознавания") ? .ocr(source) : nil
    }
    func open(modelURL: URL?) async {
        guard await activation.waitForClose(closing) else { return }
        guard !active, startup == nil else { return }
        guard modelURL != nil || router.enabled else { error = L10n.text("Сначала скачайте модель перевода в разделе «Модели»."); return }
        generation += 1; let id = generation; active = true; opening = true; error = nil; message = nil
        let task = Task {
            defer { opening = false; startup = nil }
            if let modelURL, !router.enabled { await translation.prepare(modelURL, model: localModel) }
            guard id == generation, !Task.isCancelled else { return }
            // A failed preparation keeps its error but leaves the camera inactive, so the shutter offers
            // "Start" again instead of staying disabled until the camera is closed (audit 22.10, iOS C4).
            guard translation.ready || router.enabled else { active = false; return }
            // Closing invalidates any pending raster. Rebuild a retained photo's overlay on return.
            if frozen != nil { scheduleOverlay(translation.translated) }
            do { if frozen == nil { try await capture.start() }; if id != generation || Task.isCancelled { await capture.stop() } }
            catch { if id == generation { self.error = error.localizedDescription } }
        }
        startup = task; await task.value
    }
    private func receive(_ image: CGImage, signature: [UInt8], revision: Int) {
        guard revision == orientationRevision, active, !opening, !takingPhoto, frozen == nil else { return }
        frame = image; frameSignature = signature
        guard !router.enabled else { return }
        if !anchor.isEmpty && CameraOverlay.distance(signature,anchor) > 0.025 { scene += 1; translation.clearScene(); overlay = nil; anchor = signature }
        guard ocrTask == nil, translation.ready, ProcessInfo.processInfo.systemUptime-lastOCR >= 0.8 else { return }
        if needsOpenModel && packages.ocr(source)?.installedURL == nil { return }
        recognize(image, signature: signature)
    }
    func chooseDirection(_ language: SpeechLanguage) {
        guard needsDirection, let pair, pair.other(than: language) != nil,
              let image = frozen?.cgImage, !recognizing, active else { return }
        recognize(image, signature: frameSignature, forceSource: language)
    }
    private func recognize(_ image: CGImage, signature: [UInt8], forceSource: SpeechLanguage? = nil) {
        let online = router.enabled, request = router.generation
        guard !online || (frozen != nil && selectedGeneration == request) else { return }
        needsDirection = false
        let pair = pair, id = generation, sceneID = scene
        let automatic = automaticSource || (pair != nil && forceSource == nil)
        let language = forceSource ?? pair?.first ?? source
        let initialTarget = pair?.other(than: language) ?? target
        let force = !automatic && forceOpenOCR && packages.ocr(language) != nil, modelURL = automatic ? nil : packages.ocr(language)?.installedURL
        let order: ImageReadingOrder = frozen == nil ? .standard : readingOrder
        recognizing = true; error = nil; readingOrderFallback = false; lastOCR = ProcessInfo.processInfo.systemUptime
        ocrTask = Task {
            var destination = initialTarget
            defer { recognizing = false; ocrTask = nil }
            do {
                if online {
                    let start = ProcessInfo.processInfo.systemUptime
                    let jpeg = try await ChatImages.jpeg(image)
                    try Task.checkCancellation()
                    guard request == router.generation, active, id == generation, sceneID == scene else { return }
                    let answer = try await router.run(automatic ? pair.map { .pairedJPEG(jpeg, $0) } ?? .jpeg(jpeg) : .jpeg(jpeg), source: automatic ? nil : language, target: destination)
                    try Task.checkCancellation()
                    guard request == router.generation, active, id == generation, sceneID == scene else { return }
                    if let answer {
                        if let pair {
                            guard let other = pair.other(than: answer.language) else { throw PipelineError.textNeedsLanguage }
                            destination = other
                        }
                        engine = "ChatGPT"; source = answer.language; target = destination
                        translation.acceptPlanImage(answer, target: destination, seconds: ProcessInfo.processInfo.systemUptime - start)
                        return
                    }
                    if !packages.routesByPair && !translation.ready {
                        guard let model = packages.translationURL else { throw PlanFailure.noLocalModel }
                        await translation.prepare(model, model: packages.selectedTranslation)
                        try Task.checkCancellation()
                        guard active, id == generation, sceneID == scene, request == router.generation, translation.ready else { return }
                    }
                }
                guard pair != nil || ((automatic || localModel.supports(source: language, target: destination)) &&
                      TranslationLanguage.details(destination).connected(to: localModel)) else { throw PipelineError.modelLanguageUnavailable }
                let result = try await ocr.recognize(image, source: automatic ? nil : language, forceOpen: force, modelURL: modelURL, readingOrder: order)
                try Task.checkCancellation()
                guard id == generation, sceneID == scene, active, pair == self.pair,
                      pair != nil || (automatic == automaticSource && (automatic || language == source) && destination == target) else { return }
                if frozen == nil, frame != nil, CameraOverlay.distance(signature,frameSignature) > 0.025 { return }
                anchor = signature; engine = result.engine
                readingOrderFallback = !result.blocks.isEmpty && result.appliedReadingOrder != order
                if !result.blocks.isEmpty {
                    let resolved: SpeechLanguage
                    if automatic {
                        let text = result.blocks.map(\.text).joined(separator: "\n")
                        guard let detected = pair == nil ? TextLanguageDetection.detect(text) : pair?.detect(text) else { throw PipelineError.textNeedsLanguage }
                        resolved = detected
                    } else { resolved = language }
                    if let pair {
                        guard let other = pair.other(than: resolved) else { throw PipelineError.textNeedsLanguage }
                        destination = other
                    }
                    source = resolved; target = destination
                    let choice = packages.modelForPair(source: resolved, target: destination)
                    guard choice.supports(source: resolved, target: destination) else { throw PipelineError.modelLanguageUnavailable }
                    if packages.routesByPair {
                        guard let url = packages.readyURL(for: choice, source: resolved, target: destination) else { error = missingTranslator; return }
                        if translation.model != choice || !translation.ready {
                            await translation.close()
                            try Task.checkCancellation()
                            guard active, id == generation, sceneID == scene, request == router.generation else { return }
                            await translation.prepare(url, model: choice)
                            try Task.checkCancellation()
                            guard active, id == generation, sceneID == scene, request == router.generation,
                                  translation.ready, translation.model == choice else { return }
                        }
                    }
                    translation.submit(result.blocks, source: resolved, target: destination)
                }
                if frozen != nil && result.blocks.isEmpty { error = CameraError.noText.localizedDescription }
            } catch PipelineError.textNeedsLanguage where pair != nil {
                if id == generation, sceneID == scene, frozen != nil { needsDirection = true }
            } catch is CancellationError {} catch { if id == generation && sceneID == scene { self.error = error.localizedDescription } }
        }
    }
    func takePicture() async {
        guard canCapture else { return }
        takingPhoto = true; let id = generation
        defer { takingPhoto = false }
        do {
            let image = try await capture.takePhoto()
            guard active, id == generation, !Task.isCancelled else { return }
            await usePicture(image)
        } catch { if id == generation { self.error = error.localizedDescription } }
    }
    func importData(_ data: Data) async {
        do {
            let image = try await Task.detached(priority: .userInitiated) { try CameraOverlay.decode(data) }.value
            guard active, !Task.isCancelled else { return }
            await usePicture(image)
        } catch { self.error = error.localizedDescription }
    }
    /// Imports a picked photo from its temporary file and removes the file (audit 22.10, iOS C5).
    func importFile(_ file: URL) async {
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let image = try await Task.detached(priority: .userInitiated) { try CameraOverlay.decode(file: file) }.value
            guard active, !Task.isCancelled else { return }
            await usePicture(image)
        } catch { self.error = error.localizedDescription }
    }
    private func usePicture(_ image: CGImage) async {
        guard active else { return }
        selectedGeneration = router.generation
        scene += 1; let sceneID = scene; frozen = UIImage(cgImage: image); frame = image; frameSignature = []; overlay = nil; message = nil; translation.clearScene()
        ocrTask?.cancel(); await ocrTask?.value
        guard active, sceneID == scene else { return }
        await capture.stop()
        let signature = await Task.detached(priority: .userInitiated) { CameraOverlay.signature(image) }.value
        guard active, sceneID == scene else { return }
        frameSignature = signature
        recognize(image,signature:signature)
    }
    func changedOptions() async {
        needsDirection = false
        scene += 1; let sceneID = scene; translation.clearScene(); overlay = nil; error = nil; message = nil; anchor = []
        ocrTask?.cancel(); await ocrTask?.value
        guard active, sceneID == scene else { return }
        if pair == nil && packages.routesByPair && !router.enabled && !automaticSource && packages.readyURL(for: localModel, source: source, target: target) == nil {
            error = missingTranslator
            return
        }
        guard let frozen = frozen?.cgImage else { return }
        let signature = await Task.detached(priority: .userInitiated) { CameraOverlay.signature(frozen) }.value
        guard active, sceneID == scene else { return }
        recognize(frozen,signature:signature)
    }
    func resume() async {
        needsDirection = false
        scene += 1; let sceneID = scene; ocrTask?.cancel(); await ocrTask?.value
        guard active, sceneID == scene else { return }
        frozen = nil; frame = nil; overlay = nil; error = nil; message = nil; anchor = []; readingOrderFallback = false; translation.clearScene()
        do { try await capture.start(); if !active { await capture.stop() } } catch { self.error = error.localizedDescription }
    }
    private func archiveResultIfNeeded() {
        guard let history, frozen != nil, translation.complete, archivedScene != scene, let frame, !translation.translated.isEmpty else { return }
        let id = scene, blocks = translation.translated, source = source, target = target, previous = archiving
        archivedScene = id
        archiving = Task {
            // Compositing and PNG encoding of a photo up to 3072 px held the main actor for hundreds of ms.
            // Render from the final blocks (the shown overlay may still be rendering) and keep archive order (audit 22.10, iOS C1).
            await previous?.value
            let png = await Task.detached(priority: .utility) {
                CameraOverlay.composite(frame, overlay: CameraOverlay.render(size: CGSize(width: frame.width, height: frame.height), blocks: blocks)).jpegData(compressionQuality: CameraOverlay.photoQuality)
            }.value
            guard let png else { return }
            do { try await history.saveImage(png, blocks: blocks, source: source, target: target) }
            catch { if scene == id { self.error = error.localizedDescription } }
        }
    }
    /// Export the completed blocks, independently of a preview raster that may still be rendering.
    func renderedPicture() async throws -> UIImage {
        guard canSave, let frame else { throw CameraError.image }
        let blocks = translation.translated
        return await Task.detached(priority: .userInitiated) {
            let overlay = CameraOverlay.render(size: CGSize(width: frame.width, height: frame.height), blocks: blocks)
            return CameraOverlay.composite(frame, overlay: overlay)
        }.value
    }
    func savePicture() async {
        do {
            let image = try await renderedPicture()
            let permission = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
            guard permission == .authorized || permission == .limited else { error = L10n.text("Разрешите добавление снимков в Фото в настройках iPhone."); return }
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAsset(from: image) }
            message = L10n.text("Картинка с переводом сохранена в Фото.")
        } catch { self.error = error.localizedDescription }
    }
    func sharePicture() async throws -> URL {
        let image = try await renderedPicture()
        return try await Task.detached(priority: .userInitiated) {
            guard let data = image.jpegData(compressionQuality: CameraOverlay.photoQuality) else { throw CameraError.image }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("Translated-"+UUID().uuidString+".jpg")
            try data.write(to:url,options:[.atomic,.completeFileProtection]); return url
        }.value
    }
    func close() async {
        activation.invalidate()
        if let closing { await closing.value; return }
        archiveResultIfNeeded()
        let retained = archivedScene == scene
        active = false; generation += 1; scene += 1; if retained { archivedScene = scene }; startup?.cancel(); ocrTask?.cancel()
        let starting = startup, recognizing = ocrTask
        let task = Task {
            await translation.close(preservingResult: frozen != nil); await starting?.value; await recognizing?.value; await archiving?.value
            await capture.stop(); await ocr.unload()
            if frozen == nil { frame = nil; overlay = nil; anchor = [] }; closing = nil
        }
        closing = task; await task.value
    }
}
