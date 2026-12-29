import SwiftUI
import AppKit
import Combine
import ImageIO
import CoreText
import UniformTypeIdentifiers
import OfflineCore

@MainActor final class CameraModel: ObservableObject {
    let translation: ImageTranslationSession
    let router: PlanRouter
    // Keep image-only detection independent of the conversation and the text tab.
    @Published private(set) var toPrimary = UserDefaults.standard.bool(forKey: "macOnlineImageToPrimary")
    var primaryLanguage: SpeechLanguage {
        SpeechLanguage(rawValue: packages.languageSetup.primaryID) ?? .russian
    }
    var detectsForPrimary: Bool { router.enabled && toPrimary }
    var requiresNewSubmission: Bool { image != nil && router.enabled && selectedGeneration != router.generation }

    func setPrimaryMode(_ enabled: Bool, selection: LanguageSelection) {
        guard router.enabled, !recognizing, !opening, !translation.working else { return }
        toPrimary = enabled
        UserDefaults.standard.set(enabled, forKey: "macOnlineImageToPrimary")
        if !requiresNewSubmission { applySelection(selection) }
    }
    // A detected source and target describe the result, never the next import.
    private var pickerSelection: LanguageSelection?
    @discardableResult
    func configure(_ selection: LanguageSelection) -> Bool {
        let changed = pickerSelection != selection
        pickerSelection = selection
        pair = selection.pair
        automaticSource = selection.automaticActive(in: .camera)
        if !hasResult || (changed && !router.enabled) {
            source = selection.runtimeSource ?? .english
            target = selection.runtimeTarget ?? .russian
        }
        return changed
    }
    func applySelection(_ selection: LanguageSelection) {
        configure(selection)
        recognize()
    }
    func submitCurrentImage(_ selection: LanguageSelection) {
        guard requiresNewSubmission, active, !recognizing, !opening, !translation.working else { return }
        selectedGeneration = router.generation
        applySelection(selection)
    }
    let packages: PackageDownloadCoordinator
    @Published var source: SpeechLanguage = .english
    @Published var target: SpeechLanguage = .russian
    @Published var automaticSource = false
    @Published var pair: LanguagePair?
    @Published private(set) var needsDirection = false
    @Published var readingOrder: ImageReadingOrder = .standard
    @Published private(set) var readingOrderFallback = false
    // A region capture always starts in a single pane. The user's file/paste
    // preference remains independent even after comparing or editing a capture.
    enum ScreenPresentation { case overlay, compare, text }
    @Published var screenPresentation: ScreenPresentation?
    @Published var image: NSImage?
    @Published var error: String?
    @Published var editedTranslation: String?
    var translatedText: String { editedTranslation ?? ImageTextLayout.plainText(translation.translated) }
    var displayedText: String { editedTranslation ?? ImageTextLayout.plainText(translation.displayedBlocks) }
    @Published private(set) var recognizing = false
    @Published private(set) var opening = false
    private let history: HistoryModel?
    private var subscriptions = Set<AnyCancellable>()
    private var archivedRevision: Int?
    private var archiving: Task<Void, Never>?
    var hasResult: Bool { image != nil }
    private var active = false
    private var pendingImport = false
    private var selectedGeneration: Int?
    private var revision = 0
    private var job: Task<Void, Never>?
    private let ocr = HybridOCR()
    private var pixels: CGImage?
    private var palette: OverlayPalette?
    private var modelURL: URL?
    private var translationModel: TranslationModel = .index9B
    private let beforePreparing: @MainActor () async -> Void
    private var closing: Task<Void, Never>?
    init(packages: PackageDownloadCoordinator, history: HistoryModel? = nil, backend: any TranslationBackend = RoutedTranslationBackend(), router: PlanRouter? = nil, beforePreparing: @escaping @MainActor () async -> Void = {}) {
        self.router = router ?? ChatAccount.shared.router
        self.packages = packages; self.beforePreparing = beforePreparing; self.history = history
        translation = ImageTranslationSession(backend: backend)
        translation.$complete.filter { $0 }.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.archiveResultIfNeeded() }
        }.store(in: &subscriptions)
    }
    func open(modelURL: URL?) async {
        let retained = archivedRevision == revision
        revision += 1; if retained { archivedRevision = revision }; let id = revision
        if let closing { await closing.value }
        guard revision == id, !Task.isCancelled else { return }
        active = true; self.modelURL = modelURL; translationModel = packages.selectedTranslation
        // Merely switching tabs must not unload or prepare multi-gigabyte models.
        error = nil
        if pendingImport { recognize() }
    }
    static let maximumPixelSize = 3072
    func importData(_ data: Data) {
        do {
            guard data.count <= 50*1024*1024,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: Self.maximumPixelSize] as CFDictionary) else { throw CameraError.image }
            importPixels(cg)
        } catch { self.error = error.localizedDescription }
    }
    /// ScreenCaptureKit already provides a correctly oriented, bounded image.
    /// Keep it in memory without a PNG encode/decode cycle on the main actor.
    func importPixels(_ cg: CGImage, screenCapture: Bool = false) {
        // A paste/Services import can arrive before the first model is ready.
        // Never pair the previous translation with the newly selected pixels.
        archiveResultIfNeeded()
        editedTranslation = nil
        translation.clearScene()
        translatedSnapshot = nil
        screenPresentation = screenCapture ? .overlay : nil
        palette = OverlayPalette(cg)
        pixels = cg; image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        selectedGeneration = router.generation
        pendingImport = true
        recognize()
    }
    func recognize(forceSource: SpeechLanguage? = nil) {
        guard let pixels, active, !opening else { return }
        let router = self.router, request = router.generation
        let online = router.enabled
        pendingImport = false
        guard !online || selectedGeneration == request else { return }
        revision += 1; let id = revision
        job?.cancel(); editedTranslation = nil; translatedSnapshot = nil; translation.clearScene(); recognizing = true; error = nil; readingOrderFallback = false
        needsDirection = false
        let primary = detectsForPrimary ? primaryLanguage : nil
        let pair = primary == nil ? self.pair : nil
        let source = forceSource ?? pair?.first ?? pickerSelection?.runtimeSource ?? self.source, order = readingOrder
        let automatic = primary != nil || automaticSource || (pair != nil && forceSource == nil)
        let initialTarget = primary ?? pair?.other(than: source) ?? pickerSelection?.runtimeTarget ?? target
        job = Task {
            var target = initialTarget
            defer { if revision == id { recognizing = false; opening = false; job = nil } }
            do {
                if online {
                    let start = ProcessInfo.processInfo.systemUptime
                    let bytes = try await ChatImages.jpeg(pixels)
                    try Task.checkCancellation()
                    guard active, revision == id, request == router.generation else { return }
                    let payload: PlanInput
                    if automatic, let pair { payload = .pairedJPEG(bytes, pair) }
                    else { payload = .jpeg(bytes) }
                    let answer = try await router.run(payload, source: automatic ? nil : source, target: target)
                    try Task.checkCancellation()
                    guard active, revision == id, request == router.generation else { return }
                    if let answer {
                        if let pair {
                            guard let other = pair.other(than: answer.language) else { throw PipelineError.textNeedsLanguage }
                            target = other
                        }
                        self.source = answer.language
                        self.target = target
                        translation.acceptPlanImage(answer, target: target, seconds: ProcessInfo.processInfo.systemUptime - start)
                        return
                    }
                }
                let result = try await ocr.recognize(pixels, source: automatic ? nil : source, forceOpen: false, modelURL: automatic ? nil : packages.ocr(source)?.installedURL, mergeParagraphs: true, readingOrder: order)
                try Task.checkCancellation()
                guard active, revision == id else { return }
                guard !result.blocks.isEmpty else { throw CameraError.noText }
                readingOrderFallback = result.appliedReadingOrder != order
                let detected: SpeechLanguage
                if automatic {
                    guard let language = ImageTextLayout.language(in: result.blocks, pair: pair) else {
                        throw PipelineError.textNeedsLanguage
                    }
                    detected = language
                } else { detected = source }
                if let pair {
                    guard let other = pair.other(than: detected) else { throw PipelineError.textNeedsLanguage }
                    target = other
                }
                self.source = detected
                self.target = target
                if packages.routesByPair {
                    translationModel = packages.modelForPair(source: detected, target: target)
                    modelURL = packages.readyURL(for: translationModel, source: detected, target: target)
                    guard modelURL != nil else { throw ImagePreparationError.missingModel }
                }
                guard translationModel.supports(source: detected, target: target) else { throw PipelineError.modelLanguageUnavailable }
                if translation.ready && translation.model != translationModel {
                    await translation.close()
                    try Task.checkCancellation()
                    guard active, revision == id else { return }
                }
                if !translation.ready {
                    guard let modelURL else { throw ImagePreparationError.missingModel }
                    opening = true
                    await beforePreparing()
                    try Task.checkCancellation()
                    guard active, revision == id else { return }
                    await translation.prepare(modelURL, model: translationModel)
                    try Task.checkCancellation()
                    guard active, revision == id else { return }
                    opening = false
                    if pendingImport {
                        // The newest image owns recognition after the shared load.
                        recognize()
                        return
                    }
                    guard translation.ready else { throw ImagePreparationError.failed(translation.error) }
                }
                translation.showsTranslationPartials = MacTranslationOptions.chunksEnabled()
                translation.usesDocumentContext = MacTranslationOptions.glossaryEnabled() && translationModel == .index9B && detected == .russian && target == .english
                translation.submit(result.blocks, source: detected, target: target,
                                   recognitionSeconds: result.processingSeconds, contextualCaptions: order == .standard)
            } catch PipelineError.textNeedsLanguage where pair != nil {
                if revision == id { needsDirection = true }
            } catch is CancellationError {} catch { if revision == id { self.error = error.localizedDescription } }
        }
    }
    /// The Image tab can remain visible after OCR has finished. Give the
    /// compact text/voice translator the engine budget without discarding the
    /// scene, its edited text, history, picker or PNG. The next image request
    /// will prepare its own backend again using the ordinary path.
    var canYieldToQuickTranslation: Bool {
        active && closing == nil && !pendingImport && job == nil && !recognizing && !opening && !translation.working
    }

    func yieldIdleTranslationToQuick() async -> Bool {
        guard canYieldToQuickTranslation, !Task.isCancelled else { return false }
        if translation.ready { await translation.close(preservingResult: true) }
        return !Task.isCancelled && canYieldToQuickTranslation && !translation.ready
    }

    func close() async {
        if let closing { await closing.value; return }
        archiveResultIfNeeded()
        let retained = archivedRevision == revision
        active = false; revision += 1; if retained { archivedRevision = revision }; job?.cancel()
        let previous = job
        let task = Task {
            await translation.close(preservingResult: true); await previous?.value; await ocr.unload(); await archiving?.value
            recognizing = false; opening = false; job = nil
            closing = nil
        }
        closing = task; await task.value
    }
    func cancelTranslation() async {
        await close()
        await open(modelURL: modelURL)
    }
    func clear() async {
        needsDirection = false
        await close()
        pendingImport = false
        translatedSnapshot = nil
        screenPresentation = nil
        image = nil; pixels = nil; palette = nil; editedTranslation = nil; translation.clearScene(); archivedRevision = nil; error = nil; readingOrderFallback = false
        await open(modelURL: modelURL)
    }
    private func archiveResultIfNeeded() {
        guard let history, pixels != nil, translation.complete, archivedRevision != revision else { return }
        let id = revision, blocks = translation.translated, source = source, target = target
        archivedRevision = id
        let recording = history.imageArchiveOptions
        guard recording.text || recording.image else { return }
        // Freeze the rendered scene before a tab/image change, but avoid any raster
        // or PNG encoding when only text (or no history at all) is wanted.
        let snapshot = recording.image ? renderedBitmap()?.cgImage : nil
        archiving = Task {
            do { try await history.saveRenderedImage(snapshot, blocks: blocks, source: source, target: target) }
            catch { if revision == id { self.error = error.localizedDescription } }
        }
    }
    var imageEditWarning: String? {
        guard editedTranslation != nil, overlayBlocks == nil else { return nil }
        return L10n.text("Число абзацев изменилось. На изображении показан перевод до правки.")
    }

    // Freeze the exact PNG before running a modal dialog. Automatic history
    // snapshots use a separate background encoder and never present a dialog.
    func exportPNG(confirmOriginal: (String) -> Bool) -> Data? {
        guard pixels != nil, translation.complete else { return nil }
        guard let data = renderedBitmap()?.representation(using: .png, properties: [:]) else { error = CameraError.image.localizedDescription; return nil }
        if let warning = imageEditWarning, !confirmOriginal(warning) { return nil }
        return data
    }
    private func exportPNG(action: String) -> Data? {
        exportPNG { warning in
            let alert = NSAlert()
            alert.messageText = L10n.text("Изображение с переводом")
            alert.informativeText = warning
            alert.addButton(withTitle: L10n.text("Отмена"))
            alert.addButton(withTitle: action)
            return alert.runModal() == .alertSecondButtonReturn
        }
    }
    func usesImageClipboard(fileOverlay: Bool) -> Bool {
        screenPresentation.map { $0 != .text } ?? fileOverlay
    }

    @discardableResult
    func copyResult(fileOverlay: Bool, to board: NSPasteboard = .general,
                    confirmOriginal: ((String) -> Bool)? = nil) -> Bool {
        guard !opening, !recognizing, !translation.working, translation.complete else { return false }
        if !usesImageClipboard(fileOverlay: fileOverlay) {
            let text = translatedText
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            board.clearContents()
            return board.setString(text, forType: .string)
        }
        let data: Data?
        if let confirmOriginal { data = exportPNG(confirmOriginal: confirmOriginal) }
        else { data = exportPNG(action: L10n.text("Скопировать изображение")) }
        guard let data else { return false }
        // Only replace clipboard contents after rendering and any confirmation.
        let item = NSPasteboardItem()
        guard item.setData(data, forType: .png) else { error = CameraError.image.localizedDescription; return false }
        board.clearContents()
        guard board.writeObjects([item]) else {
            error = L10n.text("Не удалось скопировать изображение.")
            return false
        }
        return true
    }
    func save() {
        guard let data = exportPNG(action: L10n.text("Сохранить перевод…")) else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = imageExportName()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { self.error = error.localizedDescription }
    }
    private func imageExportName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return formatter.string(from: Date()) + ".png"
    }
    var overlayBlocks: [TranslatedImageBlock]? {
        ImageTextLayout.applyingEdits(editedTranslation, to: translation.displayedBlocks)
    }

    private struct TranslatedSnapshot {
        let pixels: ObjectIdentifier
        let blocks: [TranslatedImageBlock]
        let image: NSImage

        func matches(_ source: CGImage, _ result: [TranslatedImageBlock]) -> Bool {
            pixels == ObjectIdentifier(source) && blocks.count == result.count &&
                zip(blocks, result).allSatisfy { a, b in
                    a.box == b.box && a.original == b.original && a.translation == b.translation
                }
        }
    }
    private var translatedSnapshot: TranslatedSnapshot?

    /// Cache one immutable scene, not a raster at the current display scale.
    /// The preview and PNG use identical layout, including local edits.
    func translatedImage() -> NSImage? {
        guard let pixels else { translatedSnapshot = nil; return nil }
        let blocks = overlayBlocks ?? translation.displayedBlocks
        guard !blocks.isEmpty else { translatedSnapshot = nil; return image }
        if let translatedSnapshot, translatedSnapshot.matches(pixels, blocks) { return translatedSnapshot.image }
        let size = NSSize(width: pixels.width, height: pixels.height)
        let plan = MacOverlayRenderPlan(size: size, blocks: blocks, palette: palette)
        let result = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: rect.width / size.width, y: rect.height / size.height)
            context.draw(pixels, in: CGRect(origin: .zero, size: size))
            plan.draw(in: context)
            return true
        }
        // Never reuse a raster generated at another display/zoom scale for export.
        result.cacheMode = .never
        translatedSnapshot = TranslatedSnapshot(pixels: ObjectIdentifier(pixels), blocks: blocks, image: result)
        return result
    }

    private func renderedBitmap() -> NSBitmapImageRep? {
        // A drawing-handler NSImage can pick the display's backing scale.
        // Render at the imported pixel size even when the preview is on Retina.
        guard translation.complete, let pixels, let result = translatedImage(),
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                  pixelsWide: pixels.width, pixelsHigh: pixels.height, bitsPerSample: 8,
                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                  bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        result.draw(in: CGRect(origin: .zero, size: bitmap.size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }
}

private enum ImagePreparationError: LocalizedError {
    case missingModel, failed(String?)
    var errorDescription: String? {
        switch self {
        case .missingModel: L10n.text("Сначала скачайте модель перевода в разделе «Модели».")
        case .failed(let message): message ?? L10n.text("Не удалось подготовить перевод.")
        }
    }
}

/// Layout and sample the background once per unchanged scene, independent of zoom.
struct MacOverlayRenderPlan {
    private struct Entry {
        let box: CGRect
        let fill: CGColor
        let label: MacOverlayLabel
    }
    private let entries: [Entry]

    init(size: CGSize, blocks: [TranslatedImageBlock], palette: OverlayPalette?) {
        entries = blocks.compactMap { block in
            let b = block.box
            let box = CGRect(x: b.x * size.width, y: (1 - b.y - b.height) * size.height,
                             width: b.width * size.width, height: b.height * size.height)
            let colors = palette?.colors(for: b) ?? (.black, .white)
            guard let label = MacOverlayLabel.fit(block.translation, in: box, color: colors.1) else { return nil }
            return Entry(box: box.integral, fill: colors.0.cgColor, label: label)
        }
    }

    func draw(in context: CGContext) {
        // Cover fractional OCR edges, including antialiasing fringes.
        for entry in entries {
            context.setFillColor(entry.fill)
            context.fill(entry.box)
        }
        // A later overlapping mask must not erase the preceding text.
        for entry in entries { entry.label.draw(in: context) }
    }
}

/// Core Text lays out and draws the very same lines in image coordinates, at every
/// preview/export scale. NSString.boundingRect and draw(with:) used different wraps.
struct MacOverlayLabel {
    let frame: CTFrame
    let size: CGFloat
    let ink: CGRect
    let area: CGRect

    static func fit(_ raw: String, in box: CGRect, color: NSColor) -> MacOverlayLabel? {
        let text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty, box.width > 0, box.height > 0 else { return nil }
        let inset = min(3, min(box.width, box.height) * 0.035)
        let area = box.insetBy(dx: inset, dy: inset)
        let path = CGPath(rect: CGRect(origin: .zero, size: area.size), transform: nil)
        let length = text.utf16.count
        func layout(_ pt: CGFloat) -> MacOverlayLabel? {
            let string = NSAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: pt, weight: .medium),
                .foregroundColor: color
            ])
            let setter = CTFramesetterCreateWithAttributedString(string)
            let frame = CTFramesetterCreateFrame(setter, CFRange(), path, nil)
            guard CTFrameGetVisibleStringRange(frame).length == length else { return nil }
            let lines = CTFrameGetLines(frame) as! [CTLine]
            guard !lines.isEmpty else { return nil }
            var origins = [CGPoint](repeating: .zero, count: lines.count)
            CTFrameGetLineOrigins(frame, CFRange(), &origins)
            var ink = CGRect.null
            for (line, point) in zip(lines, origins) {
                let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                ink = ink.union(bounds.offsetBy(dx: point.x, dy: point.y))
            }
            guard !ink.isNull, ink.width <= area.width, ink.height <= area.height else { return nil }
            return MacOverlayLabel(frame: frame, size: pt, ink: ink, area: area)
        }
        var best: MacOverlayLabel?
        var low: CGFloat = 0, high = min(180, area.height)
        for _ in 0..<13 {
            let pt = (low + high) / 2
            if let candidate = layout(pt) { best = candidate; low = pt }
            else { high = pt }
            if best != nil && high - low < 0.12 { break }
        }
        return best
    }

    func draw(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = .identity
        let dx = max(-ink.minX, min(0, area.width - ink.maxX))
        context.translateBy(x: area.minX + dx, y: area.midY - ink.midY)
        CTFrameDraw(frame, context)
    }
}

