import SwiftUI
import OfflineCore

/// Where a "download … in Models" hint leads: the exact package the current pair is missing.
enum PackageShortcut: Hashable {
    case recognition(RecognitionPackageKind)
    /// Translation depends on the pair, the device and Auto, so this hint opens the translation card.
    case translation
    case voice(SpeechLanguage)
    case ocr(SpeechLanguage)
    static let translationCardID = cardID("translation")
    static func cardID(_ id: String) -> String { "models.card." + id }
}

extension PackageDownloadCoordinator {
    /// Every file of the shortcut's package, including installed ones (for progress).
    func files(for shortcut: PackageShortcut) -> [ModelDownloader] {
        switch shortcut {
        case .recognition(.tinyASR(let pack)):
            return RecognitionPackages.definitions.first { $0.id == pack.id }.map { recognition.parts($0) } ?? []
        case .recognition(.whisper): return [whisper]
        case .recognition(.omnilingual): return [omnilingual]
        case .recognition(.ultra):
            return RecognitionPackages.definitions.first { $0.id == RecognitionCatalog.ultraID }.map { recognition.parts($0) } ?? []
        case .recognition(.psy2Metal), .recognition(.psy2Split): return []
        case .translation: return []
        case .voice(let language): return language.hasVoice ? components(selectedVoice(language)) : []
        case .ocr(let language): return ocr(language).map { [$0] } ?? []
        }
    }
    func missingFiles(for shortcut: PackageShortcut) -> [ModelDownloader] {
        files(for: shortcut).filter { !downloadReady($0) }
    }
    /// Card anchor in ModelsView; nil for packages managed on their own screens (voices, OCR).
    func modelsCardID(for shortcut: PackageShortcut) -> String? {
        switch shortcut {
        case .recognition(.tinyASR(let pack)): return PackageShortcut.cardID(pack.id)
        case .recognition(.ultra): return PackageShortcut.cardID(RecognitionCatalog.ultraID)
        case .recognition(let kind):
            if let id = kind.localPsy2ID { return PackageShortcut.cardID(id) }
            return files(for: shortcut).first.map { PackageShortcut.cardID($0.model.id) }
        case .translation: return PackageShortcut.translationCardID
        case .voice, .ocr: return nil
        }
    }
    /// Received and total bytes while the package downloads, is checked or assembled; nil otherwise.
    func downloadProgress(for shortcut: PackageShortcut) -> (received: Int64, total: Int64)? {
        let items = files(for: shortcut)
        let active = items.contains { $0.isManaging || [.downloading, .checking].contains($0.state.phase) || installing.contains($0.model.id) }
            || (shortcut == .recognition(.ultra) && recognition.busyID == RecognitionCatalog.ultraID)
            || recognition.busyID.map { id in
                guard case .recognition(.tinyASR(let pack)) = shortcut else { return false }
                return pack.id == id
            } == true
        guard active, !items.isEmpty else { return nil }
        return (items.reduce(0) { $0 + ($1.installedURL != nil ? $1.model.byteCount : min($1.state.receivedBytes, $1.model.byteCount)) },
                items.reduce(0) { $0 + $1.model.byteCount })
    }
    /// Starts the same flow as the package's own Download button.
    func start(_ shortcut: PackageShortcut) {
        guard restored else { return }
        switch shortcut {
        case .recognition(.whisper): whisper.start(resuming: whisper.state.phase == .paused)
        case .recognition(.omnilingual): downloadVoice(omnilingual)
        case .recognition(.tinyASR(let pack)): recognition.start(ids: [pack.id])
        case .recognition(.ultra): recognition.start(ids: [RecognitionCatalog.ultraID])
        case .recognition(.psy2Metal), .recognition(.psy2Split): break
        case .translation: break
        case .voice(let language): if language.hasVoice { downloadVoice(selectedVoice(language)) }
        case .ocr(let language): if let item = ocr(language), item.installedURL == nil { item.start(resuming: item.state.phase == .paused) }
        }
    }
}

