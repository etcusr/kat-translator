import SwiftUI
import AppIntents
import PhotosUI
import UIKit
import OfflineCore

/// The signed document belongs to Kat. iOS presents the import sheet and the user
/// decides whether to add the shortcut. Opening the document cannot report installation.
private struct ShortcutInstallRow: View {
    let name: String
    let title: String
    let symbol: String?
    var detail: String? = nil
    var showAssignmentHint = false

    @State private var opening = false
    @State private var opened = false
    @State private var needsShare = false

    private var file: URL? { Bundle.main.url(forResource: name, withExtension: "shortcut") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    heading.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    addButton.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) { heading; addButton }
            }
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            if needsShare, let file {
                Text(L10n.text("В меню «Поделиться» выберите «Команды» и подтвердите добавление."))
                    .font(.subheadline)
                ShareLink(item: file) {
                    Label(L10n.text("Поделиться командой"), systemImage: "square.and.arrow.up")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("shortcut.share." + name)
            }
            if showAssignmentHint && opened && UIDevice.current.userInterfaceIdiom == .phone {
                Text(ShortcutHelp.assignment).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("shortcut.assignment")
            }
        }
        .padding(.vertical, 4)
    }

    private var heading: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol).font(.title2).foregroundStyle(.tint)
                    .frame(width: 34).accessibilityHidden(true)
            } else {
                Image("KatLaunch").resizable().scaledToFit()
                    .frame(width: 34, height: 34)
                    .background(.black, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(AppPlatform.settingsRowFont)
                Text(verbatim: name).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var addButton: some View {
        if let file {
            Button {
                guard !opening else { return }
                opening = true
                UIApplication.shared.open(file, options: [:]) { accepted in
                    opening = false
                    needsShare = !accepted
                    opened = accepted
                }
            } label: {
                Text(L10n.text("Добавить")).font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(.black)
            .buttonBorderShape(.capsule)
            .frame(minHeight: 44)
            .disabled(opening)
            .accessibilityLabel(L10n.text("Добавить") + " " + name)
            .accessibilityIdentifier("shortcut." + name)
        }
    }
}

struct ScreenShortcutSection: View {
    var body: some View {
        Section {
            if #available(iOS 18.4, *), SystemTranslationHelp.isIncluded {
                NavigationLink { SystemTranslationHelp() } label: {
                    SettingsCategoryLabel(title: L10n.text("Перевод выделенного текста"), symbol: "text.quote", color: .teal)
                }
                .accessibilityIdentifier("settings.systemTranslation")
            }
            NavigationLink { ScreenTranslationHelp() } label: {
                SettingsCategoryLabel(title: L10n.text("Перевод экрана"), symbol: "viewfinder", color: .blue)
            }.accessibilityIdentifier("settings.screenTranslation")
            NavigationLink { ShortcutHelp() } label: {
                SettingsCategoryLabel(title: UIDevice.current.userInterfaceIdiom == .phone
                    ? L10n.text("Кнопка действия и другие команды") : L10n.text("Быстрые команды"),
                    symbol: "bolt.circle.fill", color: .indigo)
            }.accessibilityIdentifier("settings.iosShortcuts")
        }
    }
}

/// ExtensionKit's public entry point is optional in local/test build profiles.
@available(iOS 18.4, *)
private struct SystemTranslationHelp: View {
    static var isIncluded: Bool {
        FileManager.default.fileExists(atPath: Bundle.main.bundleURL
            .appendingPathComponent("Extensions/KatTranslationProvider.appex").path)
    }
    @Environment(\.openURL) private var openURL
    @State private var couldNotOpen = false

    var body: some View {
        List {
            Section {
                Label(L10n.text("Выберите Kat переводчиком по умолчанию"), systemImage: "1.circle")
                Text(L10n.text("Настройки → Приложения → Приложения по умолчанию → Перевод → Kat translator."))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("systemTranslation.path")
                Button {
                    guard let url = URL(string: UIApplication.openDefaultApplicationsSettingsURLString) else {
                        couldNotOpen = true; return
                    }
                    openURL(url) { accepted in couldNotOpen = !accepted }
                } label: {
                    Label(L10n.text("Открыть приложения по умолчанию"), systemImage: "gearshape")
                }
                .accessibilityIdentifier("systemTranslation.openSettings")
                if couldNotOpen {
                    Text(L10n.text("Не удалось открыть настройки. Используйте путь выше."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Label(L10n.text("Выделите текст в другом приложении и нажмите «Перевести», если этот пункт доступен."), systemImage: "2.circle")
                Label(L10n.text("Чтобы заменить выделение, подтвердите действие в окне перевода."), systemImage: "3.circle")
            }
            Section {
                Text(L10n.text("Перевод выделения использует системные языковые пакеты Apple, отдельно от моделей Kat и ChatGPT. При необходимости окно предложит скачать языки."))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .accessibilityIdentifier("systemTranslation.localModels")
            }
        }
        .katSettingsList()
        .navigationTitle(L10n.text("Перевод выделенного текста"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A still image enters the same inbox as Kat-screen before the camera view opens.
private struct ScreenshotPicker: View {
    @State private var selection: PhotosPickerItem?
    @State private var failure: String?

    var body: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            Label(selection == nil ? L10n.text("Выбрать снимок без быстрой команды") :
                L10n.text("Открываю изображение…"), systemImage: "photo")
        }
        .accessibilityIdentifier("shortcut.pickScreenshot")
        .disabled(selection != nil)
        .task(id: selection) {
            guard let item = selection else { return }
            failure = nil
            defer { if selection == item { selection = nil } }
            do {
                guard let file = try await item.loadTransferable(type: PickedImageFile.self) else {
                    throw CameraError.image
                }
                try Task.checkCancellation()
                try await TranslationInbox.shared.receivePhoto(file)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                failure = (error as? IncomingFailure)?.errorDescription ??
                    L10n.text("Не удалось открыть изображение. Выберите другое фото.")
            }
        }
        if let failure { Text(failure).font(.footnote).foregroundStyle(.orange) }
    }
}

private struct ScreenTranslationHelp: View {
    var body: some View {
        List {
            Section {
                ShortcutInstallRow(name: "Kat-preview", title: L10n.text("Перевод экрана"), symbol: nil)
                ScreenshotPicker()
            }
            // Keep both ways to translate a screen before the long setup guide,
            // especially when accessibility text makes each instruction a page.
            Section {
                Text(L10n.text("Снимок переводится на устройстве через VoxNexus. Результат откроется поверх приложения."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Label(L10n.text("Нажмите «Добавить» и подтвердите добавление в «Командах»."), systemImage: "1.circle")
                if UIDevice.current.userInterfaceIdiom == .phone {
                    Label(ShortcutHelp.assignment, systemImage: "2.circle")
                    Label(L10n.text("Оставьте нужный экран открытым и удерживайте кнопку действия. Если iOS запросит доступ, проверьте снимок перед отправкой в Kat."), systemImage: "3.circle")
                }
                DisclosureGroup(L10n.text("Как поставить значок Kat")) {
                    Text(L10n.text("После добавления нажмите стрелку рядом с Kat-preview, затем «Выбрать значок» → «Приложения» → Kat translator."))
                        .font(.subheadline)
                    if let url = URL(string: "shortcuts://open-shortcut?name=Kat-preview") {
                        Link(L10n.text("Открыть Kat-preview в «Командах»"), destination: url)
                            .accessibilityIdentifier("shortcut.edit.Kat-preview")
                    }
                }
            }
        }.katSettingsList()
            .navigationTitle(L10n.text("Перевод экрана"))
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct ShortcutHelp: View {
    static var assignment: String {
        L10n.text("После добавления откройте «Настройки» iPhone → «Кнопка действия». Смахните до «Быстрой команды», нажмите кнопку под ней и выберите Kat-preview.")
    }

    var body: some View {
        List {
            Section {
                NavigationLink { ScreenTranslationHelp() } label: {
                    SettingsCategoryLabel(title: L10n.text("Перевод экрана"), symbol: "viewfinder", color: .blue)
                }.accessibilityIdentifier("settings.screenTranslation")
            }
            Section {
                Label(L10n.text("Открыть текст в Kat"), systemImage: "text.quote")
                Text(L10n.text("В «Командах» добавьте действие «Открыть текст в Kat» после действия, которое возвращает текст. Kat откроется с оригиналом; нажмите «Перевести»."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Label(L10n.text("Поменять языки Kat местами"), systemImage: "arrow.left.arrow.right")
                Text(L10n.text("Команда меняет направление как кнопка со стрелками. Если Kat занята, дождитесь завершения текущей работы и закрытия камеры."))
                    .font(.subheadline).foregroundStyle(.secondary)
                Label(L10n.text("Озвучить последний перевод Kat"), systemImage: "speaker.wave.2")
                Text(L10n.text("Команда воспроизводит последний готовый текстовый или голосовой перевод текущего сеанса, если голос уже установлен. Она не включает микрофон."))
                    .font(.subheadline).foregroundStyle(.secondary)
                ShortcutsLink()
                    .shortcutsLinkStyle(.darkOutline)
                    .accessibilityIdentifier("shortcut.openKatActions")
            }
            Section {
                ShortcutInstallRow(name: "Kat-screen", title: L10n.text("Перевести снимок экрана в Kat"),
                    symbol: "viewfinder",
                    detail: L10n.text("Снимок экрана → Перевести снимок экрана в Kat. Можно увеличить перевод или скопировать текст. Отправка снимка в ChatGPT требует подтверждения."))
                ShortcutInstallRow(name: "Kat-voice", title: L10n.text("Перевести голосовое сообщение в Kat"),
                    symbol: "waveform",
                    detail: L10n.text("Выберите «Поделиться» у аудиофайла и передайте его в Kat. Распознавание и перевод файла выполняются на устройстве."))
            }
        }
        .katSettingsList()
        .navigationTitle(L10n.text("Быстрые команды"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
