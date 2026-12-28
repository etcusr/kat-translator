import AppIntents
import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    var model: AppModel?
    func applicationWillTerminate(_ application: UIApplication) { model?.clearTemporaryAudio() }
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        let current = PackageDownloadCoordinator.shared.downloaders.first(where: { $0.identifier == identifier })
        // An update may arrive while the previous F16 download is still in flight.
        // Deliver it to its original descriptor/storage, never to the new Q8 verifier.
        guard let downloader = current ?? (identifier == ModelDownloader.sessionID ? ModelDownloader.legacyWhisper : nil) else { completionHandler(); return }
        ModelDownloader.backgroundCompletions[identifier] = completionHandler
        Task { await downloader.restore() }
    }
}
@main struct OfflineTranslatorApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    init() {
        // Persistent ggml Metal residency can exhaust iOS's wired-memory budget:
        // CoreAudio then cannot mlock even its small I/O buffer (StartIO 'nope').
        // Keep models loaded, but let Metal manage residency during GPU work.
        // This flag must be set before the first ggml Metal device is created.
        setenv("GGML_METAL_NO_RESIDENCY", "1", 1)
    }
    var body: some Scene {
        WindowGroup {
            ConversationView(model: model)
                #if targetEnvironment(simulator) && KAT_TYPOGRAPHY_TEST
                .overlay {
                    // Render the actual pronunciation sheet without translation,
                    // voice playback, microphone access or any persistent history.
                    if let fixture = ProcessInfo.processInfo.environment["KAT_PRONUNCIATION_TEST"],
                       fixture == "1" || fixture == "thai" {
                        ZStack {
                            Color.black.ignoresSafeArea()
                            if fixture == "thai" {
                                PronunciationButton(text: "ราคา 5,502 บาท", language: .thai)
                            } else {
                                PronunciationButton(text: "Checking the voiceover of the translation.", language: .english)
                            }
                        }
                    }
                }
                #endif
                #if targetEnvironment(simulator) && KAT_PREVIEW_SYSTEM_TEST
                .overlay {
                    if ProcessInfo.processInfo.environment["KAT_PREVIEW_IMAGE"] == "1" {
                        ZStack {
                            Color.white.ignoresSafeArea()
                            Text(verbatim: "Good morning").font(.system(size: 38)).foregroundStyle(.black)
                        }
                    }
                }
                #endif
                .onOpenURL { url in
                    if url.isFileURL { TranslationInbox.shared.receive(url) }
                }
                .task {
                    delegate.model = model
                    #if targetEnvironment(simulator) && KAT_CHAT_SHORTCUT
                    if ProcessInfo.processInfo.environment["KAT_CHAT_FIXTURE"] == "1" {
                        await ChatFixture.run()
                        return
                    }
                    #endif
                    #if targetEnvironment(simulator) && KAT_CAMERA_FIXTURE
                    if CameraFixture.enabled { await CameraFixture.installVox() }
                    #endif
                    await model.prepare()
                    #if targetEnvironment(simulator) && KAT_CAMERA_FIXTURE
                    if CameraFixture.mode == "screen" { await CameraFixture.submitScreen() }
                    #endif
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background {
                        DownloadLiveActivity.refreshAfterLifecycleChange()
                        model.background()
                    } else if phase == .active {
                        DownloadLiveActivity.refreshAfterLifecycleChange()
                        Task { await model.history.refresh(); await model.resumeAutomaticPreparation(); await model.processDeferredRecording() }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    Task { await model.memoryWarning() }
                }
        }
    }
}

struct OpenKatConversation: AppIntent {
    static var title: LocalizedStringResource = "Conversation in Kat"
    static var openAppWhenRun: Bool { true }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor func perform() async throws -> some IntentResult {
        try Task.checkCancellation()
        ConversationRequest.shared.open()
        return .result()
    }
}

struct ReverseKatDirection: AppIntent {
    static var title: LocalizedStringResource = "Поменять языки Kat местами"
    static var description = IntentDescription("Поменять исходный и целевой языки, когда Kat завершит текущую работу.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor func perform() async throws -> some IntentResult {
        try Task.checkCancellation()
        LanguageDirectionRequest.shared.reverse()
        return .result()
    }
}

struct SpeakLatestKatTranslation: AppIntent {
    static var title: LocalizedStringResource = "Озвучить последний перевод Kat"
    static var description = IntentDescription("Озвучить последний готовый текстовый или голосовой перевод текущего сеанса Kat.")
    static var openAppWhenRun: Bool { true }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }
    @available(iOS 26.0, *)
    static var supportedModes: IntentModes { .foreground(.immediate) }

    @MainActor func perform() async throws -> some IntentResult {
        try Task.checkCancellation()
        LatestTranslationSpeechRequest.shared.speak()
        return .result()
    }
}

struct KatShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenKatConversation(),
                    phrases: ["Start a conversation in \(.applicationName)"],
                    shortTitle: "Conversation in Kat", systemImageName: "bubble.left.and.bubble.right")
        AppShortcut(intent: OpenKatText(),
                    phrases: ["Open text in \(.applicationName)"],
                    shortTitle: "Open text in Kat", systemImageName: "text.quote")
        AppShortcut(intent: ReverseKatDirection(),
                    phrases: ["Swap languages in \(.applicationName)"],
                    shortTitle: "Swap languages in Kat", systemImageName: "arrow.left.arrow.right")
        AppShortcut(intent: SpeakLatestKatTranslation(),
                    phrases: ["Speak the last translation in \(.applicationName)"],
                    shortTitle: "Speak last translation", systemImageName: "speaker.wave.2")
    }
}
