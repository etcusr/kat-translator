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
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var opening = false
    @State private var needsShare = false

    private var file: URL? { Bundle.main.url(forResource: name, withExtension: "shortcut") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                heading.frame(maxWidth: .infinity, alignment: .leading)
                addButton.fixedSize(horizontal: true, vertical: false)
            }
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
    @State private var couldNotOpen = false

    var body: some View {
        Section {
            if #available(iOS 18.4, *), DefaultTranslationSettings.isIncluded {
                SystemTranslationSettingsButton(couldNotOpen: $couldNotOpen)
                    .buttonStyle(.plain)
                if couldNotOpen {
                    Text(DefaultTranslationSettings.path)
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("systemTranslation.path")
                }
            }
            NavigationLink { ScreenTranslationHelp() } label: {
                SettingsCategoryLabel(title: L10n.text("Перевод экрана"), symbol: "viewfinder", color: .blue,
                    subtitle: UIDevice.current.userInterfaceIdiom == .phone
                        ? L10n.text("Кнопка действия · Kat-preview") : nil)
            }.accessibilityIdentifier("settings.screenTranslation")
            NavigationLink { ShortcutHelp() } label: {
                SettingsCategoryLabel(title: L10n.text("Быстрые команды"), symbol: "bolt.circle.fill", color: .indigo)
            }.accessibilityIdentifier("settings.iosShortcuts")
        }
    }
}

@available(iOS 18.4, *)
private enum DefaultTranslationSettings {
    static let handledKey = "systemTranslationOfferHandled"
    // The provider is optional in local and test builds.
    static let isIncluded = FileManager.default.fileExists(atPath: Bundle.main.bundleURL
        .appendingPathComponent("Extensions/KatTranslationProvider.appex").path)
    static var path: String {
        L10n.text("Настройки → Приложения → Приложения по умолчанию → Перевод → Kat translator.")
    }
}

