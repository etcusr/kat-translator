#if KAT_DIRECT_UPDATES
import SwiftUI
import Combine
import Sparkle

/// Only a build the user has seen or dismissed is deferred, not the daily feed check itself.
@MainActor struct MacUpdateReminderPolicy {
    static let defaultsKey = "KatDirectUpdateDeferredBuilds"
    static let interval: TimeInterval = 7 * 24 * 60 * 60
    let defaults: UserDefaults

    func mayOffer(build: String, background: Bool, now: Date = Date()) -> Bool {
        guard background else { return true }
        let deadline = defaults.dictionary(forKey: Self.defaultsKey)?[build] as? Date
        return deadline.map { now >= $0 } ?? true
    }

    func deferBuild(build: String, now: Date = Date()) {
        // Retain every still-deferred build, so a feed reverting and then moving
        // forward does not accidentally cause repeated notifications.
        var deadlines = defaults.dictionary(forKey: Self.defaultsKey)?.compactMapValues { $0 as? Date } ?? [:]
        deadlines = deadlines.filter { $0.value > now }
        deadlines[build] = now.addingTimeInterval(Self.interval)
        defaults.set(deadlines, forKey: Self.defaultsKey)
    }
}

/// AppKit can veto termination before applicationShouldTerminate runs. Hand
/// control back to Sparkle only after the actual sheet animation has ended.
@MainActor final class MacUpdateRelaunch {
    fileprivate let dismissSettings = PassthroughSubject<Void, Never>()
    private var resume: (() -> Void)?
    private var sheetObserver: AnyCancellable?

    func postponeIfNeeded(_ install: @escaping () -> Void) -> Bool {
        guard NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return false }
        guard resume == nil else { return true }
        resume = install
        sheetObserver = NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.continueWhenReady() }
        continueWhenReady()
        return true
    }

    private func continueWhenReady() {
        guard let resume else { return }
        if NSApp.windows.contains(where: { $0.attachedSheet != nil }) {
            // Only Kat's settings sheet responds. Wait for the user to finish
            // other sheets such as file pickers or confirmation dialogs.
            dismissSettings.send()
            return
        }
        cancel()
        resume()
    }

    func cancel() {
        resume = nil
        sheetObserver = nil
    }
}

/// Scope dismissal to the window actually hosting Settings. A separate
/// Settings window and a sheet with a nested confirmation are left alone.
struct MacUpdateSettingsAnchor: NSViewRepresentable {
    let updater: MacDirectUpdater
    @Environment(\.dismiss) private var dismiss

    final class Anchor: NSView {
        var observation: AnyCancellable?
    }
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        view.observation = updater.relaunch.dismissSettings.sink { [weak view, dismiss] in
            guard let window = view?.window, window.sheetParent != nil,
                  window.attachedSheet == nil else { return }
            dismiss()
        }
    }
}

/// Sparkle still validates the feed/item, schedules checks and owns every
/// download/install confirmation. Only redundant background offers are declined.
@MainActor private final class MacUpdateReminderDelegate: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private let policy = MacUpdateReminderPolicy(defaults: .standard)
    let relaunch = MacUpdateRelaunch()

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        relaunch.postponeIfNeeded(installHandler)
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
        relaunch.cancel()
    }
    #if KAT_DIRECT_UPDATES_FIXTURE
    var events: [String] = []
    func updater(_ updater: SPUUpdater, willScheduleUpdateCheckAfterDelay delay: TimeInterval) {
        events.append("SCHEDULE delay=\(delay)")
    }
    #endif

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate updateItem: SUAppcastItem,
                 updateCheck: SPUUpdateCheck) throws {
        let background = updateCheck == .updatesInBackground
        let build = updateItem.versionString
        let allowed = policy.mayOffer(build: build, background: background)
        #if KAT_DIRECT_UPDATES_FIXTURE
        events.append("OFFER build=\(build) background=\(background) allowed=\(allowed)")
        #endif
        guard allowed else {
            // Sparkle's background driver ends this session without displaying
            // an alert, and its normal daily schedule continues.
            throw NSError(domain: "org.openoffline.translator.mac.updateReminder", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Update reminder deferred."])
        }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        let build = update.versionString
        // This is Sparkle's documented *actual attention* callback (alert
        // focus or a choice), not the earlier "will show" callback. If the
        // user quits after seeing the alert, defer even without clicking Later.
        // The driver normally calls on main, but its Objective-C protocol is
        // not annotated as actor-isolated.
        if Thread.isMainThread {
            MainActor.assumeIsolated { recordAttention(build: build) }
        } else {
            Task { @MainActor [weak self] in self?.recordAttention(build: build) }
        }
    }

    private func recordAttention(build: String) {
        policy.deferBuild(build: build)
        #if KAT_DIRECT_UPDATES_FIXTURE
        events.append("ATTENTION build=\(build)")
        #endif
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                 forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .dismiss {
            policy.deferBuild(build: updateItem.versionString)
            #if KAT_DIRECT_UPDATES_FIXTURE
            events.append("DISMISS build=\(updateItem.versionString)")
            #endif
        }
        // Sparkle's explicit Skip This Version keeps its native semantics.
    }
}