/// A "download … in Models" hint that acts instead of naming a screen: it starts the missing package
/// with the usual size/cellular consent and opens its card, or leads to the download already running.
struct PackageHintButton: View {
    let text: String
    let shortcut: PackageShortcut
    @ObservedObject var packages: PackageDownloadCoordinator
    /// Opens the package's card; without it the hint downloads in place and shows progress itself.
    var open: ((PackageShortcut) -> Void)? = nil
    @StateObject private var request = DownloadRequest()
    @ObservedObject private var consent = DownloadAccessSettings.shared
    @ObservedObject private var network = DownloadNetworkMonitor.shared
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        let missing = packages.missingFiles(for: shortcut)
        let progress = packages.downloadProgress(for: shortcut)
        let title = packages.files(for: shortcut).first?.model.title ?? text
        Button {
            if progress == nil, !missing.isEmpty {
                Task { await request.request(missing.map(\.downloadAccessItem)) { packages.start(shortcut); open?(shortcut) } }
            } else { open?(shortcut) }
        } label: {
            PackageHintLabel(text: text, progress: progress, opensCard: open != nil, downloadable: !missing.isEmpty, title: title)
        }
        .buttonStyle(.plain)
        .disabled(request.checking || !packages.restored || (open == nil && (progress != nil || missing.isEmpty)))
        .accessibilityIdentifier("hint.package")
        .task(id: automaticTrigger(missing)) {
            guard open != nil, case .recognition = shortcut else { return }
            await packages.startAutomaticallyRequired(missing, blocked: progress != nil || packages.recognition.busyID != nil) {
                packages.start(shortcut)
            }
        }
        .sheet(item: Binding(get: { request.prompt }, set: { if $0 == nil && request.prompt != nil { request.cancel() } }), onDismiss: request.didDismiss) { prompt in
            DownloadAccessPrompt(request: request, maximumBytes: prompt.maximumBytes)
        }
    }
    private func automaticTrigger(_ files: [ModelDownloader]) -> String {
        requiredDownloadTrigger(files, blocked: packages.recognition.busyID != nil || packages.downloadingAll || packages.cancellingBatch,
                                restored: packages.restored, consent: consent.automaticRequiredWiFi,
                                network: network.state, phase: scenePhase)
    }
}

/// Only transfer identity/state changes wake the task, not every byte update.
@MainActor private func requiredDownloadTrigger(_ files: [ModelDownloader], blocked: Bool, restored: Bool,
                                     consent: Bool, network: DownloadNetworkState, phase: ScenePhase) -> String {
    files.map { "\($0.model.id):\($0.state.phase.rawValue):\($0.state.generation):\($0.installedURL != nil)" }.joined(separator: "|")
        + "|\(blocked)|\(restored)|\(consent)|\(network)|\(phase)"
}

/// The hint's look, separate from its actions so every state can be rendered without a download.
struct PackageHintLabel: View {
    let text: String
    let progress: (received: Int64, total: Int64)?
    let opensCard: Bool
    let downloadable: Bool
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(text, systemImage: "info.circle").foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            if let progress {
                CatDownloadProgressView(value: Double(progress.received), total: Double(max(1, progress.total)), showsStory: true)
                Text(opensCard ? L10n.text("Показать загрузку") : L10n.text("Скачиваю: \(title)"))
                    .foregroundStyle(opensCard ? KatTheme.accent : Color.secondary)
            } else {
                Text(downloadable ? L10n.text("Скачать") : L10n.text("Открыть в «Моделях»"))
                    .fontWeight(.semibold).foregroundStyle(KatTheme.accent)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}

/// The action owns its progress and retry state, including assembly after the
/// last byte. The underlying downloaders survive screen and language changes.
struct InlineDownload: View {
    @ObservedObject var packages: PackageDownloadCoordinator
    let files: [ModelDownloader]
    let title: String
    let id: String
    let progressTitle: String
    var assembling = false
    var blocked = false
    var automaticRequired = true
    let start: () -> Void
    @State private var spaceError: String?
    @ObservedObject private var consent = DownloadAccessSettings.shared
    @ObservedObject private var network = DownloadNetworkMonitor.shared
    @Environment(\.scenePhase) private var scenePhase

    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize
    #endif

