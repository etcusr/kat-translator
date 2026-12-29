import SwiftUI
import AVFoundation
import PhotosUI
import Combine
import OfflineCore

/// Photos hands the picked image over as a file copy instead of one Data blob (audit 22.10, iOS C5).
final class PickedImageFile: Transferable, Sendable {
    let url: URL
    init(url: URL) { self.url = url }
    // Photos can discard a transferred result when its caller is cancelled before load returns.
    deinit { try? FileManager.default.removeItem(at: url) }
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("PickedImage-" + UUID().uuidString)
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedImageFile(url: copy)
        }
    }
}

struct CameraView: View, Equatable {
    /// The presenting view re-renders on every download progress tick, and the `close` closure made each new value
    /// look different, so the camera body ran again each time. All camera state comes from `app` (audit 22.10, iOS C6).
    nonisolated static func == (lhs: CameraView, rhs: CameraView) -> Bool { lhs.appID == rhs.appID }
    private let appID: ObjectIdentifier
    @ObservedObject var app: AppModel
    @ObservedObject var model: CameraModel
    @ObservedObject var translation: ImageTranslationSession
    /// Not observed: the coordinator republishes every download progress tick, which re-rendered the camera about
    /// 80 times a second during any download. Only the package state the camera shows is followed (audit 22.10, iOS C6).
    let packages: PackageDownloadCoordinator
    @ObservedObject private var account = ChatAccount.shared
    @ObservedObject private var access = ChatAccount.shared.router
    @AppStorage(TranslationTone.preferenceKey) private var translationTone = TranslationTone.natural
    @State private var packageState = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var returningFromCameraSettings = false
    @State private var backgroundClose: Task<Void, Never>?
    @State private var selectedPhoto: PhotosPickerItem?
    @StateObject private var importer = ImageImportSession()
    @State private var importError: String?
    @State private var share: SharedAudio?
    init(app: AppModel) { self.app = app; appID = ObjectIdentifier(app); model = app.camera; translation = app.camera.translation; packages = app.packages }
    var close: () -> Void = {}
    func withClose(_ action: @escaping () -> Void) -> CameraView { var copy = self; copy.close = action; return copy }
    @State private var zoom: CGFloat = 1
    @State private var frozenZoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var photoOffset: CGSize = .zero
    @GestureState private var dragging: CGSize = .zero
    @State private var showHistory = false
    @State private var showSettings = false
    @State private var settingsPage: SettingsPage = .ocr
    @State private var showText = false
    @ViewBuilder private func packageHint(_ text: String, _ shortcut: PackageShortcut) -> some View {
        if case .ocr = shortcut {
            PackageDownloadButton(packages: packages, shortcut: shortcut,
                                  title: L10n.text("Скачать распознавание текста"), id: "download.ocr")
        } else {
            PairTranslationDownload(packages: packages, source: model.source, target: model.target) {
                settingsPage = .translationModels
                showSettings = true
            }
        }
    }
    @ViewBuilder private func errorText(_ error: String) -> some View {
        if error == L10n.text("Сначала скачайте модель перевода в разделе «Модели».") { packageHint(error, .translation) }
        else if error == CameraError.modelNeeded.localizedDescription { packageHint(error, .ocr(model.source)) }
        else { Text(error).foregroundStyle(.orange).font(.caption) }
    }
    var body: some View {
        let _ = packageState
        GeometryReader { geometry in
            ZStack {
                Color.black.ignoresSafeArea()
                if typeSize.isAccessibilitySize {
                    accessibleCameraLayout(geometry.size)
                } else {
                    imageViewport(geometry.size)
                    if geometry.size.width > geometry.size.height {
                        HStack(spacing: 12) {
                            VStack(spacing: 8) {
                                landscapeHeader
                                accessSwitch
                                Spacer(minLength: 0)
                                landscapeFooter
                            }.frame(maxWidth: .infinity)
                            VStack(spacing: 20) {
                                Spacer(minLength: 0)
                                shutterButton
                                galleryButton
                                Spacer(minLength: 0)
                            }.frame(width: 88).padding(.vertical, 8)
                                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 20))
                        }.padding(.horizontal, 12).padding(.vertical, 8)
                    } else {
                        VStack(spacing: 0) { cameraHeader; Spacer(minLength: 0); cameraControls }
                    }
                }
                if model.opening || model.takingPhoto {
                    ProgressView(model.takingPhoto ? L10n.text("Снимаю…") : L10n.text("Подготавливаю модель…"))
                        .padding().background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
                }
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }.background(.black).preferredColorScheme(.dark).tint(KatTheme.accent)
        .onChange(of: model.screenID) { _, id in
            guard id != nil else { return }
            frozenZoom = 1; photoOffset = .zero
            showText = false; showSettings = false; showHistory = false
            importer.cancel(); importError = nil
        }
        .onChange(of: access.access) { _, _ in
            importer.cancel()
            // Re-prepare local OCR on returning offline. Never submit the previous capture.
            Task { await model.close(); if app.usingCamera { await app.openCamera() } }
        }
        .sheet(isPresented: $showHistory) { HistoryView(history: app.history) }
        .sheet(isPresented: $showSettings, onDismiss: { Task { await app.openCamera() } }) {
            SettingsView(model: app, initialPage: settingsPage)
        }
        .onOpenURL { url in
            if url.scheme == "kattranslator", url.host == "downloads" {
                settingsPage = .downloads; showSettings = true
            }
        }
        .sheet(isPresented: $showText) {
            NavigationStack {
                ScrollView {
                    let output = translation.translated.map(\.translation).joined(separator: "\n\n")
                    VStack(alignment: .leading, spacing: 12) {
                        if !output.isEmpty {
                            PronunciationButton(text: output, language: model.target)
                        }
                        Text(output).font(.body).frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled).accessibilityIdentifier("camera.translationText")
                    }.padding(20)
                }
                    .navigationTitle(L10n.text("Перевод снимка")).toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { model.clearTextResult(); showText = false } label: { Image(systemName: "xmark.circle.fill") }
                                .accessibilityLabel(L10n.text("Очистить перевод снимка")).disabled(translation.translated.isEmpty)
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            CopyTextButton(text: translation.translated.map(\.translation).joined(separator: "\n\n"), title: L10n.text("Скопировать перевод"))
                                .accessibilityIdentifier("camera.copyTranslation")
                        }
                        ToolbarItem(placement: .topBarTrailing) { Button(L10n.text("Готово")) { showText = false } }
                    }
            }
        }
        .onChange(of:app.languages) { _,pair in
            if let source = pair.runtimeSource, let target = pair.runtimeTarget {
                model.pair = pair.pair
                model.automaticSource = pair.automaticActive(in: .camera)
                if !model.automaticSource { model.source = source }
                model.target = target
                if packages.ocr(source) == nil { model.forceOpenOCR = false }
                Task { await model.changedOptions() }
            }
        }
        .onChange(of:model.forceOpenOCR) { _,_ in Task { await model.changedOptions() } }
        .onChange(of:model.readingOrder) { _,_ in
            guard model.frozen != nil else { return }
            Task { await model.changedOptions() }
        }
        // Each render subscribes anew and @Published replays its current value on subscription: drop it, or the
        // state change re-renders, resubscribes and replays forever (a 100% CPU loop seen on iPhone).
        .onReceive(packages.$selectedTranslation.dropFirst().removeDuplicates()) { _ in packageState &+= 1 }
        .onChange(of: packages.resolvedTranslation(source: model.source, target: model.target)) { _, ready in
            guard ready != nil, model.active, !access.enabled,
                  model.error == L10n.text("Сначала скачайте модель перевода в разделе «Модели».") else { return }
            Task { await model.changedOptions() }
        }
        .onReceive(packages.ocrRussian.$installedURL.dropFirst().map { (SpeechLanguage.russian, $0) }
            .merge(with: packages.ocrEnglish.$installedURL.dropFirst().map { (SpeechLanguage.english, $0) })) { language, url in
            packageState &+= 1
            // @Published emits before the stored URL changes; use the emitted language/value.
            if url != nil, language == model.source { Task { await model.changedOptions() } }
        }
        .onChange(of:selectedPhoto) { _,item in
            guard let item else { return }
            importError = nil
            let request = access.generation
            importer.start(load: { try await item.loadTransferable(type: PickedImageFile.self) },
                cleanup: { try? FileManager.default.removeItem(at: $0.url) },
                consume: { file in
                    guard request == access.generation else { return }
                    await model.importFile(file.url)
                })
        }
        .onChange(of: importer.busy) { _, busy in
            // Clear the selection after success or failure so picking the
            // same item again produces a new change.
            if !busy { selectedPhoto = nil }
        }
        .onChange(of: model.frozen) { _, _ in
            frozenZoom = 1
            photoOffset = .zero
        }
        .onChange(of:scenePhase) { _,phase in
            if phase == .background {
                importer.cancel()
                backgroundClose = Task { await app.closeCamera() }
            } else if phase == .active, model.isSharedScreen || returningFromCameraSettings {
                Task {
                    // A fast round trip may finish before the old session has released its model.
                    await backgroundClose?.value
                    guard scenePhase == .active else { return }
                    let retry = returningFromCameraSettings && model.frozen == nil
                    returningFromCameraSettings = false
                    guard !model.active, model.isSharedScreen || retry else { return }
                    await app.openCamera()
                }
            }
        }
        .onAppear { zoom = 1; model.capture.zoom(1) }
        .onDisappear { returningFromCameraSettings = false; importer.cancel(); clearShare() }
        .sheet(item:Binding(get:{share},set:{ if let value=$0 {share=value} else {clearShare()} })) { item in AudioShareSheet(item:item,done:clearShare) }
    }
    private func imageViewport(_ size: CGSize) -> some View {
        ZStack {
                    if let image = model.frozen {
                        ZStack {
                            Image(uiImage: image).resizable().scaledToFit()
                            if let overlay = model.overlay { Image(uiImage: overlay).resizable().scaledToFit() }
                        }
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(min(5, max(1, frozenZoom * pinch)))
                        .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                            .onEnded { frozenZoom = min(5, max(1, frozenZoom * $0.magnification)); if frozenZoom == 1 { photoOffset = .zero } })
                        .offset(x: photoOffset.width + dragging.width, y: photoOffset.height + dragging.height)
                        .simultaneousGesture(DragGesture().updating($dragging) { value, state, _ in if frozenZoom > 1 { state = value.translation } }
                            .onEnded { value in if frozenZoom > 1 { photoOffset.width += value.translation.width; photoOffset.height += value.translation.height } })
                        .onTapGesture(count: 2) { frozenZoom = frozenZoom > 1 ? 1 : 2; photoOffset = .zero }
                    } else {
                        CameraPreview(capture: model.capture, orientationChanged: model.orient)
                        if let overlay = model.overlay {
                            Image(uiImage: overlay).resizable().scaledToFill()
                                .frame(width: size.width, height: size.height).clipped().allowsHitTesting(false)
                        }
                    }
                }.clipped()
    }

    // Large accessibility text gets its own scrollable layout. The preview
    // and controls occupy separate regions rather than obscuring one another.
    private func accessibleCameraLayout(_ size: CGSize) -> some View {
        let width=max(1,size.width-32)
        let maximumHeight=max(180,min(360,size.height*0.42))
        // A wide screenshot shouldn't leave a large blank frame before the result actions.
        let previewHeight=model.frozen.map { image in
            max(100,min(maximumHeight,width*image.size.height/max(1,image.size.width)))
        } ?? maximumHeight
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 24)).frame(width: 44,height: 44) }
                    .accessibilityLabel(L10n.text("Закрыть камеру")).accessibilityIdentifier("camera.close")
                Spacer(minLength: 8)
                Button { showHistory = true } label: { Image(systemName: "clock").font(.system(size:24)).frame(width:44,height:44) }
                    .accessibilityLabel(L10n.text("История переводов")).accessibilityIdentifier("camera.history")
                Button { settingsPage = .ocr; showSettings = true } label: { Image(systemName:"slider.horizontal.3").font(.system(size:24)).frame(width:44,height:44) }
                    .accessibilityLabel(L10n.text("Настройки распознавания"))
            }.padding(.horizontal,14)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(model.isSharedScreen ? L10n.text("Снимок экрана") : L10n.text("Камера"))
                        .font(.headline).fixedSize(horizontal:false, vertical:true)
                    if model.frozen != nil || !model.cameraDenied {
                        imageViewport(CGSize(width:width,height:previewHeight))
                            .frame(height:previewHeight).clipped()
                    }
                    accessibleCameraActions
                    Divider()
                    accessSwitch.frame(maxWidth:.infinity)
                    LanguagePairPicker(selection:$app.languages,mode:.camera,model:packages.selectedTranslation,app:app,packages:packages,
                        compact:true,showsDetails:false,detectedSource:translation.complete ? model.source : nil,showsTwoWayToggle:false)
                        .disabled(importer.busy || model.opening || model.takingPhoto)
                }.padding(.horizontal,16).padding(.bottom,16)
            }.accessibilityIdentifier("camera.accessibleScroll")
        }
    }

    private func largeActionLabel(_ title: String, _ symbol: String) -> some View {
        HStack(spacing:12) {
            Image(systemName:symbol).font(.system(size:24)).frame(width:28).accessibilityHidden(true)
            Text(title).font(AppPlatform.settingsRowFont).multilineTextAlignment(.leading)
                .fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)
        }.padding(.vertical,8).frame(minHeight:44).contentShape(Rectangle())
    }

    private var accessibleCameraActions: some View {
        VStack(alignment:.leading,spacing:10) {
            if model.frozen == nil && !model.cameraDenied {
                Text(L10n.text("Коснитесь текста для фокуса")).font(.caption).fixedSize(horizontal:false,vertical:true)
                HStack(spacing:16) {
                    ForEach([CGFloat(1),2],id:\.self) { factor in
                        Button { zoom=factor; model.capture.zoom(factor) } label: {
                            Text("\(Int(factor))×").font(.body.weight(.semibold))
                                .frame(minWidth:44,minHeight:44)
                                .background(zoom == factor ? Color.white.opacity(0.25) : Color.clear,in:RoundedRectangle(cornerRadius:12))
                        }.accessibilityLabel(L10n.text("Увеличение \(Int(factor)) крат"))
                    }
                }
            }
            if model.frozen != nil {
                Button { showText = true } label: { largeActionLabel(L10n.text("Текст перевода"),"text.alignleft") }
                    .disabled(translation.translated.isEmpty)
                copyResult
                Button { Task { await model.savePicture() } } label: { largeActionLabel(L10n.text("Сохранить"),"square.and.arrow.down") }
                    .disabled(!model.canSave)
                Button {
                    Task { do { share = SharedAudio(url:try await model.sharePicture()) } catch { importError=error.localizedDescription } }
                } label: { largeActionLabel(L10n.text("Поделиться снимком"),"square.and.arrow.up") }.disabled(!model.canSave)
                Menu {
                    Picker(L10n.text("Порядок чтения"),selection:$model.readingOrder) {
                        ForEach(ImageReadingOrder.allCases,id:\.self) { order in Text(order.title).tag(order) }
                    }
                } label: { largeActionLabel(L10n.text("Порядок чтения"),"rectangle.split.2x1") }
                    .accessibilityLabel(L10n.text("Порядок чтения")).accessibilityIdentifier("camera.readingOrder")
                    .disabled(importer.busy || model.opening || model.recognizing || translation.working || model.takingPhoto)
            }
            if !importer.busy, let shortcut=model.statusShortcut { packageHint(model.status,shortcut) }
            else { Text(importer.busy ? L10n.text("Открываю изображение…") : model.status).font(.caption).fixedSize(horizontal:false,vertical:true) }
            if model.needsDirection, let pair=model.pair { DirectionChoice(pair:pair,choose:model.chooseDirection) }
            if let error=importError ?? importer.error ?? model.error ?? translation.error { errorText(error).fixedSize(horizontal:false,vertical:true) }
            if model.frozen != nil, let finding=translation.review.first {
                Label(finding.message,systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
            if model.frozen != nil && model.readingOrderFallback {
                Text(L10n.text("Структура не подтверждена. Используется обычный порядок чтения.")).font(.caption).fixedSize(horizontal:false,vertical:true)
            }
            if let message=model.message { Text(message).font(.caption).foregroundStyle(.green).fixedSize(horizontal:false,vertical:true) }
            galleryButton
            shutterButton
        }
    }

    @ViewBuilder private var accessSwitch: some View {
        if model.screenNeedsPermission {
            Button {
                Task { await model.translatePendingScreen(confirmed: true) }
            } label: {
                Label(L10n.text("Отправить снимок в ChatGPT"), systemImage: "arrow.up.circle")
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }.disabled(!model.active || model.opening || account.onlineBlocked)
                .accessibilityIdentifier("screen.approve")
        }
        VStack(spacing: 4) {
            ChatPlanSwitch()
            if app.offersTwoWay(app.languages, mode: .camera) || access.access == .online {
                AdditionalTranslationOptions(
                    activeTwoWay: app.offersTwoWay(app.languages, mode: .camera) && app.languages.twoWay,
                    activeTone: access.access == .online && translationTone != .natural ? translationTone : nil
                ) {
                    if app.offersTwoWay(app.languages, mode: .camera) {
                        Toggle(L10n.text("Перевод в обе стороны"), isOn: $app.languages.twoWay)
                            .font(AppPlatform.settingsRowFont)
                            .accessibilityIdentifier("language.twoWay")
                    }
                    if access.access == .online { TonePicker() }
                }
                .padding(.horizontal, 12)
            }
        }
            .frame(maxWidth: 360)
            .background(.black.opacity(0.70), in: RoundedRectangle(cornerRadius: 22))
            .disabled(importer.busy || model.opening || model.takingPhoto || (model.frozen != nil && (model.recognizing || translation.working)))
    }
    private var cameraHeader: some View {
        VStack(spacing: 4) {
            HStack {
                Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .accessibilityLabel(L10n.text("Закрыть камеру")).accessibilityIdentifier("camera.close")
                Spacer()
                Text(model.isSharedScreen ? L10n.text("Снимок экрана") : L10n.text("Камера")).font(.headline)
                Spacer()
                Button { showHistory = true } label: { Image(systemName: "clock").frame(width: 44, height: 44) }
                    .accessibilityLabel(L10n.text("История переводов")).accessibilityIdentifier("camera.history")
                Button { settingsPage = .ocr; showSettings = true } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                    .accessibilityLabel(L10n.text("Настройки распознавания"))
            }
            accessSwitch
            LanguagePairPicker(selection: $app.languages, mode: .camera, model: packages.selectedTranslation, app: app, packages: packages, compact: true, showsDetails: false, detectedSource: translation.complete ? model.source : nil, showsTwoWayToggle: false)
                .disabled(importer.busy || model.opening || model.takingPhoto)
        }.padding(.horizontal, 14).padding(.bottom, 10).background(.black.opacity(0.75))
    }
    private var cameraControls: some View {
        VStack(spacing: 8) {
            if model.frozen == nil && !model.cameraDenied {
                HStack(spacing: 16) {
                    Text(L10n.text("Коснитесь текста для фокуса")).font(.caption2)
                    Spacer()
                    ForEach([CGFloat(1), 2], id: \.self) { factor in
                        Button { zoom = factor; model.capture.zoom(factor) } label: {
                            Text("\(Int(factor))×").font(.subheadline.weight(.semibold)).frame(width: 44, height: 44)
                                .background(zoom == factor ? Color.white.opacity(0.25) : Color.clear, in: Circle())
                        }.accessibilityLabel(L10n.text("Увеличение \(Int(factor)) крат"))
                    }
                }
            } else if model.frozen != nil { Text(L10n.text("Разведите пальцы, чтобы увеличить снимок")).font(.caption2) }
            if !importer.busy, let shortcut = model.statusShortcut { packageHint(model.status, shortcut) }
            else { Text(importer.busy ? L10n.text("Открываю изображение…") : model.status).font(.caption).lineLimit(model.cameraDenied ? nil : 2).frame(maxWidth: .infinity, alignment: .leading) }
            if model.needsDirection, let pair = model.pair {
                DirectionChoice(pair: pair, choose: model.chooseDirection)
            }
            if let error = importError ?? importer.error ?? model.error ?? translation.error { errorText(error).lineLimit(3) }
            if model.frozen != nil, let finding = translation.review.first {
                Label(finding.message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.caption).lineLimit(2)
            }
            if model.frozen != nil && model.readingOrderFallback {
                Text(L10n.text("Структура не подтверждена. Используется обычный порядок чтения.")).font(.caption).lineLimit(2)
            }
            if let message = model.message { Text(message).foregroundStyle(.green).font(.caption).lineLimit(2) }
            captureControls
        }.padding(.horizontal, 20).padding(.vertical, 10).background(.black.opacity(0.8))
    }
    private var landscapeHeader: some View {
        HStack(spacing: 8) {
            Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44) }
                .accessibilityLabel(L10n.text("Закрыть камеру")).accessibilityIdentifier("camera.close")
            LanguagePairPicker(selection: $app.languages, mode: .camera, model: packages.selectedTranslation, app: app, packages: packages, compact: true, showsDetails: false, singleLine: true, detectedSource: translation.complete ? model.source : nil, showsTwoWayToggle: false)
                .disabled(importer.busy || model.opening || model.takingPhoto)
            Button { showHistory = true } label: { Image(systemName: "clock").frame(width: 44, height: 44) }
                    .accessibilityLabel(L10n.text("История переводов")).accessibilityIdentifier("camera.history")
                Button { settingsPage = .ocr; showSettings = true } label: { Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44) }
                .accessibilityLabel(L10n.text("Настройки распознавания"))
        }.padding(4).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 14))
    }
    private var landscapeFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                if model.cameraDenied { Text(model.status).font(.caption) }
                else if model.frozen == nil {
                    ForEach([CGFloat(1), 2], id: \.self) { factor in
                        Button { zoom = factor; model.capture.zoom(factor) } label: {
                            Text("\(Int(factor))×").font(.subheadline.weight(.semibold)).frame(width: 44, height: 44)
                                .background(zoom == factor ? Color.white.opacity(0.25) : Color.clear, in: Circle())
                        }.accessibilityLabel(L10n.text("Увеличение \(Int(factor)) крат"))
                    }
                    if !importer.busy, let shortcut = model.statusShortcut { packageHint(model.status, shortcut) }
                    else { Text(importer.busy ? L10n.text("Открываю изображение…") : model.status).font(.caption).lineLimit(2) }
                    Spacer(minLength: 0)
                } else { pictureActions; copyResult }
            }
            if model.needsDirection, let pair = model.pair {
                DirectionChoice(pair: pair, choose: model.chooseDirection)
            }
            if let error = importError ?? importer.error ?? model.error ?? translation.error { errorText(error).lineLimit(2) }
            if model.frozen != nil, let finding = translation.review.first {
                Label(finding.message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.caption).lineLimit(2)
            }
            if model.frozen != nil && model.readingOrderFallback {
                Text(L10n.text("Структура не подтверждена. Используется обычный порядок чтения.")).font(.caption).lineLimit(2)
            }
            if let message = model.message { Text(message).foregroundStyle(.green).font(.caption).lineLimit(1) }
        }.padding(8).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
    }
    private var pictureActions: some View {
        HStack {
                    Button { Task { await model.savePicture() } } label: { Label(L10n.text("Сохранить"), systemImage: "square.and.arrow.down") }.disabled(!model.canSave)
                    Spacer()
                    Button {
                        Task { do { share = SharedAudio(url: try await model.sharePicture()) } catch { importError = error.localizedDescription } }
                    } label: { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }.disabled(!model.canSave).accessibilityLabel(L10n.text("Поделиться снимком"))
                    Menu {
                        Picker(L10n.text("Порядок чтения"), selection: $model.readingOrder) {
                            ForEach(ImageReadingOrder.allCases, id: \.self) { order in Text(order.title).tag(order) }
                        }
                    } label: { Image(systemName: "rectangle.split.2x1").frame(width: 44, height: 44) }
                    .accessibilityLabel(L10n.text("Порядок чтения"))
                    .accessibilityIdentifier("camera.readingOrder")
                    .disabled(importer.busy || model.opening || model.recognizing || translation.working || model.takingPhoto)
                    Button { showText = true } label: { Image(systemName: "text.alignleft").frame(width: 44, height: 44) }
                        .disabled(translation.translated.isEmpty).accessibilityLabel(L10n.text("Текст перевода"))
                }
    }
    @ViewBuilder private var copyResult: some View {
        if translation.complete, model.frozen != nil {
            CopyTextButton(text: translation.translated.map(\.translation).joined(separator: "\n\n"),
                           title: L10n.text("Скопировать перевод"), showsTitle: typeSize.isAccessibilitySize)
                .accessibilityIdentifier("camera.copyResult")
                .disabled(importer.busy || model.opening || model.takingPhoto)
        }
    }

    private var galleryButton: some View {
        PhotosPicker(selection: $selectedPhoto, matching: .images, photoLibrary: .shared()) {
                    if typeSize.isAccessibilitySize { largeActionLabel(L10n.text("Галерея"),"photo") }
                    else { VStack { Image(systemName: "photo").font(.title2); Text(L10n.text("Галерея")).font(.caption) }.frame(width: 80, height: 72) }
                }.disabled(model.opening || model.takingPhoto || importer.busy || account.onlineBlocked || (!translation.ready && !access.enabled))
    }
    @ViewBuilder private var shutterButton: some View {
        if model.cameraDenied, model.frozen == nil {
            Button {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                returningFromCameraSettings = true
                UIApplication.shared.open(url) { opened in
                    if !opened { returningFromCameraSettings = false }
                }
            } label: {
                if typeSize.isAccessibilitySize { largeActionLabel(L10n.text("Настройки"),"gearshape") }
                else {
                    VStack {
                        Image(systemName: "gearshape").font(.title2)
                        Text(L10n.text("Настройки")).font(.caption)
                    }.frame(width: 80, height: 72)
                }
            }
            .disabled(importer.busy)
            .accessibilityLabel(L10n.text("Открыть настройки доступа…"))
            .accessibilityIdentifier("camera.permissionSettings")
        } else { captureButton }
    }
    private var captureButton: some View {
        Button {
                    Task {
                        if !model.active { await app.openCamera() }
                        else if model.frozen != nil { frozenZoom = 1; photoOffset = .zero; await model.resume() }
                        else { await model.takePicture() }
                    }
                } label: {
                    if typeSize.isAccessibilitySize {
                        largeActionLabel(!model.active ? L10n.text("Запустить") : model.frozen != nil ? L10n.text("Ещё фото") : L10n.text("Снять"), "camera.fill")
                    } else { VStack(spacing: 4) {
                        ZStack {
                            Circle().stroke(.white, lineWidth: 3).frame(width: 60, height: 60)
                            if model.frozen == nil && model.active { Circle().fill(.white).frame(width: 48, height: 48) }
                            else { Image(systemName: "camera.fill").font(.title2).foregroundStyle(.white) }
                        }
                        Text(!model.active ? L10n.text("Запустить") : model.frozen != nil ? L10n.text("Ещё фото") : L10n.text("Снять")).font(.caption.weight(.semibold))
                    } }
                }.disabled(model.opening || model.takingPhoto || importer.busy || (model.active && model.frozen == nil && (!model.canCapture || account.onlineBlocked)))
                    .accessibilityLabel(!model.active ? L10n.text("Запустить камеру") : model.frozen != nil ? L10n.text("Вернуться к камере") : L10n.text("Снять и перевести"))
                    .accessibilityIdentifier("camera.capture")
    }
    private var captureControls: some View {
        VStack(spacing: 8) {
            if model.frozen != nil { pictureActions }
            HStack {
                galleryButton
                Spacer()
                shutterButton
                Spacer()
                ZStack { copyResult }.frame(width: 80, height: 72)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
    private func clearShare() { if let share {try? FileManager.default.removeItem(at:share.url)};share=nil }
}
private final class PreviewView: UIView {
    var capture: CameraCapture?
    var orientationChanged: ((CameraFrameOrientation) -> Void)?
    private var lastOrientation: CameraFrameOrientation?
    override func layoutSubviews() { super.layoutSubviews(); updateOrientation() }
    override func didMoveToWindow() { super.didMoveToWindow(); updateOrientation() }
    func updateOrientation() {
        guard let interface = window?.windowScene?.interfaceOrientation else { return }
        let orientation: CameraFrameOrientation
        switch interface {
        case .portrait: orientation = .portrait
        case .portraitUpsideDown: orientation = .portraitUpsideDown
        case .landscapeLeft: orientation = .landscapeLeft
        case .landscapeRight: orientation = .landscapeRight
        default: return
        }
        if let connection = preview.connection, connection.isVideoRotationAngleSupported(orientation.degrees) {
            connection.videoRotationAngle = orientation.degrees
        }
        guard orientation != lastOrientation else { return }
        lastOrientation = orientation
        // Avoid publishing SwiftUI state from inside layout/updateUIView.
        DispatchQueue.main.async { [weak self] in self?.orientationChanged?(orientation) }
    }
    private let focusRing = CAShapeLayer()
    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focus(_:))))
        focusRing.strokeColor = UIColor.systemYellow.cgColor; focusRing.fillColor = UIColor.clear.cgColor; focusRing.lineWidth = 2
        layer.addSublayer(focusRing)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func focus(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        capture?.focus(at: preview.captureDevicePointConverted(fromLayerPoint: point))
        focusRing.path = UIBezierPath(roundedRect: CGRect(x: point.x-28, y: point.y-28, width: 56, height: 56), cornerRadius: 6).cgPath
        focusRing.opacity = 1
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0; fade.duration = 1.2
        focusRing.opacity = 0; focusRing.add(fade, forKey: "focus")
    }
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}
private struct CameraPreview: UIViewRepresentable {
    let capture: CameraCapture
    let orientationChanged: (CameraFrameOrientation) -> Void
    func makeUIView(context:Context) -> PreviewView {
        let view=PreviewView();view.capture = capture; view.preview.session=capture.session;view.preview.videoGravity = .resizeAspectFill
        view.orientationChanged = orientationChanged
        view.updateOrientation()
        return view
    }
    func updateUIView(_ view:PreviewView,context:Context) {
        view.orientationChanged = orientationChanged
        view.updateOrientation()
    }
}
