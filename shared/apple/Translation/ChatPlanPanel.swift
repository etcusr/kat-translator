import SwiftUI
import OfflineCore
import ImageIO

@MainActor final class ChatAccount: ObservableObject {
    static let shared = ChatAccount()
    static let key = "chatGPTTranslationMode"
    @Published private(set) var consent: TranslationConsent
    var voiceApproved: Bool { consent.transcripts }
    @Published private(set) var busy = false
    @Published private(set) var checkedConnection = false
    @Published private(set) var connected = false
    @Published private(set) var message: String?
    let router: PlanRouter
    private let client: ChatGPTConnection
    private let persisted: Bool

    init(client: ChatGPTConnection = .shared, persisted: Bool = true) {
        self.client = client
        self.persisted = persisted
        let saved = TranslationAccess(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .offline
        consent = persisted ? TranslationConsent(restoring: .standard, previousMode: saved) : TranslationConsent()
        router = PlanRouter(access: persisted ? saved : .offline, sendWithPreview: { input, source, target, access, preview in
            #if os(iOS)
            let tone = TranslationTone.selected(for: access)
            #else
            let tone = TranslationTone.natural
            #endif
            let fastText = persisted && PlanFastTextPreference.enabled(in: .standard)
            return try await client.translate(input, source: source, target: target, tone: tone, fastText: fastText, preview: preview)
        })
    }

    func update() async {
        let saved = await client.connected()
        if connected != saved { connected = saved }
        if !checkedConnection { checkedConnection = true }
    }

    var signInRequired: Bool { !connected || router.needsSignIn }
    var onlineBlocked: Bool { router.access == .online && (busy || signInRequired || router.needsRetry) }

    func prepareMicrophone(_ plan: MicrophoneTranslation) async {
        guard connected, voiceApproved, plan.isCurrent, !busy, !Task.isCancelled else { return }
        await client.prepareVoiceCatalog(for: plan)
    }

    func approveVoice() {
        guard router.access.onlineMicrophone else { return }
        consent.approve(includingTranscript: true)
        if persisted { consent.save(in: .standard) }
    }

    func choose(_ mode: TranslationAccess, approvingVoice: Bool = false, confirmed: Bool = false) {
        if mode.usesNetwork && (confirmed || approvingVoice) {
            consent.approve(includingTranscript: mode.onlineMicrophone && approvingVoice)
        }
        router.select(mode)
        if persisted {
            consent.save(in: .standard)
            UserDefaults.standard.set(mode.rawValue, forKey: Self.key)
        }
    }

    func forgetConsent() {
        consent = TranslationConsent()
        choose(.offline)
    }

    func connect() async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        await update()
        // The user may already have signed in on another screen.
        if !signInRequired { return }
        do {
            try await ChatGPTSignIn().signIn(to: client)
            router.select(router.access)
        } catch { message = ((error as? PlanFailure) ?? (error is URLError ? .network : .denied)).localizedDescription }
        await update()
    }

    func disconnect() async {
        guard !busy else { return }
        busy = true
        message = nil
        forgetConsent()
        do {
            if try await !client.disconnect() {
                message = L10n.text("Вы вышли на этом устройстве. Проверьте отключение Kat в настройках ChatGPT.")
            }
        } catch { message = L10n.text("Не удалось выйти из ChatGPT. Повторите попытку.") }
        await update()
        busy = false
    }
}

extension TranslationAccess {
    var onlineMicrophone: Bool {
        self == .online
    }

    var title: String {
        switch self {
        case .offline: return L10n.text("Офлайн")
        case .automatic: return L10n.text("Авто")
        case .online: return L10n.text("Онлайн")
        }
    }
}

struct ChatPlanLink: View {
    @ObservedObject private var router = ChatAccount.shared.router
    var body: some View {
        NavigationLink {
            ChatPlanPanel()
        } label: {
            SettingsCategoryLabel(title: L10n.text("Перевод и ChatGPT"), symbol: "network", color: .teal, value: router.access.title)
        }.accessibilityIdentifier("chatgpt.settings")
    }
}

/// Both entry points share consent and the persisted router. A cancelled alert never changes selection.
struct ChatPlanSwitch: View {
    @ObservedObject private var account = ChatAccount.shared
    @ObservedObject private var router = ChatAccount.shared.router
    @State private var proposed: TranslationAccess?
    var settings = false
    var setup = false
    var voice = false

