// Isolated UI fixture. No Kat settings, models, production signing key or data.
import SwiftUI
import AppKit

#if KAT_DIRECT_UPDATES
@MainActor final class AboutFixtureDelegate: NSObject, NSApplicationDelegate {
    var updater: MacDirectUpdater?
    func applicationDidFinishLaunching(_ notification: Notification) {
        updater?.start()
        NSApp.activate(ignoringOtherApps: true)
    }
}
#endif

private struct FixtureAbout: View {
    #if KAT_DIRECT_UPDATES
    @Environment(\.macDirectUpdater) private var updater
    @State private var blocked = false
    #endif

    var body: some View {
        Form {
            Section("About") {
                Text("Kat synthetic About fixture")
                LabeledContent("Version", value: "1.0.1")
                Text("Only this isolated fixture is exercised.")
            }
            #if KAT_DIRECT_UPDATES
            if let updater, updater.available {
                Section("App updates") {
                    MacDirectUpdateControls(updater: updater, blocked: blocked,
                                            checkTitle: "Check for Updates…",
                                            automaticTitle: "Check for updates automatically",
                                            identifierPrefix: "settings.updates")
                }
                Toggle("Fixture busy", isOn: $blocked)
                    .accessibilityIdentifier("fixture.busy")
            }
            #endif
        }
        .formStyle(.grouped)
        .frame(width: 580, height: 360)
    }
}

@main struct KatMacApp: App {
    nonisolated static var isHostingTests: Bool { false }
    #if KAT_DIRECT_UPDATES
    @NSApplicationDelegateAdaptor(AboutFixtureDelegate.self) var delegate
    @StateObject private var updater: MacDirectUpdater
    init() {
        let instance = MacDirectUpdater()
        _updater = StateObject(wrappedValue: instance)
        delegate.updater = instance
    }
    #endif

    var body: some Scene {
        WindowGroup("Kat About Fixture") {
            FixtureAbout()
                #if KAT_DIRECT_UPDATES
                .environment(\.macDirectUpdater, updater)
                #endif
        }
        #if KAT_DIRECT_UPDATES
        .commands {
            CommandGroup(after: .appInfo) {
                MacDirectUpdateMenu(updater: updater, blocked: false,
                                    checkTitle: "Check for Updates…",
                                    automaticTitle: "Check for updates automatically")
            }
        }
        #endif
    }
}