/// A few corner pixels can land on glyphs. Estimate the dominant background over
/// the whole block and its edge before using a neutral backing for a photograph.
struct OverlayPalette: Sendable {
    private static let side = 384
    private let rgb: [UInt8]

    init?(_ source: CGImage) {
        let n = Self.side
        guard let context = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { return nil }
        context.interpolationQuality = .low
        context.draw(source, in: CGRect(x: 0, y: 0, width: n, height: n))
        rgb = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: n * n * 4))
    }

    func colors(for box: ImageTextBox) -> (NSColor, NSColor) {
        func sample(_ x: Double, _ y: Double) -> SIMD3<Double> {
            func index(_ value: Double) -> Int { min(Self.side - 1, max(0, Int(value * Double(Self.side)))) }
            let i = (index(y) * Self.side + index(x)) * 4
            return SIMD3(Double(rgb[i]), Double(rgb[i+1]), Double(rgb[i+2])) / 255
        }
        var samples = [SIMD3<Double>]()
        for row in 0...8 {
            for column in 0...12 {
                samples.append(sample(box.x + Double(column) / 12 * box.width,
                                      box.y + Double(row) / 8 * box.height))
            }
        }
        // A narrow exterior ring usually contains the undisturbed paper or bubble.
        let interiorCount = samples.count
        let margin = 1.5 / Double(Self.side)
        for i in 0...12 {
            let x = box.x + Double(i) / 12 * box.width, y = box.y + Double(i) / 12 * box.height
            samples.append(sample(x, box.y - margin))
            samples.append(sample(x, box.y + box.height + margin))
            samples.append(sample(box.x - margin, y))
            samples.append(sample(box.x + box.width + margin, y))
        }
        func background(_ values: ArraySlice<SIMD3<Double>>, agreement: Double) -> SIMD3<Double>? {
            func median(_ channel: Int) -> Double { values.map { $0[channel] }.sorted()[values.count / 2] }
            let center = SIMD3(median(0), median(1), median(2))
            let paper = values.filter {
                let delta = $0 - center
                return (delta * delta).sum() < 0.014
            }
            guard Double(paper.count) >= agreement * Double(values.count) else { return nil }
            return paper.reduce(SIMD3<Double>.zero, +) / Double(paper.count)
        }
        // Dense text can dominate the interior after downsampling.
        guard let mean = background(samples[interiorCount...], agreement: 0.8) ??
                background(samples[...], agreement: 0.5) else { return (NSColor(white: 0.09, alpha: 1), .white) }
        let fill = NSColor(deviceRed: mean.x, green: mean.y, blue: mean.z, alpha: 1)
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let luma = linear(mean.x) * 0.2126 + linear(mean.y) * 0.7152 + linear(mean.z) * 0.0722
        return (fill, luma > 0.179 ? .black : .white)
    }
}
/// Hit testing is in the image's own view, so both magnification and scrolling
/// leave the coordinates relative to the upright image, without letterboxing.
struct TranslatedImagePreview: View {
    let image: NSImage
    let blocks: [TranslatedImageBlock]
    @Binding var zoom: CGFloat
    var centered = false
    @State private var selected: Int?
    @State private var anchor = UnitPoint.center