/// Only distributed, modern Developer ID builds include this controller.
@MainActor final class MacDirectUpdater: ObservableObject {
    @Published private(set) var canCheck = false
    @Published private(set) var automaticChecks = false
    private let reminderDelegate = MacUpdateReminderDelegate()
    var relaunch: MacUpdateRelaunch { reminderDelegate.relaunch }
    private var controller: SPUStandardUpdaterController?
    private var observation: AnyCancellable?
    private var automaticObservation: AnyCancellable?
    var available: Bool { controller != nil }
    #if KAT_DIRECT_UPDATES_FIXTURE
    var fixtureEvents: [String] { reminderDelegate.events }
    var fixtureCheckInterval: TimeInterval? { controller?.updater.updateCheckInterval }
    var fixtureAutomaticDownload: Bool? { controller?.updater.automaticallyDownloadsUpdates }
    var fixtureAllowsAutomaticUpdates: Bool? { controller?.updater.allowsAutomaticUpdates }
    func fixtureCheckBackgroundAtStart() {
        guard let updater = controller?.updater, updater.automaticallyChecksForUpdates else { return }
        updater.checkForUpdatesInBackground()
    }
    #endif

    init() {
        let bundle = Bundle.main
        #if KAT_DIRECT_UPDATES_FIXTURE
        let expectedBundleID = "org.openoffline.translator.mac.updatefixture"
        let expectedFeed = "http://localhost:18674/macos-direct-modern.xml"
        #else
        let expectedBundleID = "org.openoffline.translator.mac"
        let expectedFeed = "https://etcusr.github.io/kat-translator/updates/macos-direct-modern.xml"
        #endif
        guard !KatMacApp.isHostingTests,
              bundle.bundleIdentifier == expectedBundleID,
              bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String == expectedFeed,
              let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return }
        controller = SPUStandardUpdaterController(startingUpdater: false,
                                                  updaterDelegate: reminderDelegate, userDriverDelegate: reminderDelegate)
    }

    func start() {
        guard let controller, observation == nil else { return }
        let updater = controller.updater
        observation = updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.canCheck = value }
        automaticObservation = updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.automaticChecks = value }
        controller.startUpdater()
        automaticChecks = updater.automaticallyChecksForUpdates
    }

    func check() {
        guard canCheck else { return }
        controller?.updater.checkForUpdates()
    }

    func setAutomaticChecks(_ enabled: Bool) {
        guard let updater = controller?.updater else { return }
        updater.automaticallyChecksForUpdates = enabled
        automaticChecks = updater.automaticallyChecksForUpdates
    }
}
/// An optional reference to the single controller owned by KatMacApp. A missing
/// updater (for example previews or hosted tests) never creates another one.
private struct MacDirectUpdaterEnvironmentKey: EnvironmentKey {
    static let defaultValue: MacDirectUpdater? = nil
}
extension EnvironmentValues {
    var macDirectUpdater: MacDirectUpdater? {
        get { self[MacDirectUpdaterEnvironmentKey.self] }
        set { self[MacDirectUpdaterEnvironmentKey.self] = newValue }
    }
}

/// Menu and About settings share the same KVO-backed controls and actions.
struct MacDirectUpdateControls: View {
    @ObservedObject var updater: MacDirectUpdater
    let blocked: Bool
    let checkTitle: String
    let automaticTitle: String
    let identifierPrefix: String

    var body: some View {
        if updater.available {
            Button(checkTitle) { updater.check() }
                .disabled(!updater.canCheck || blocked)
                .accessibilityIdentifier(identifierPrefix + ".check")
            Toggle(automaticTitle, isOn: Binding(
                get: { updater.automaticChecks },
                set: { updater.setAutomaticChecks($0) }))
                .disabled(!updater.canCheck || blocked)
                .accessibilityIdentifier(identifierPrefix + ".automatic")
        }
    }
}

struct MacDirectUpdateMenu: View {
    @ObservedObject var updater: MacDirectUpdater
    let blocked: Bool
    let checkTitle: String
    let automaticTitle: String

    var body: some View {
        if updater.available {
            MacDirectUpdateControls(updater: updater, blocked: blocked,
                                    checkTitle: checkTitle, automaticTitle: automaticTitle,
                                    identifierPrefix: "menu.updates")
            Divider()
        }
    }
}
#endif