    var body: some View {
        let missing = files.filter { !packages.downloadReady($0) }
        let running = assembling || missing.contains {
            $0.isManaging || packages.installing.contains($0.model.id) || [.checking, .downloading].contains($0.state.phase)
        }
        let networkBytes = DownloadAccessItem.maximumDownloadBytes(missing.map(\.downloadAccessItem))
        let localBytes = missing.filter { $0.compactPack?.bundledURL != nil }.reduce(Int64(0)) { $0 + $1.model.byteCount }
        let bytes = networkBytes > 0 ? networkBytes : localBytes
        let detail = spaceError ?? (automaticRequired ? packages.errors["downloadSpace"] : nil) ?? missing.compactMap { $0.state.error ?? packages.errors[$0.model.id] }.first
        let failed = detail != nil || missing.contains { packages.downloadPackageFailed($0) }
        VStack(alignment: .leading, spacing: 6) {
            if running {
                let total = files.reduce(Int64(0)) { $0 + $1.model.byteCount }
                let done = files.reduce(Int64(0)) { value, item in
                    value + (item.installedURL == nil ? min(item.state.receivedBytes, item.model.byteCount) : item.model.byteCount)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(progressTitle).font(.subheadline)
                    ProgressView(value: Double(done), total: Double(max(1, total)))
                    Text(done < total ? L10n.bytes(done) + " / " + L10n.bytes(total) : L10n.text("Проверяю модели…"))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }.accessibilityElement(children: .combine).accessibilityIdentifier(id + ".progress")
            } else {
                if failed {
                    Text(detail ?? L10n.text("Загрузка не завершена. Проверьте подключение и продолжите скачивание."))
                        .font(.caption).foregroundStyle(.orange)
                }
                DownloadButton(items: missing) {
                    let needed = missing.map { DownloadRequirement(id: $0.model.id, bytes: $0.model.byteCount, installed: $0.installedURL != nil) }
                    guard packages.checkDownloadSpace(needed) else { spaceError = packages.errors["downloadSpace"]; return }
                    spaceError = nil
                    DownloadNotifications.$inlineSetup.withValue(true) { start() }
                } label: {
                    let symbol = failed ? "arrow.clockwise" : "arrow.down.circle"
                    #if os(iOS)
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title).font(.subheadline.weight(.semibold))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Image(systemName: symbol)
                                if bytes > 0 { Text(L10n.bytes(bytes)).monospacedDigit() }
                            }.font(.caption)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } else { inlineLabel(symbol: symbol, bytes: bytes) }
                    #else
                    inlineLabel(symbol: symbol, bytes: bytes)
                    #endif
                }.buttonStyle(.bordered)
                    #if os(iOS)
                    .buttonBorderShape(typeSize.isAccessibilitySize ? .roundedRectangle(radius: 16) : .automatic)
                    #endif
                    .disabled(!packages.restored || files.isEmpty || blocked)
                    .accessibilityIdentifier(id)
            }
        }.onChange(of: files.map { $0.model.id }) { _,_ in spaceError = nil }
            .task(id: requiredDownloadTrigger(files, blocked: blocked || assembling || !automaticRequired || packages.downloadingAll || packages.cancellingBatch,
                                              restored: packages.restored, consent: consent.automaticRequiredWiFi,
                                              network: network.state, phase: scenePhase)) {
                guard automaticRequired else { return }
                await packages.startAutomaticallyRequired(files, blocked: blocked || assembling, start: start)
            }
    }

    private func inlineLabel(symbol: String, bytes: Int64) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
            Text(title).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if bytes > 0 { Text(L10n.bytes(bytes)).font(.caption).monospacedDigit().fixedSize() }
        }.frame(maxWidth: .infinity, minHeight: 34)
    }
}

#if os(iOS)
struct PackageDownloadButton: View {
    @ObservedObject var packages: PackageDownloadCoordinator
    let shortcut: PackageShortcut
    let title: String
    let id: String
    var automaticRequired = true

    private var progressTitle: String {
        switch shortcut {
        case .voice(let language): L10n.text("Голос") + " · " + TranslationLanguage.name(language.rawValue)
        case .recognition: L10n.text("Распознавание речи")
        case .ocr: L10n.text("Распознавание текста")
        case .translation: L10n.text("Перевод")
        }
    }

    private var queued: Bool {
        guard case .recognition(let kind) = shortcut else { return false }
        switch kind {
        case .tinyASR, .ultra: return packages.recognition.busyID != nil
        default: return false
        }
    }
    var body: some View {
        let active = packages.downloadProgress(for: shortcut) != nil
        InlineDownload(packages: packages, files: packages.files(for: shortcut), title: title, id: id,
                       progressTitle: progressTitle, assembling: active, blocked: queued, automaticRequired: automaticRequired) {
            packages.start(shortcut)
        }
        if queued && !active {
            Text(L10n.text("Скачиваю выбранные пакеты…")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

#endif

struct PairTranslationDownload: View {
    @ObservedObject var packages: PackageDownloadCoordinator
    let source: SpeechLanguage
    let target: SpeechLanguage
    let configure: () -> Void
    var body: some View {
        let pair = LanguageSetup(primaryID: source.rawValue, targetIDs: [target.rawValue], recognition: false, speech: false)
        let selected = packages.modelForPair(source: source, target: target)
        let automatic = packages.autoTranslation
        let files = packages.translationFiles(selected)
        let accepted = packages.accepts(selected)
        VStack(alignment: .leading, spacing: 8) {
            if files.isEmpty || !pair.isValid || !selected.supports(source: source, target: target)
                || !accepted {
                Button(L10n.text("Выбрать языки"), action: configure).buttonStyle(.bordered)
            } else {
                if selected == .voxNexus { VoxNoticeView() }
                let name = selected.title
                let local = files.contains { $0.compactPack?.bundledURL != nil }
                let title = (local ? L10n.text("Продолжить скачивание") : L10n.text("Скачать")) + " " + name
                if selected == .index9B && !packages.strongDevice {
                    Text(ModelMemoryAdvice.approximateRAM(.index9B)).font(.caption).foregroundStyle(.secondary)
                }
                InlineDownload(packages: packages, files: files, title: title,
                               id: "download.translation", progressTitle: L10n.text("Загрузка модели перевода"), blocked: !accepted) {
                    packages.startPairTranslation(pair, selected: selected, automatic: automatic)
                }
            }
        }
    }
}