    static func block(at point: CGPoint, size: CGSize, blocks: [TranslatedImageBlock]) -> Int? {
        guard size.width > 0, size.height > 0 else { return nil }
        let x = point.x / size.width, y = point.y / size.height
        return blocks.indices.filter { index in
            let b = blocks[index].box
            return x >= b.x && x <= b.x + b.width && y >= b.y && y <= b.y + b.height
        }.min { i, j in
            let a = blocks[i].box, b = blocks[j].box
            return a.width * a.height < b.width * b.height
        }
    }

    private func content(_ size: CGSize) -> some View {
        Image(nsImage: image).resizable()
            .frame(width: size.width, height: size.height)
            .accessibilityIdentifier("image.overlay")
            .accessibilityLabel(L10n.text("На изображении"))
            .accessibilityValue(ImageTextLayout.plainText(blocks))
            .help(L10n.text("Нажмите на перевод, чтобы прочитать его крупнее."))
            .onTapGesture { point in
                guard let index = Self.block(at: point, size: size, blocks: blocks) else { return }
                anchor = UnitPoint(x: point.x / size.width, y: point.y / size.height)
                selected = index
            }
            .popover(isPresented: Binding(get: { selected.map(blocks.indices.contains) == true },
                                          set: { if !$0 { selected = nil } }), attachmentAnchor: .point(anchor)) {
                if let selected, blocks.indices.contains(selected) {
                    let text = Text(blocks[selected].translation)
                        .font(.system(size: 20)).lineSpacing(4).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(18)
                    ViewThatFits(in: .vertical) {
                        text.fixedSize(horizontal: false, vertical: true)
                        ScrollView { text }
                    }.frame(width: 420).frame(maxHeight: 350)
                }
            }
    }