    private var includeAuto: Bool { true }
    private var accessID: String { setup ? "setup.access." : "translation.access." }
    private var signInOnApproval: Bool {
        #if os(iOS)
        account.signInRequired
        #else
        false
        #endif
    }
    private func confirm(_ selection: TranslationAccess) {
        let signIn = signInOnApproval
        account.choose(selection, approvingVoice: selection.onlineMicrophone, confirmed: true)
        if signIn { Task { await account.connect() } }
    }
    private func select(_ choice: TranslationAccess) {
        guard choice != router.access, !account.busy else { return }
        if account.consent.requiresApproval(for: choice, sendsTranscript: choice.onlineMicrophone) { proposed = choice }
        else { account.choose(choice) }
    }

    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize

    private var modeMenu: some View {
        Menu {
            ForEach(TranslationAccess.allCases, id: \.self) { choice in
                Button { select(choice) } label: {
                    if choice == router.access {
                        Label(choice.title, systemImage: "checkmark")
                    } else {
                        Text(choice.title)
                    }
                }
                .accessibilityIdentifier(accessID + choice.rawValue)
            }
        } label: {
            HStack(spacing: 8) {
                Text(router.access.title).fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down").accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).padding(.vertical, 4)
            .frame(minHeight: 44)
            .foregroundStyle(.black)
            .background(KatTheme.accent, in: Capsule())
        }
        .accessibilityLabel(L10n.text("Режим перевода"))
        .accessibilityValue(router.access.title)
        .accessibilityIdentifier(accessID + "menu")
    }
    #endif

    private var modeButtons: some View {
        HStack(spacing: 3) {
            ForEach(includeAuto ? TranslationAccess.allCases : router.access.quickChoices, id: \.self) { choice in
                let selected = choice == router.access
                Button { select(choice) } label: {
                    Text(choice.title).font(.subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(selected ? Color.black : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(selected ? KatTheme.accent : Color.clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(accessID + choice.rawValue)
            }
        }
        .padding(3).background(Color.secondary.opacity(0.17), in: Capsule())
        .accessibilityElement(children: .contain).accessibilityLabel(L10n.text("Режим перевода"))
    }

    var body: some View {
        VStack(spacing: 4) {
            #if os(iOS)
            if typeSize.isAccessibilitySize { modeMenu } else { modeButtons }
            #else
            modeButtons
            #endif
            if !settings && router.enabled {
                if voice && router.access.onlineMicrophone {
                    Text(L10n.text("Речь распознаётся на устройстве. В ChatGPT отправляется только текст."))
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("translation.access.microphone")
                } else if voice {
                    Text(L10n.text("Голос") + " · " + TranslationAccess.offline.title)
                        .font(.caption).foregroundStyle(.secondary)
                }
                if account.busy || !account.checkedConnection {
                    ProgressView().accessibilityIdentifier("translation.access.checking")
                } else if account.signInRequired {
                    Button { Task { await account.connect() } } label: {
                        Label(L10n.text("Войти через ChatGPT"), systemImage: "person.crop.circle")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                        .accessibilityIdentifier(accessID + "connect")
                    if let message = account.message { Text(message).font(.caption).foregroundStyle(.orange) }
                } else if router.needsRetry {
                    if let notice = router.notice { Text(notice).font(.caption).foregroundStyle(.orange) }
                    Button(L10n.text("Повторить подключение")) { account.choose(router.access) }
                        .accessibilityIdentifier("translation.access.retry")
                } else if setup {
                    Label(L10n.text("ChatGPT подключён"), systemImage: "checkmark.circle")
                        .font(.subheadline).accessibilityIdentifier("translation.access.connected")
                }
            }
        }
        .disabled(account.busy)
        .task(id: router.generation) { if !settings { await account.update() } }
        .task(id: router.needsSignIn) { if router.needsSignIn { await account.update() } }
        .alert(L10n.text("Разрешить отправку в OpenAI?"), isPresented: Binding(get: { proposed != nil }, set: { if !$0 { proposed = nil } }), presenting: proposed) { selection in
            Button(signInOnApproval ? L10n.text("Разрешить и войти") : L10n.text("Разрешить")) { confirm(selection) }
            #if os(iOS)
            Button(L10n.text("Отмена"), role: .cancel) { proposed = nil }
            #else
            Button(L10n.text("Отменить"), role: .cancel) { proposed = nil }
            #endif
        } message: { selection in
            if selection.onlineMicrophone {
                Text(L10n.text("В режиме «Онлайн» Kat отправляет в OpenAI текст, включая готовую расшифровку речи с микрофона, или выбранное изображение целиком. Звук остаётся на устройстве. Используются лимиты вашего плана ChatGPT."))
            } else {
                Text(L10n.text("В режимах «Авто» и «Онлайн» Kat отправляет в OpenAI текст или выбранное изображение целиком, включая скриншоты. Используются лимиты вашего плана ChatGPT."))
            }
        }
    }
}

struct ChatPlanPanel: View {
    @ObservedObject private var account = ChatAccount.shared
    @ObservedObject private var router = ChatAccount.shared.router
    @AppStorage(PlanFastTextPreference.key) private var fastText = PlanFastTextPreference.defaultValue
    var body: some View {
        Form {
            Section {
                ChatPlanSwitch(settings: true)
                if router.enabled {
                    Toggle(L10n.text("Быстрый онлайн-перевод текста"), isOn: $fastText)
                        .accessibilityIdentifier("chatgpt.fastText")
                    Text(L10n.text("Меньше рассуждений; качество сложных переводов может отличаться.")).font(.footnote).foregroundStyle(.secondary)
                }
                Text(L10n.text("Офлайн — на устройстве. Авто — сначала ChatGPT, при отсутствии связи или лимита используется скачанная модель. Онлайн — только ChatGPT."))
                Text(L10n.text("В режиме «Онлайн» Kat распознаёт речь на устройстве и отправляет в ChatGPT только текст реплики. В режимах «Авто» и «Офлайн» голос переводится на устройстве. Озвучка и обработка аудиофайлов всегда локальные."))
            }
            Section {
                Text(L10n.text("В режимах «Авто» и «Онлайн» Kat отправляет в OpenAI текст или выбранное изображение целиком, включая скриншоты. Используются лимиты вашего плана ChatGPT."))
                if account.signInRequired && ChatGPTSignIn.webConfiguration == nil {
                    Text(L10n.text("Вход открывается через HTTPS. Для возврата в Kat используется локальный адрес 127.0.0.1. Если браузер предупреждает о небезопасном соединении, закройте окно и не вводите пароль."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if account.busy { ProgressView() }
                else if !account.signInRequired {
                    Label(L10n.text("ChatGPT подключён"), systemImage: "checkmark.circle")
                    Button(L10n.text("Выйти из ChatGPT"), role: .destructive) { Task { await account.disconnect() } }
                } else {
                    Button(L10n.text("Войти через ChatGPT")) { Task { await account.connect() } }
                        .accessibilityIdentifier("chatgpt.connect")
                }
                if let message = account.message ?? router.notice { Text(message).foregroundStyle(.secondary) }
                if router.enabled && !account.signInRequired && router.needsRetry {
                    Button(L10n.text("Повторить подключение")) { account.choose(router.access) }
                }
                if account.consent.content {
                    Button(L10n.text("Забыть разрешение и перейти в офлайн")) { account.forgetConsent() }
                        .disabled(account.busy)
                        .accessibilityIdentifier("chatgpt.forgetConsent")
                }
                Link("OpenAI", destination: URL(string:"https://openai.com/policies/privacy-policy/")!)
            }
        }.formStyle(.grouped)
        .navigationTitle(L10n.text("Перевод и ChatGPT"))
        .task(id: router.notice) { await account.update() }
    }
}

enum ChatImages {
    // Redraw upright pixels so neither source metadata nor location is included.
    static func jpeg(_ image: CGImage) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let scale = min(1.0, 2048 / Double(max(image.width, image.height)))
            let width = max(1, Int(scale * Double(image.width))), height = max(1, Int(scale * Double(image.height)))
            let bytes = NSMutableData()
            guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                  let dest = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil) else { throw PlanFailure.invalid }
            canvas.interpolationQuality = .high
            canvas.setFillColor(gray: 1, alpha: 1)
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            canvas.fill(rect)
            canvas.draw(image, in: rect)
            guard let pixels = canvas.makeImage() else { throw PlanFailure.invalid }
            CGImageDestinationAddImage(dest, pixels, [kCGImageDestinationLossyCompressionQuality:0.88] as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { throw PlanFailure.invalid }
            return bytes as Data
        }.value
    }
}
