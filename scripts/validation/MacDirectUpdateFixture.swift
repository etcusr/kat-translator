import SwiftUI
import AppKit

@MainActor final class FixtureDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    var updater: MacDirectUpdater?
    @Published var showSettings = false
    private var timer: Timer?
    private var ticks = 0
    private var checked = false
    private var clicked = Set<ObjectIdentifier>()
    private var lastButtons = ""
    private var mode = "install"
    private var seenEvents = 0
    private var settledTick: Int?
    private var sawOfferUI = false
    private var verifiedLater = false
    var root: URL {
        Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    }
    func record(_ line: String) {
        let path = root.appendingPathComponent("fixture.log")
        if !FileManager.default.fileExists(atPath: path.path) { FileManager.default.createFile(atPath: path.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: path) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data((line + "\n").utf8))
    }
    func applicationDidFinishLaunching(_ note: Notification) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as! String
        mode = (try? String(contentsOf: root.appendingPathComponent("mode"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "install"
        if version == "2" {
            let passed = UserDefaults.standard.string(forKey: "fixtureMarker") == "keep-this-synthetic-value"
            let optOut = UserDefaults.standard.object(forKey: "SUEnableAutomaticChecks") != nil &&
                !UserDefaults.standard.bool(forKey: "SUEnableAutomaticChecks")
            record("RELAUNCHED build 2 marker \(passed) optOut=\(optOut)")
            try? Data((passed && optOut ? "PASS" : "FAIL").utf8).write(to: root.appendingPathComponent("result"))
            NSApp.terminate(nil)
            return
        }
        UserDefaults.standard.set("keep-this-synthetic-value", forKey: "fixtureMarker")
        updater?.start()
        record("START mode=\(mode) available=\(updater?.available == true) automatic=\(updater?.automaticChecks == true) interval=\(updater?.fixtureCheckInterval ?? -1) automaticDownload=\(updater?.fixtureAutomaticDownload == true) allowsAutomatic=\(updater?.fixtureAllowsAutomaticUpdates == true)")
        if mode.hasPrefix("auto-") {
            guard updater?.automaticChecks == true, updater?.fixtureCheckInterval == 86400,
                  updater?.fixtureAutomaticDownload == false, updater?.fixtureAllowsAutomaticUpdates == false else { finish(false); return }
            // Official Sparkle test path: check immediately following start,
            // not a shortened production timer or forced checks on every launch.
            updater?.fixtureCheckBackgroundAtStart()
        } else if mode == "opt-out" || mode == "manual-dismiss" || mode == "install" || mode == "install-sheet" {
            guard updater?.automaticChecks == false, updater?.fixtureAutomaticDownload == false, updater?.fixtureAllowsAutomaticUpdates == false else { finish(false); return }
            showSettings = mode == "install-sheet" || mode == "manual-dismiss"
        }
        let t = Timer(timeInterval: 0.5,repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }
    private func findMenu(_ menu: NSMenu) -> (NSMenu, Int)? {
        for (index,item) in menu.items.enumerated() {
            if item.title == "Check for Updates…" { return (menu,index) }
            if let submenu = item.submenu, let found = findMenu(submenu) { return found }
        }
        return nil
    }
    private func buttons(_ view: NSView) -> [NSButton] {
        (view as? NSButton).map { [$0] } ?? [] + view.subviews.flatMap(buttons)
    }
    private func finish(_ passed: Bool) {
        timer?.invalidate()
        record("RESULT \(mode) \(passed ? "PASS" : "FAIL")")
        try? Data((passed ? "PASS" : "FAIL").utf8).write(to: root.appendingPathComponent("result"))
        NSApp.terminate(nil)
    }
    private func step() {
        ticks += 1
        let events = updater?.fixtureEvents ?? []
        for event in events.dropFirst(seenEvents) { record(event) }
        seenEvents = events.count
        if verifiedLater {
            if ticks > 60 { finish(false); return }
            if !NSApp.windows.contains(where: { $0.attachedSheet != nil }) { finish(true) }
            return
        }
        if (mode == "manual-dismiss" || mode == "install-sheet"), !checked,
           NSApp.windows.contains(where: { $0.attachedSheet != nil }), updater?.canCheck == true {
            checked = true
            record("CHECK WITH SETTINGS SHEET")
            updater?.check()
        }
        if mode == "install", !checked, updater?.canCheck == true {
            if let menu = NSApp.mainMenu, let (owner,index) = findMenu(menu) {
                owner.update()
                if let item = owner.item(at: index), item.isEnabled, let action = item.action {
                    checked = NSApp.sendAction(action, to: item.target, from: item)
                    record("MENU Check for Updates… dispatched=\(checked)")
                }
            }
            if !checked && ticks > 10 {
                checked = true
                record("Controller API check (native menu dispatch unavailable)")
                updater?.check()
            }
        }
        if mode != "install" && mode != "install-sheet" {
            // On a headless/inactive test Mac the updater window may be created
            // but hidden; inspect only this synthetic app's own controls.
            let controls = NSApp.windows.flatMap { $0.contentView.map(buttons) ?? [] }
            let titles = controls.map(\.title).filter { !$0.isEmpty }.joined(separator: "|")
            if titles != lastButtons { lastButtons = titles; record("BUTTONS "+titles) }
            let hasOffer = controls.contains { ["Install Update","Remind Me Later","Skip This Version"].contains($0.title) }
            if hasOffer { sawOfferUI = true }
            if mode == "auto-suppressed" {
                if sawOfferUI || controls.contains(where: { $0.title == "OK" }) { finish(false); return }
                if let index = events.lastIndex(of: "OFFER build=2 background=true allowed=false"),
                   updater?.canCheck == true {
                    if settledTick == nil { settledTick = ticks }
                    if ticks - (settledTick ?? ticks) >= 4 {
                        let next = events.dropFirst(index+1).first(where: { $0.hasPrefix("SCHEDULE delay=") })
                            .flatMap { Double($0.dropFirst("SCHEDULE delay=".count)) }
                        // A suppressed offer must not stall or shorten the normal daily check.
                        finish(next.map { $0 >= 86_000 && $0 <= 86_460 } ?? false)
                        return
                    }
                }
            } else if mode == "opt-out" {
                if !events.isEmpty || sawOfferUI { finish(false); return }
                if ticks >= 8 { finish(updater?.automaticChecks == false); return }
            } else {
                let build = mode == "auto-dismiss" ? "2" : "3"
                let background = mode != "manual-dismiss"
                let offered = events.contains("OFFER build=\(build) background=\(background) allowed=true")
                if offered, let later = controls.first(where: { $0.isEnabled && ["Remind Me Later","Later"].contains($0.title) }),
                   clicked.insert(ObjectIdentifier(later)).inserted {
                    record("EXPLICIT CLICK "+later.title)
                    later.performClick(nil)
                }
                if offered, sawOfferUI, events.contains("ATTENTION build=\(build)"), events.contains("DISMISS build=\(build)"), updater?.canCheck == true {
                    if mode == "manual-dismiss" {
                        guard showSettings, NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { finish(false); return }
                        record("LATER KEPT SETTINGS OPEN")
                        verifiedLater = true
                        showSettings = false
                        return
                    }
                    if mode == "auto-new-dismiss" { updater?.setAutomaticChecks(false) }
                    finish(mode == "auto-new-dismiss" ? updater?.automaticChecks == false : true)
                    return
                }
            }
        }
        if (mode == "install" || mode == "install-sheet"), checked {
            let controls = NSApp.windows.filter { $0.isVisible }.flatMap { $0.contentView.map(buttons) ?? [] }
            let titles = controls.map(\.title).filter { !$0.isEmpty }.joined(separator: "|")
            if titles != lastButtons { lastButtons = titles; record("BUTTONS "+titles) }
            for b in controls where b.isEnabled && ["Install Update","Install and Relaunch","Install Now"].contains(b.title) {
                if clicked.insert(ObjectIdentifier(b)).inserted {
                    if mode == "install-sheet" {
                        guard showSettings, NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { finish(false); return }
                        record("SETTINGS OPEN AT "+b.title)
                    }
                    record("EXPLICIT CLICK "+b.title)
                    b.performClick(nil)
                }
            }
        }
        if ticks > 160 {
            record("TIMEOUT")
            try? Data("TIMEOUT".utf8).write(to: root.appendingPathComponent("result"))
            NSApp.terminate(nil)
        }
    }
}

private struct FixtureWindow: View {
    @ObservedObject var delegate: FixtureDelegate
    let updater: MacDirectUpdater

    var body: some View {
        Text("Synthetic updater test. No Kat data.").frame(width: 480,height: 240)
            .sheet(isPresented: $delegate.showSettings, onDismiss: {
                delegate.record("SETTINGS DISMISSED")
            }) {
                NavigationStack {
                    Form {
                        MacDirectUpdateControls(updater: updater, blocked: false,
                                                checkTitle: "Check for Updates…", automaticTitle: "Check automatically",
                                                identifierPrefix: "settings.updates")
                    }.formStyle(.grouped).navigationTitle("About")
                }
                .background { MacUpdateSettingsAnchor(updater: updater).frame(width: 0, height: 0) }
                .frame(width: 420, height: 160)
            }
    }
}

@main struct KatMacApp: App {
    nonisolated static var isHostingTests: Bool { false }
    @NSApplicationDelegateAdaptor(FixtureDelegate.self) var delegate
    @StateObject private var updater: MacDirectUpdater
    init() {
        let u = MacDirectUpdater()
        _updater = StateObject(wrappedValue: u)
        delegate.updater = u
    }
    var body: some Scene {
        WindowGroup { FixtureWindow(delegate: delegate, updater: updater) }
            .commands {
                CommandGroup(after: .appInfo) {
                    MacDirectUpdateMenu(updater: updater, blocked: false,
                                        checkTitle: "Check for Updates…", automaticTitle: "Check automatically")
                }
            }
    }
}