    var body: some View {
        GeometryReader { proxy in
            let fit = min(proxy.size.width / max(1, image.size.width), proxy.size.height / max(1, image.size.height))
            let size = CGSize(width: image.size.width * fit * zoom, height: image.size.height * fit * zoom)
            if zoom > 1 {
                ScrollView([.horizontal, .vertical]) {
                    content(size).frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .leading)
                }
            } else {
                content(size).frame(width: proxy.size.width, height: proxy.size.height, alignment: centered ? .center : .leading)
            }
        }
        .onChange(of: zoom) { _,_ in selected = nil }
        .onChange(of: blocks.map(\.translation)) { _,_ in selected = nil }
    }
}

struct CameraView: View {
    @ObservedObject private var router: PlanRouter
    @ObservedObject var app: AppModel
    @ObservedObject var model: CameraModel
    @ObservedObject var translation: ImageTranslationSession
    @AppStorage("showTechnicalInfo") private var showTechnicalInfo = false
    @AppStorage("macImageShowsOverlay") private var fileOverlay = false
    @State private var copiedResult: UUID?
    private var showOverlay: Bool { model.usesImageClipboard(fileOverlay: fileOverlay) }
    private var singleImage: Bool { model.screenPresentation == .overlay }
    private var canCopyResult: Bool {
        translation.complete && !model.recognizing && !model.opening && !translation.working &&
            (showOverlay || !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    @State private var splitRatio: CGFloat = 0.5
    @State private var zoom: CGFloat = 1
    @State private var dragStart: CGFloat?
    @FocusState private var editingTranslation: Bool
    let expandTranslation: () -> Void
    let openModels: (PackageShortcut) -> Void
    var close: () -> Void = {}
    private var translatedText: String { model.translatedText }
    init(app: AppModel, expandTranslation: @escaping () -> Void, openModels: @escaping (PackageShortcut) -> Void = { _ in }) {
        self.app = app; model = app.camera; router = app.camera.router; translation = app.camera.translation
        self.expandTranslation = expandTranslation; self.openModels = openModels
    }
    private func copyResult() {
        if model.copyResult(fileOverlay: fileOverlay) { copiedResult = UUID() }
    }

    private var copyResultButton: some View {
        let title = showOverlay ? L10n.text("Скопировать изображение") : L10n.text("Скопировать перевод")
        let symbol = showOverlay ? "photo.on.rectangle" : "doc.on.doc"
        return Button(action: copyResult) {
            Image(systemName: copiedResult == nil ? symbol : "checkmark")
                .frame(width: 28, height: 28)
        }
        .keyboardShortcut("c", modifiers: [.command, .shift])
        .disabled(!canCopyResult)
        .help(title + " (⇧⌘C)")
        .accessibilityLabel(title)
        .accessibilityValue(copiedResult == nil ? "" : L10n.text("Скопировано"))
        .accessibilityIdentifier(showOverlay ? "image.copyImage" : "image.copyTranslation")
        .task(id: copiedResult) {
            guard copiedResult != nil else { return }
            do { try await Task.sleep(for: .seconds(1.2)); copiedResult = nil }
            catch { }
        }
    }

    @ViewBuilder private var viewPicker: some View {
        if model.screenPresentation != nil {
            Picker(L10n.text("Вид перевода"), selection: Binding(
                get: { model.screenPresentation ?? .overlay },
                set: { model.screenPresentation = $0 }
            )) {
                Text(L10n.text("Перевод")).tag(CameraModel.ScreenPresentation.overlay)
                Text(L10n.text("Сравнить")).tag(CameraModel.ScreenPresentation.compare)
                Text(L10n.text("Текст")).tag(CameraModel.ScreenPresentation.text)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        } else {
            Picker(L10n.text("Вид перевода"), selection: $fileOverlay) {
                Text(L10n.text("Текст")).tag(false)
                Text(L10n.text("На изображении")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 250)
        }
    }

    func withClose(_ action: @escaping () -> Void) -> Self { var copy = self; copy.close = action; return copy }
    var body: some View {
        VStack(spacing: 10) {
            if router.enabled {
                Toggle(L10n.text("На основной язык") + " · " + TranslationLanguage.name(model.primaryLanguage.rawValue),
                       isOn: Binding(get: { model.toPrimary }, set: { model.setPrimaryMode($0, selection: app.languages) }))
                    .font(AppPlatform.settingsRowFont)
                    .help(L10n.text("ChatGPT определит языки на снимке и переведёт текст на основной язык."))
                    .accessibilityIdentifier("image.toPrimary")
                    .disabled(model.opening || model.recognizing || translation.working)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !model.detectsForPrimary {
                LanguagePairPicker(selection: $app.languages, mode: .camera, model: app.packages.selectedTranslation, app: app, packages: app.packages, compact: true, showsDetails: false, detectedSource: translation.complete ? model.source : nil, showsTwoWayToggle: false)
                    .disabled(model.opening || translation.working || model.recognizing)
            }
            HStack {
                Button(L10n.text("Открыть изображение…")) { openFile() }.macShortcut(.imageOpen)
                Button(L10n.text("Вставить изображение")) { paste() }.macShortcut(.imagePaste, enabled: !editingTranslation)
                Button { Task { await model.clear() } } label: { Image(systemName: "xmark") }.katCloseControl()
                    .accessibilityLabel(L10n.text("Очистить изображение")).help(L10n.text("Очистить изображение"))
                    .accessibilityIdentifier("image.clear").disabled(!model.hasResult || model.opening)
                    .katCancelShortcut()
                Spacer()
                HStack(spacing: 8) {
                    ExpandTextButton(enabled: !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, identifier: "image.translation.expand", iconSize: 28, action: expandTranslation)
                    copyResultButton
                    Button { model.save() } label: {
                        Image(systemName: "square.and.arrow.down").frame(width: 28, height: 28)
                    }.accessibilityLabel(L10n.text("Сохранить перевод…"))
                        .help(L10n.text("Сохранить перевод…"))
                        .accessibilityIdentifier("image.saveTranslation")
                        .disabled(!translation.complete)
                }.font(.system(size: 18))
            }.disabled(model.opening)
            HStack {
                if model.requiresNewSubmission {
                    Button(L10n.text("Перевести снимок через ChatGPT")) { model.submitCurrentImage(app.languages) }
                        .accessibilityIdentifier("image.submitOnline")
                        .disabled(model.opening || model.recognizing || translation.working)
                } else if model.detectsForPrimary {
                    Label((translation.complete ? TranslationLanguage.name(model.source.rawValue) : L10n.text("Авто")) +
                          " → " + TranslationLanguage.name((translation.complete ? model.target : model.primaryLanguage).rawValue), systemImage: "globe")
                        .foregroundStyle(.secondary).accessibilityIdentifier("image.detectedDirection")
                } else if !router.enabled {
                    Picker(L10n.text("Порядок чтения"), selection: $model.readingOrder) {
                        ForEach(ImageReadingOrder.allCases, id: \.self) { order in Text(order.title).tag(order) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("image.readingOrder")
                    .disabled(model.opening || model.recognizing || translation.working)
                }
                Spacer()
                if showOverlay && model.hasResult {
                    HStack(spacing: 10) {
                        Button { zoom = max(1, zoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                            .disabled(zoom == 1).help(L10n.text("Уменьшить изображение"))
                            .accessibilityLabel(L10n.text("Уменьшить изображение"))
                            .accessibilityIdentifier("image.overlay.zoomOut")
                        Button { zoom = 1 } label: { Text("\(Int((100 * zoom).rounded()))%").monospacedDigit() }
                            .help(L10n.text("Уместить изображение")).accessibilityIdentifier("image.overlay.fit")
                        Button { zoom = min(6, zoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                            .disabled(zoom == 6).help(L10n.text("Увеличить изображение"))
                            .accessibilityLabel(L10n.text("Увеличить изображение"))
                            .accessibilityIdentifier("image.overlay.zoom")
                    }.buttonStyle(.plain).foregroundStyle(KatTheme.accent).padding(.trailing, 10)
                }
                viewPicker
                    .accessibilityIdentifier("image.viewMode")
                    .onChange(of: showOverlay) { _, visible in
                        copiedResult = nil
                        if visible { editingTranslation = false }
                    }
                    .onChange(of: model.screenPresentation) { _, _ in
                        zoom = 1
                        dragStart = nil
                    }
            }
            if let warning = model.imageEditWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                    .accessibilityIdentifier("image.edits.unmapped")
            }
            if model.hasResult && model.readingOrderFallback {
                Text(L10n.text("Структура не подтверждена. Используется обычный порядок чтения."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if router.enabled { Text(router.access.title + " · " + (router.notice ?? "ChatGPT")).font(.caption).foregroundStyle(.secondary) }
            if model.needsDirection, let pair = model.pair {
                DirectionChoice(pair: pair) { language in model.recognize(forceSource: language) }
            }
            if model.editedTranslation == nil, !translation.review.isEmpty {
                Label(translation.review.map(\.message).joined(separator: " "), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.caption)
            }
            if let error = model.error ?? translation.error {
                if error == ImagePreparationError.missingModel.localizedDescription {
                    if app.packages.resolvedTranslation(source: model.source, target: model.target) == nil {
                        PairTranslationDownload(packages: app.packages, source: model.source, target: model.target) {
                            openModels(.translation)
                        }
                    } else {
                        PackageHintButton(text: error, shortcut: .translation, packages: app.packages, open: openModels)
                    }
                } else { Text(error).foregroundStyle(.orange).textSelection(.enabled) }
            }
            if model.opening || model.recognizing || translation.working {
                HStack {
                    if let progress = translation.progress { TranslationProgressPanel(progress: progress) }
                    else { ProgressView(model.opening ? L10n.text("Подготовить перевод") : model.recognizing ? L10n.text("Распознаю текст…") : L10n.text("Перевожу надписи…")); Spacer() }
                    Button(L10n.text("Отмена")) { Task { await model.cancelTranslation() } }
                        .accessibilityIdentifier("image.translation.cancel")
                }
                // Preparation and per-block progress share one height. The image must not
                // rescale when a partial resets or the detailed progress first appears.
                .frame(height: 86)
            }
            if showTechnicalInfo, let timing = translation.timing {
                TranslationTimingView(timing: timing, identifier: "image.timing")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            GeometryReader { geometry in
                let available = max(1, geometry.size.width - 16)
                let minimum = min(240 / available, 0.4)
                let ratio = min(1 - minimum, max(minimum, splitRatio))
                HStack(spacing: 0) {
                    if !singleImage {
                        Group {
                            if let image = model.image { Image(nsImage: image).resizable().scaledToFit().accessibilityIdentifier("image.original") }
                            else { ContentUnavailableView(L10n.text("Выберите изображение"), systemImage: "photo", description: Text(L10n.text("Откройте файл или вставьте изображение из буфера обмена."))) }
                        }.frame(width: available * ratio, height: geometry.size.height,
                                alignment: showOverlay ? .trailing : .center).clipped()
                        ZStack {
                            Color.white.opacity(0.04)
                            Rectangle().fill(.white.opacity(0.12)).frame(width: 1)
                            Capsule().fill(KatTheme.accent.opacity(0.7)).frame(width: 4, height: 38)
                        }.frame(width: 16, height: geometry.size.height).contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .onChanged { value in
                                    if dragStart == nil { dragStart = ratio }
                                    splitRatio = min(1 - minimum, max(minimum, (dragStart ?? ratio) + value.translation.width / available))
                                }.onEnded { _ in dragStart = nil })
                            .pointerStyle(.columnResize)
                            .accessibilityElement().accessibilityLabel(L10n.text("Размер областей изображения"))
                            .accessibilityValue("\(Int(ratio * 100))%")
                            .accessibilityIdentifier("image.divider")
                            .accessibilityAdjustableAction { direction in
                                splitRatio = min(1 - minimum, max(minimum, ratio + (direction == .increment ? 0.05 : -0.05)))
                            }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        if showOverlay, let preview = model.translatedImage() {
                            TranslatedImagePreview(image: preview, blocks: model.overlayBlocks ?? translation.displayedBlocks,
                                                   zoom: $zoom, centered: singleImage)
                                .contextMenu {
                                    Button(L10n.text("Скопировать изображение"), action: copyResult)
                                        .disabled(!canCopyResult)
                                }
                                .id(model.image.map(ObjectIdentifier.init))
                        } else {
                            TextEditor(text: Binding(get: { model.displayedText }, set: { model.editedTranslation = $0 }))
                                .focused($editingTranslation)
                                .font(AppPlatform.translationFont).lineSpacing(4)
                                .scrollContentBackground(.hidden).padding(12)
                                .accessibilityIdentifier("image.translation")
                                .disabled(model.opening || model.recognizing || translation.working || !translation.complete)
                                .overlay(alignment: .topLeading) {
                                    if !translation.complete && model.displayedText.isEmpty {
                                        Text(L10n.text("Здесь появится перевод")).font(AppPlatform.translationFont)
                                            .foregroundStyle(.secondary).padding(16).allowsHitTesting(false)
                                    }
                                }
                            if translation.complete, !model.opening, !model.recognizing, !translation.working,
                               !model.displayedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                PronunciationButton(text: model.displayedText, language: model.target)
                                    .padding(.horizontal, 12)
                            }
                        }
                    }.frame(width: singleImage ? geometry.size.width : available * (1 - ratio), height: geometry.size.height)
                }
            }

        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).tint(KatTheme.accent).katDesktopControls()
            .onChange(of: app.packages.resolvedTranslation(source: model.source, target: model.target)) { _, ready in
                guard ready != nil, !router.enabled,
                      model.error == ImagePreparationError.missingModel.localizedDescription else { return }
                Task { @MainActor in model.recognize() }
            }
            .onChange(of: model.image.map(ObjectIdentifier.init)) { _, image in
                zoom = 1
                copiedResult = nil
                if image != nil { app.integration.dismissScreenCaptureNotice() }
            }
            .onChange(of: model.readingOrder) { _,_ in model.recognize() }
            .onChange(of: app.languages) { _, value in
                guard !app.importingScreenImage else { return }
                model.configure(value)
                if !model.detectsForPrimary && !model.requiresNewSubmission { model.recognize() }
            }
    }
    private func openFile() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 50*1024*1024 else { throw CameraError.image }
            model.importData(try Data(contentsOf: url))
        } catch { model.error = error.localizedDescription }
    }
    private func paste() {
        do {
            if let data = try MacImagePasteboard.imageData(NSPasteboard.general) { model.importData(data) }
            else { model.error = L10n.text("В буфере обмена нет изображения.") }
        } catch { model.error = error.localizedDescription }
    }
}

/// A file copied in Finder also puts its icon on the pasteboard as TIFF; read the image file itself first.
enum MacImagePasteboard {
    static func imageData(_ board: NSPasteboard) throws -> Data? {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier]]
        if let url = (board.readObjects(forClasses: [NSURL.self], options: options) as? [URL])?.first {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 50 * 1024 * 1024 else { throw CameraError.image }
            return try Data(contentsOf: url)
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier),
                     NSPasteboard.PasteboardType(UTType.heic.identifier)] {
            if let data = board.data(forType: type) { return data }
        }
        return nil
    }
}
