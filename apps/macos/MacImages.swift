import SwiftUI
import AppKit
import Combine
import ImageIO
import UniformTypeIdentifiers
import OfflineCore

@MainActor final class CameraModel: ObservableObject {
    let translation: ImageTranslationSession
    let packages: PackageDownloadCoordinator
    @Published var source: SpeechLanguage = .english
    @Published var target: SpeechLanguage = .russian
    @Published var automaticSource = false
    @Published var readingOrder: ImageReadingOrder = .standard
    @Published private(set) var readingOrderFallback = false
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
    init(packages: PackageDownloadCoordinator, history: HistoryModel? = nil, backend: any TranslationBackend = RoutedTranslationBackend(), beforePreparing: @escaping @MainActor () async -> Void = {}) {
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
    func importData(_ data: Data) {
        do {
            guard data.count <= 50*1024*1024,
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3072] as CFDictionary) else { throw CameraError.image }
            // A paste/Services import can arrive before the first model is ready.
            // Never pair the previous translation with the newly selected pixels.
            archiveResultIfNeeded()
            editedTranslation = nil
            translation.clearScene()
            palette = OverlayPalette(cg)
            pixels = cg; image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            selectedGeneration = ChatAccount.shared.router.generation
            pendingImport = true
            recognize()
        } catch { self.error = error.localizedDescription }
    }
    func recognize() {
        guard let pixels, active, !opening else { return }
        let router = ChatAccount.shared.router, request = ChatAccount.shared.router.generation
        let online = router.enabled
        pendingImport = false
        guard !online || selectedGeneration == request else { return }
        revision += 1; let id = revision
        job?.cancel(); editedTranslation = nil; translation.clearScene(); recognizing = true; error = nil; readingOrderFallback = false
        let source = source, target = target, automatic = automaticSource, order = readingOrder
        job = Task {
            defer { if revision == id { recognizing = false; opening = false; job = nil } }
            do {
                if online {
                    let start = ProcessInfo.processInfo.systemUptime
                    let bytes = try await ChatImages.jpeg(pixels)
                    try Task.checkCancellation()
                    guard active, revision == id, request == router.generation else { return }
                    let answer = try await router.run(.jpeg(bytes), source: automatic ? nil : source, target: target)
                    try Task.checkCancellation()
                    guard active, revision == id, request == router.generation else { return }
                    if let answer {
                        self.source = answer.language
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
                    guard let language = TextLanguageDetection.detect(result.blocks.map(\.text).joined(separator: "\n")) else { throw PipelineError.textNeedsLanguage }
                    detected = language; self.source = language
                } else { detected = source }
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
                translation.submit(result.blocks, source: detected, target: target, recognitionSeconds: result.processingSeconds)
            } catch is CancellationError {} catch { if revision == id { self.error = error.localizedDescription } }
        }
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
        await close()
        pendingImport = false
        image = nil; pixels = nil; palette = nil; editedTranslation = nil; translation.clearScene(); archivedRevision = nil; error = nil; readingOrderFallback = false
        await open(modelURL: modelURL)
    }
    private func archiveResultIfNeeded() {
        guard let history, translation.complete, archivedRevision != revision, let png = renderedPNG() else { return }
        let id = revision, blocks = translation.translated, source = source, target = target
        archivedRevision = id
        archiving = Task {
            do { try await history.saveImage(png, blocks: blocks, source: source, target: target) }
            catch { if revision == id { self.error = error.localizedDescription } }
        }
    }
    func save() {
        guard pixels != nil, translation.complete else { return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = imageExportName()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = renderedPNG() else { error = CameraError.image.localizedDescription; return }
        do { try data.write(to: url, options: .atomic) } catch { self.error = error.localizedDescription }
    }
    func shareImage() -> URL? {
        guard let data = renderedPNG() else { return nil }
        // Reuse the private export lifetime: receiving apps can read after the picker closes.
        let directory = TextShareExport.directory()
        let url = directory.appendingPathComponent(imageExportName())
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic); return url
        }
        catch { self.error = error.localizedDescription; return nil }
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

    /// The preview and PNG use the same immutable snapshot, including local edits.
    func translatedImage() -> NSImage? {
        guard let pixels else { return nil }
        let blocks = overlayBlocks ?? translation.displayedBlocks
        guard !blocks.isEmpty else { return image }
        let size = NSSize(width: pixels.width, height: pixels.height)
        let palette = palette
        return NSImage(size: size, flipped: false) { rect in
            NSImage(cgImage: pixels, size: size).draw(in: rect)
            for block in blocks where !block.translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let b = block.box
                let box = NSRect(x: b.x*size.width, y: (1-b.y-b.height)*size.height, width: b.width*size.width, height: b.height*size.height)
                guard box.width > 4, box.height > 4 else { continue }
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                NSBezierPath(rect: box).addClip()
                let colors = palette?.colors(for: b) ?? (.black, .white)
                colors.0.setFill()
                box.fill()
                let inset = min(9, max(1, min(box.width, box.height) * 0.06))
                let area = box.insetBy(dx: inset, dy: inset)
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byWordWrapping
                let label = block.translation as NSString
                let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
                let limit = NSSize(width: area.width, height: .greatestFiniteMagnitude)
                func attributes(_ pt: CGFloat) -> [NSAttributedString.Key: Any] {
                    [.font: NSFont.systemFont(ofSize: pt, weight: .medium), .foregroundColor: colors.1, .paragraphStyle: paragraph]
                }
                var lo: CGFloat = 3, hi = min(140, area.height * 0.76)
                while hi - lo > 0.5 {
                    let mid = (lo + hi) / 2
                    let r = label.boundingRect(with: limit, options: options, attributes: attributes(mid))
                    if ceil(r.height) <= area.height && ceil(r.width) <= area.width { lo = mid }
                    else { hi = mid }
                }
                let style = attributes(lo)
                let height = min(area.height, ceil(label.boundingRect(with: limit, options: options, attributes: style).height) + 1)
                let frame = NSRect(x: area.minX, y: area.midY - height / 2, width: area.width, height: height)
                label.draw(with: frame, options: options, attributes: style)
            }
            return true
        }
    }

    private func renderedPNG() -> Data? {
        guard translation.complete, let result = translatedImage(),
              let cg = result.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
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

/// One small RGB sample per import. Uniform margins keep the original background.
/// For photos and mixed backgrounds an opaque neutral backing hides the source.
private struct OverlayPalette: Sendable {
    private static let side = 192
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
        let left = box.x + 0.025 * box.width, right = box.x + 0.975 * box.width
        let top = box.y + 0.035 * box.height, bottom = box.y + 0.965 * box.height
        let corners = [sample(left,top), sample(right,top), sample(left,bottom), sample(right,bottom)]
        let mean = corners.reduce(SIMD3<Double>.zero, +) / 4
        for color in corners {
            let delta = color - mean
            if (delta * delta).sum() > 0.025 { return (NSColor(white: 0.065, alpha: 1), .white) }
        }
        let fill = NSColor(deviceRed: mean.x, green: mean.y, blue: mean.z, alpha: 1)
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let luma = linear(mean.x) * 0.2126 + linear(mean.y) * 0.7152 + linear(mean.z) * 0.0722
        return (fill, luma > 0.179 ? .black : .white)
    }
}