/// A suggestion for an idle Text tab. iOS owns the choice. Remember only that
/// the suggestion was handled, never assume that Kat is the active translator.
@available(iOS 18.4, *)
struct SystemTranslationOffer: View {
    @AppStorage(DefaultTranslationSettings.handledKey) private var handled = false
    @State private var couldNotOpen = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if !handled && DefaultTranslationSettings.isIncluded {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.text("Сделать Kat переводчиком по умолчанию?"))
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("systemTranslation.offer")
                Text(couldNotOpen ? DefaultTranslationSettings.path :
                    L10n.text("В настройках выберите «Перевод» → Kat translator."))
                    .font(.footnote).foregroundStyle(.secondary)
                let actions = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 16))
                actions {
                    SystemTranslationSettingsButton(couldNotOpen: $couldNotOpen, compact: true)
                    Button { handled = true } label: {
                        Text(L10n.text("Нет, спасибо")).foregroundStyle(.secondary)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("systemTranslation.dismiss")
                }
                .font(.subheadline.weight(.medium))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

@available(iOS 18.4, *)
private struct SystemTranslationSettingsButton: View {
    @Binding var couldNotOpen: Bool
    var compact = false
    @AppStorage(DefaultTranslationSettings.handledKey) private var handled = false
    @State private var opening = false

    var body: some View {
        Button {
            guard !opening else { return }
            guard let url = URL(string: UIApplication.openDefaultApplicationsSettingsURLString) else {
                couldNotOpen = true
                return
            }
            opening = true
            UIApplication.shared.open(url, options: [:]) { accepted in
                opening = false
                couldNotOpen = !accepted
                if accepted { handled = true }
            }
        } label: {
            if compact {
                Text(L10n.text("Открыть настройки")).frame(minHeight: 44)
            } else {
                HStack(spacing: 8) {
                    SettingsCategoryLabel(title: L10n.text("Переводчик по умолчанию"),
                        symbol: "text.quote", color: .teal, subtitle: L10n.text("Перевод → Kat translator"))
                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
                .accessibilityHint(L10n.text("Открыть приложения по умолчанию"))
            }
        }
        .disabled(opening)
        .accessibilityIdentifier(compact ? "systemTranslation.accept" : "settings.systemTranslation")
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

#if KAT_CHAT_SHORTCUT
private struct ChatDictationSettings: View {
    @AppStorage("chatSystemRecorder") private var system = false
    var body: some View {
        if #available(iOS 26.0, *), UIDevice.current.userInterfaceIdiom == .phone {
            Section {
                Toggle(L10n.text("Записывать через «Команды»"), isOn: $system)
                    .accessibilityIdentifier("shortcut.systemRecorder")
            } header: {
                Text(verbatim: "Kat-chat")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("Когда Kat записывает звук, в черновике видны последние слова и перевод законченных фраз. Нужны доступ к микрофону и эфиры активности. Если звук записывают «Команды», текст появится после остановки."))
                    Text(L10n.text("В поле сообщения разведите три пальца или нажмите «Вставить». Если над клавиатурой появилась подсказка с текстом, коснитесь её."))
                }
            }
        }
    }
}
#endif

private struct ScreenTranslationHelp: View {
    var body: some View {
        List {
            Section {
                ShortcutInstallRow(name: "Kat-preview", title: L10n.text("Перевод экрана"), symbol: nil)
                ScreenshotPicker()
            } footer: {
                Text(L10n.text("Снимок переводится на устройстве через VoxNexus. Результат откроется поверх приложения."))
            }
            if UIDevice.current.userInterfaceIdiom == .phone {
                #if KAT_CHAT_SHORTCUT
                Section {
                    if Bundle.main.url(forResource: "Kat-chat", withExtension: "shortcut") != nil {
                        ShortcutInstallRow(name: "Kat-chat", title: L10n.text("Экран или ответ"), symbol: "bubble.left.and.text.bubble.right")
                    } else {
                        Label(L10n.text("Экран или ответ"), systemImage: "bubble.left.and.text.bubble.right")
                        Text(L10n.text("Добавьте подписанную команду Kat-chat из тестовой сборки."))
                            .font(.subheadline)
                    }
                } header: {
                    Text(verbatim: "Kat-chat")
                } footer: {
                    Text(L10n.text("Назначьте Kat-chat на кнопку действия. Откройте клавиатуру в чате, удерживайте кнопку и говорите по-русски до 10 минут. Нажмите «Стоп» и выберите, что скопировать — русский текст или перевод. Копия доступна на устройстве две минуты. Без клавиатуры откроется перевод экрана."))
                }
                ChatDictationSettings()
                if Bundle.main.url(forResource: "Kat-RU", withExtension: "shortcut") != nil {
                    Section {
                        ShortcutInstallRow(name: "Kat-RU", title: L10n.text("Диктовка на русском"), symbol: "waveform")
                    } header: {
                        Text(verbatim: "Kat-RU")
                    } footer: {
                        Text(L10n.text("Диктуйте до 10 минут. Коснитесь экрана, чтобы остановить запись. Kat-RU скопирует русский текст без перевода на две минуты."))
                    }
                }
                #endif
                Section {
                    Label(L10n.text("Настройки iPhone → Кнопка действия"), systemImage: "gearshape")
                    Text(L10n.text("Смахните до «Быстрой команды» и выберите Kat-preview. Удерживайте кнопку для перевода экрана."))
                        .font(.subheadline)
                        .accessibilityIdentifier("shortcut.assignment")
                }
            }
            Section {
                // Open the editor only on request. Do not execute a screenshot shortcut
                // or infer that the user saved it from a successful import handoff.
                if let url = URL(string: "shortcuts://open-shortcut?name=Kat-preview") {
                    Link(destination: url) {
                        Label(L10n.text("Открыть Kat-preview в «Командах»"), systemImage: "arrow.up.right")
                    }
                    .accessibilityIdentifier("shortcut.edit.Kat-preview")
                }
                DisclosureGroup(L10n.text("Как поставить значок Kat")) {
                    Text(L10n.text("После добавления нажмите стрелку рядом с Kat-preview, затем «Выбрать значок» → «Приложения» → Kat translator."))
                        .font(.subheadline)
                }
            }
        }.katSettingsList()
            .navigationTitle(L10n.text("Перевод экрана"))
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct ShortcutHelp: View {
    var body: some View {
        List {
            Section {
                LabeledContent(L10n.text("Действия Kat")) {
                    ShortcutsLink()
                        .shortcutsLinkStyle(.darkOutline)
                        .accessibilityIdentifier("shortcut.openKatActions")
                }
            }
            Section {
                ShortcutInstallRow(name: "Kat-preview", title: L10n.text("Перевод экрана"), symbol: nil)
                ShortcutInstallRow(name: "Kat-screen", title: L10n.text("Снимок в Kat"), symbol: "viewfinder")
                ShortcutInstallRow(name: "Kat-voice", title: L10n.text("Аудиофайл"), symbol: "waveform")
                #if KAT_CHAT_SHORTCUT
                if UIDevice.current.userInterfaceIdiom == .phone,
                   Bundle.main.url(forResource: "Kat-chat", withExtension: "shortcut") != nil {
                    ShortcutInstallRow(name: "Kat-chat", title: L10n.text("Экран или ответ"), symbol: "bubble.left.and.text.bubble.right")
                    Text(L10n.text("Для ответа сразу на русском или с переводом добавьте Kat-chat. Kat-RU всегда копирует только русский текст."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if Bundle.main.url(forResource: "Kat-RU", withExtension: "shortcut") != nil {
                    ShortcutInstallRow(name: "Kat-RU", title: L10n.text("Диктовка на русском"), symbol: "waveform")
                }
                #endif
            }
            #if KAT_CHAT_SHORTCUT
            if Bundle.main.url(forResource: "Kat-chat", withExtension: "shortcut") != nil {
                ChatDictationSettings()
            }
            #endif
            Section {
                DisclosureGroup(L10n.text("Что умеют команды Kat")) {
                    Label("Kat-preview", systemImage: "rectangle.on.rectangle")
                    Text(L10n.text("Снимок переводится на устройстве через VoxNexus. Результат откроется поверх приложения."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Label("Kat-screen", systemImage: "viewfinder")
                    Text(L10n.text("Снимок экрана → Перевести снимок экрана в Kat. Можно увеличить перевод или скопировать текст. Отправка снимка в ChatGPT требует подтверждения."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Label("Kat-voice", systemImage: "waveform")
                    Text(L10n.text("Выберите «Поделиться» у аудиофайла и передайте его в Kat. Распознавание и перевод файла выполняются на устройстве."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Label(L10n.text("Открыть текст в Kat"), systemImage: "text.quote")
                    Text(L10n.text("В «Командах» добавьте действие «Открыть текст в Kat» после действия, которое возвращает текст. Kat откроется с оригиналом; нажмите «Перевести»."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Label(L10n.text("Поменять языки Kat местами"), systemImage: "arrow.left.arrow.right")
                    Text(L10n.text("Команда меняет направление как кнопка со стрелками. Если Kat занята, дождитесь завершения текущей работы и закрытия камеры."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Label(L10n.text("Озвучить последний перевод Kat"), systemImage: "speaker.wave.2")
                    Text(L10n.text("Команда воспроизводит последний готовый текстовый или голосовой перевод текущего сеанса, если голос уже установлен. Она не включает микрофон."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .katSettingsList()
        .navigationTitle(L10n.text("Быстрые команды"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