private struct TranslatedImagePreview: View {
    let image: NSImage
    let text: String
    @State private var enlarged = false

    private var content: some View {
        Image(nsImage: image).resizable().scaledToFit()
            .accessibilityIdentifier("image.overlay")
            .accessibilityLabel(L10n.text("На изображении"))
            .accessibilityValue(text)
    }

    var body: some View {
        GeometryReader { proxy in
            if enlarged {
                ScrollView([.horizontal, .vertical]) {
                    let fit = min(proxy.size.width / max(1, image.size.width), proxy.size.height / max(1, image.size.height))
                    let scale = max(1, fit * 2)
                    content.frame(width: image.size.width * scale, height: image.size.height * scale)
                        .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                }
            } else {
                content.frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            let title = enlarged ? L10n.text("Уместить изображение") : L10n.text("Увеличить изображение")
            Button { enlarged.toggle() } label: {
                Image(systemName: enlarged ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass")
                    .frame(width: 32, height: 32).background(.regularMaterial, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(title).help(title)
                .accessibilityIdentifier("image.overlay.zoom").padding(12)
        }
    }
}

struct CameraView: View {
    @ObservedObject private var router = ChatAccount.shared.router
    @ObservedObject var app: AppModel
    @ObservedObject var model: CameraModel
    @ObservedObject var translation: ImageTranslationSession
    @AppStorage("showTechnicalInfo") private var showTechnicalInfo = false
    @AppStorage("macImageShowsOverlay") private var showOverlay = false
    @State private var splitRatio: CGFloat = 0.5
    @State private var dragStart: CGFloat?
    @FocusState private var editingTranslation: Bool
    let expandTranslation: () -> Void
    let openModels: (PackageShortcut) -> Void
    var close: () -> Void = {}
    private var translatedText: String { model.translatedText }
    init(app: AppModel, expandTranslation: @escaping () -> Void, openModels: @escaping (PackageShortcut) -> Void = { _ in }) {
        self.app = app; model = app.camera; translation = app.camera.translation
        self.expandTranslation = expandTranslation; self.openModels = openModels
    }
    func withClose(_ action: @escaping () -> Void) -> Self { var copy = self; copy.close = action; return copy }
    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(L10n.text("Перевод изображения")).font(.title2)
                Spacer()
                Button { Task { await model.clear() } } label: { Image(systemName: "xmark") }.katCloseControl()
                    .accessibilityLabel(L10n.text("Очистить изображение")).help(L10n.text("Очистить изображение"))
                    .accessibilityIdentifier("image.clear").disabled(!model.hasResult || model.opening)
                    .katCancelShortcut()
            }
            LanguagePairPicker(selection: $app.languages, mode: .camera, model: app.packages.selectedTranslation, app: app, packages: app.packages, compact: true, showsDetails: false, detectedSource: translation.complete ? model.source : nil)
                .disabled(model.opening || translation.working || model.recognizing)
            HStack {
                Button(L10n.text("Открыть изображение…")) { openFile() }.macShortcut(.imageOpen)
                Button(L10n.text("Вставить изображение")) { paste() }.macShortcut(.imagePaste, enabled: !editingTranslation)
                Spacer()
                HStack(spacing: 8) {
                    ExpandTextButton(enabled: !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, identifier: "image.translation.expand", iconSize: 28, action: expandTranslation)
                    CopyTextButton(text: translatedText, title: L10n.text("Скопировать перевод"), iconSize: 28)
                        .help(L10n.text("Скопировать перевод"))
                        .accessibilityIdentifier("image.copyTranslation")
                    MacShareButton(prepareFile: { model.shareImage() }, title: L10n.text("Поделиться изображением"), iconSize: CGSize(width: 28, height: 28))
                        .help(L10n.text("Поделиться изображением"))
                        .accessibilityIdentifier("image.shareTranslation")
                        .disabled(!translation.complete)
                    Button { model.save() } label: {
                        Image(systemName: "square.and.arrow.down").frame(width: 28, height: 28)
                    }.accessibilityLabel(L10n.text("Сохранить перевод…"))
                        .help(L10n.text("Сохранить перевод…"))
                        .accessibilityIdentifier("image.saveTranslation")
                        .disabled(!translation.complete)
                }.font(.system(size: 18))
            }.disabled(model.opening)
            HStack {
                Picker(L10n.text("Порядок чтения"), selection: $model.readingOrder) {
                    ForEach(ImageReadingOrder.allCases, id: \.self) { order in Text(order.title).tag(order) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("image.readingOrder")
                .disabled(model.opening || model.recognizing || translation.working)
                Spacer()
                Picker(L10n.text("Вид перевода"), selection: $showOverlay) {
                    Text(L10n.text("Текст")).tag(false)
                    Text(L10n.text("На изображении")).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 250)
                .accessibilityIdentifier("image.viewMode")
                .onChange(of: showOverlay) { _, visible in
                    if visible { editingTranslation = false }
                }
            }
            if model.hasResult && model.readingOrderFallback {
                Text(L10n.text("Структура не подтверждена. Используется обычный порядок чтения."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if router.enabled { Text(router.access.title + " · " + (router.notice ?? "ChatGPT")).font(.caption).foregroundStyle(.secondary) }
            if let error = model.error ?? translation.error {
                if error == ImagePreparationError.missingModel.localizedDescription {
                    if app.packages.routesByPair,
                       app.packages.resolvedTranslation(source: model.source, target: model.target) == nil {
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
            GeometryReader { geometry in
                let available = max(1, geometry.size.width - 16)
                let minimum = min(240 / available, 0.4)
                let ratio = min(1 - minimum, max(minimum, splitRatio))
                HStack(spacing: 0) {
                    Group {
                        if let image = model.image { Image(nsImage: image).resizable().scaledToFit().accessibilityIdentifier("image.original") }
                        else { ContentUnavailableView(L10n.text("Выберите изображение"), systemImage: "photo", description: Text(L10n.text("Откройте файл или вставьте изображение из буфера обмена."))) }
                    }.frame(width: available * ratio, height: geometry.size.height).clipped()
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
                    VStack(alignment: .leading, spacing: 0) {
                        if showTechnicalInfo, let timing = translation.timing {
                            TranslationTimingView(timing: timing, identifier: "image.timing")
                                .padding(.horizontal, 12).padding(.top, 12)
                        }
                        if showOverlay, let preview = model.translatedImage() {
                            if model.overlayBlocks == nil {
                                Text(L10n.text("Число абзацев изменилось. На изображении показан перевод до правки."))
                                    .font(.caption).foregroundStyle(.secondary).padding(10)
                            }
                            TranslatedImagePreview(image: preview, text: ImageTextLayout.plainText(model.overlayBlocks ?? translation.displayedBlocks))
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
                        }
                    }.frame(width: available * (1 - ratio), height: geometry.size.height)
                }
            }

        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).tint(KatTheme.accent).katDesktopControls()
            .onChange(of: app.packages.resolvedTranslation(source: model.source, target: model.target)) { _, ready in
                guard ready != nil, app.packages.routesByPair, !router.enabled,
                      model.error == ImagePreparationError.missingModel.localizedDescription else { return }
                Task { @MainActor in model.recognize() }
            }
            .onChange(of: model.readingOrder) { _,_ in model.recognize() }
            .onChange(of: app.languages) { _, value in
                guard !app.importingScreenImage else { return }
                model.automaticSource = value.automaticActive(in: .camera)
                if !model.automaticSource { model.source = value.runtimeSource ?? .english }
                model.target = value.runtimeTarget ?? .russian
                model.recognize()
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
