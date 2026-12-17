import XCTest
import AppKit
import Carbon
import ApplicationServices
import Combine
import AVFoundation
import OfflineCore
import SwiftUI
@testable import Kat_translator

@MainActor final class MacIntegrationTests: XCTestCase {
    /// A "download … in Models" hint names the exact package and its card; showing it downloads nothing.
    func testPackageHintLeadsToTheRoutedPackageAndCard() throws {
        let packages = PackageDownloadCoordinator.shared
        XCTAssertEqual(packages.files(for: .recognition(.whisper)).map(\.model.id), [ModelDescriptor.turbo.id])
        XCTAssertEqual(packages.modelsCardID(for: .recognition(.whisper)), PackageShortcut.cardID(ModelDescriptor.turbo.id))
        XCTAssertEqual(packages.files(for: .recognition(.omnilingual)).map(\.model.id), [packages.omnilingual.model.id])
        XCTAssertEqual(packages.modelsCardID(for: .recognition(.omnilingual)), PackageShortcut.cardID(packages.omnilingual.model.id))
        let ultra = try XCTUnwrap(RecognitionPackages.definitions.first { $0.id == RecognitionCatalog.ultraID })
        XCTAssertEqual(packages.files(for: .recognition(.ultra)).map(\.model.id), ultra.parts.map(\.id))
        XCTAssertEqual(packages.modelsCardID(for: .recognition(.ultra)), PackageShortcut.cardID(RecognitionCatalog.ultraID))
        XCTAssertTrue(packages.files(for: .translation).isEmpty)
        XCTAssertEqual(packages.modelsCardID(for: .translation), PackageShortcut.translationCardID)
        XCTAssertEqual(packages.files(for: .voice(.russian)).map(\.model.id), packages.components(packages.selectedVoice(.russian)).map(\.model.id))
        XCTAssertNil(packages.modelsCardID(for: .voice(.russian)))
        XCTAssertEqual(packages.files(for: .ocr(.english)).map(\.model.id), [packages.ocrEnglish.model.id])
        XCTAssertTrue(packages.files(for: .ocr(.japanese)).isEmpty)
        XCTAssertNil(packages.downloadProgress(for: .translation))
    }
    func testDirectShortcutReadsOnlyCurrentSelectionAndRetriesAnUnreadyBrowser() async {
        var reads = 0
        var waits = 0
        var current = true
        let hit = await MacSelectedText.resolve(isCurrent: { current }, read: {
            reads += 1
            return reads == 1 ? nil : "bus stop"
        }, wait: { _ in waits += 1 })
        XCTAssertEqual(hit, "bus stop")
        XCTAssertEqual(waits, 1)
        XCTAssertEqual(reads, 2)
        let immediate = await MacSelectedText.resolve(isCurrent: { true }, read: { "station" },
            wait: { _ in XCTFail("No delay for a ready selection") })
        XCTAssertEqual(immediate, "station")
        let switched = await MacSelectedText.resolve(isCurrent: { current }, read: {
            reads += 1
            return nil
        }, wait: { _ in current = false })
        XCTAssertNil(switched)
        XCTAssertEqual(reads, 3)
        let cancelled = await MacSelectedText.resolve(isCurrent: { true }, read: { nil },
            wait: { _ in throw CancellationError() })
        XCTAssertNil(cancelled)
        let stale = await MacSelectedText.resolve(isCurrent: { current }, read: { XCTFail("Stale target"); return "other" })
        XCTAssertNil(stale)
    }

    func testSelectionReadsOnlyNonblankPlainOrAttributedText() {
        XCTAssertEqual(MacSelectedText.nonblank("the station"), "the station")
        XCTAssertEqual(MacSelectedText.nonblank(NSAttributedString(string: "К вокзалу")), "К вокзалу")
        XCTAssertNil(MacSelectedText.nonblank(NSAttributedString(string: " ")))
        XCTAssertNil(MacSelectedText.nonblank(12))
        XCTAssertNil(MacSelectedText.nonblank(nil))
    }

    func testOnlyExactDeclaredSelectionServiceNamesAreAccepted() throws {
        let services = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])
        XCTAssertTrue(MacSelectedText.matchesService("Translate in Kat translator", declarations: services))
        XCTAssertTrue(MacSelectedText.matchesService("Перевести в Kat translator", declarations: services))
        for title in ["", "Translate", "Translate in Kat translator 2", "Copy", "Kat translator"] {
            XCTAssertFalse(MacSelectedText.matchesService(title, declarations: services))
        }
        let other: [[String: Any]] = [["NSMenuItem": ["default": "Other"], "NSMessage": "somethingElse"]]
        XCTAssertFalse(MacSelectedText.matchesService("Other", declarations: other))
    }

    func testOnlyNonemptySelectedRangesAreRequested() throws {
        for (start, length, valid) in [(0,1,true),(17,12,true),(0,0,false),(-1,4,false),(3,-1,false),(Int.max,1,false)] {
            var range = CFRange(location: start, length: length)
            let value = try XCTUnwrap(AXValueCreate(.cfRange, &range))
            XCTAssertEqual(MacSelectedText.isNonemptyRange(value), valid)
        }
        XCTAssertFalse(MacSelectedText.isNonemptyRange("page" as CFString))
    }

    func testSystemServiceOwnsSelectionKeyAndKeepsDirectBindings() throws {
        let suite = "kat.services." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let direct = MacShortcutSettings(defaults: defaults, selectionManagedBySystem: false)
        XCTAssertEqual(direct.shortcut(for: .selectedText)?.label, "⌥1")
        let custom = MacShortcut(keyCode: 23, modifiers: [.control, .option, .shift], character: "5")
        XCTAssertNil(direct.set(custom, for: .selectedText))
        let store = MacShortcutSettings(defaults: defaults, selectionManagedBySystem: true)
        XCTAssertNil(store.shortcut(for: .selectedText))
        XCTAssertNil(HotkeySettingsView.helpKey(for: .selectedText, settings: store))
        XCTAssertEqual(store.shortcut(for: .screenRegion)?.label, "⌥2")
        XCTAssertEqual(store.shortcut(for: .clipboardText)?.label, "⌥3")
        XCTAssertNil(store.set(nil, for: .clipboardText))
        XCTAssertEqual(MacShortcutSettings(defaults: defaults, selectionManagedBySystem: false)
            .shortcut(for: .selectedText), custom)
        store.reset()
        XCTAssertNil(store.shortcut(for: .selectedText))
    }

    func testDirectSelectionChecksGrantsWithoutPromptWhenRequestsAreUnavailable() async {
        let prompt = MacSelectionAccess.allowsPrompt(scoped: true, sandboxed: true)
        XCTAssertFalse(prompt)
        XCTAssertFalse(MacSelectionAccess.allowsPrompt(scoped: false, sandboxed: false))
        XCTAssertTrue(MacSelectionAccess.allowsPrompt(scoped: true, sandboxed: false))
        for granted in [false, true] {
            var checks: [Bool] = []
            let result = await MacSelectionAccess.resolve(
                allowPrompt: prompt, context: { .source },
                check: { checks.append($0); return granted },
                wait: { XCTFail("No consent panel to wait for") })
            XCTAssertEqual(result, granted ? .ready : .unavailable)
            XCTAssertEqual(checks, [false])
        }
    }

    func testShortcutGuideUsesActiveBindingsOnly() throws {
        let suite = "kat.shortcut.guide." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = MacShortcutSettings(defaults: defaults)
        func key(_ action: MacShortcutAction) -> String? {
            HotkeySettingsView.helpKey(for: action, settings: settings)
        }
        XCTAssertEqual(key(.selectedText), "⌥1")
        XCTAssertEqual(key(.screenRegion), "⌥2")
        XCTAssertEqual(key(.clipboardText), "⌥3")
        XCTAssertNil(key(.submit))
        let custom = MacShortcut(keyCode: 23, modifiers: [.control, .option, .shift], character: "5")
        XCTAssertNil(settings.set(custom, for: .selectedText))
        XCTAssertEqual(key(.selectedText), custom.label)
        settings.registrationErrors[.selectedText] = "Busy"
        XCTAssertNil(key(.selectedText))
        settings.registrationErrors.removeAll()
        XCTAssertNil(settings.set(nil, for: .selectedText))
        XCTAssertNil(key(.selectedText))
    }

    func testUnavailableSelectionKeepsEditorInFocusWithoutInstructions() {
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        let integration = model.integration
        var opened = 0
        integration.showMain = { opened += 1 }
        let windows = Set(NSApp.windows.map(ObjectIdentifier.init))
        integration.selectionMissing(inEditor: true)
        XCTAssertEqual(opened, 0)
        XCTAssertNil(integration.message)
        XCTAssertEqual(Set(NSApp.windows.map(ObjectIdentifier.init)), windows)
        XCTAssertEqual(integration.textRequestID, 0)
        integration.selectionMissing(inEditor: false)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(integration.message, L10n.text("Выделенный текст недоступен."))
    }

    func testSelectionResumesOnceAfterAppConsentWithoutASecondShortcut() async {
        var calls: [Bool] = []
        var tick = 0
        let result = await MacSelectionAccess.resolve(allowPrompt: true,
            context: { tick == 1 ? .systemPanel : .source },
            check: { prompt in calls.append(prompt); return tick >= 3 },
            wait: { tick += 1 })
        XCTAssertEqual(result, .ready)
        XCTAssertEqual(calls, [false, true, false, false])
        XCTAssertEqual(tick, 3)
    }

    func testSelectionSkipsPromptsForGrantsAndDoesNotNagAfterDenial() async {
        for hasAccess in [true, false] {
            var calls: [Bool] = []
            let result = await MacSelectionAccess.resolve(allowPrompt: hasAccess, context: { .source },
                check: { prompt in calls.append(prompt); return hasAccess }, wait: { XCTFail("No pending dialog") })
            XCTAssertEqual(result, hasAccess ? .ready : .unavailable)
            XCTAssertEqual(calls, [false])
        }
    }

    func testSelectionStopsOnAppSwitchExpiryOrCancellation() async {
        var calls: [Bool] = []
        var focus = MacSelectionAccess.Focus.source
        let switched = await MacSelectionAccess.resolve(allowPrompt: true, context: { focus },
            check: { calls.append($0); return false }, wait: { focus = .changed })
        XCTAssertEqual(switched, .changed)
        XCTAssertEqual(calls, [false, true])
        let cancelled = await MacSelectionAccess.resolve(allowPrompt: true, context: { .source },
            check: { _ in false }, wait: { throw CancellationError() })
        XCTAssertEqual(cancelled, .changed)
        var prompts = 0
        let denied = await MacSelectionAccess.resolve(allowPrompt: true, context: { .source },
            check: { prompt in if prompt { prompts += 1 }; return false }, wait: {})
        XCTAssertEqual(denied, .unavailable)
        XCTAssertEqual(prompts, 1)
    }

    func testGrantedShortcutAndNativeApprovalNeverOpenSettings() async {
        for alreadyAuthorized in [true, false] {
            var ticks = 0
            var prompts = 0
            let decision = await MacSelectionAccess.resolve(
                allowPrompt: true, context: { ticks == 1 ? .systemPanel : .source },
                check: { prompt in
                    if prompt { prompts += 1 }
                    return alreadyAuthorized || ticks == 2
                },
                guide: .init(show: { _ in XCTFail("Unnecessary guide"); return false },
                             granted: { XCTFail("Already in source") }),
                wait: { ticks += 1 })
            XCTAssertEqual(decision, .ready)
            XCTAssertEqual(prompts, alreadyAuthorized ? 0 : 1)
            XCTAssertEqual(ticks, alreadyAuthorized ? 0 : 2)
        }
    }

    func testRepeatedShortcutCannotRetargetGuideToSettingsOrASystemPanel() {
        let me = ProcessInfo.processInfo.processIdentifier
        let source = me + 1
        let another = me + 2
        let settings = MacSelectionAccess.settingsBundleID
        func keepsWaiting(_ pid: pid_t?, _ id: String?, regular: Bool = true) -> Bool {
            MacSelectionAccess.isGuideRepeat(source: source, active: pid, bundleID: id, regular: regular)
        }
        XCTAssertTrue(keepsWaiting(source, "org.example.Editor"))
        XCTAssertTrue(keepsWaiting(another, settings))
        XCTAssertTrue(keepsWaiting(me, Bundle.main.bundleIdentifier))
        XCTAssertTrue(keepsWaiting(nil, nil, regular: false))
        XCTAssertTrue(keepsWaiting(another, "org.example.Panel", regular: false))
        XCTAssertFalse(keepsWaiting(another, "org.example.OtherEditor"))
        XCTAssertFalse(keepsWaiting(another, "org.example.Editor"))
    }

    func testSilentPermissionRequestAfterGuideOffersButtonWithoutLongWait() async {
        var ticks = 0
        var prompts = 0
        let result = await MacSelectionAccess.resolve(allowPrompt: true, context: { .source },
            check: { if $0 { prompts += 1 }; return false }, wait: { ticks += 1 })
        XCTAssertEqual(result, .unavailable)
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(ticks, 5)
    }

    func testSilentPromptOpensSettingsOnceAndResumesOnlyInOriginalApp() async {
        var ticks = 0
        var opened = 0
        var prompts = 0
        var returns = 0
        var focus = MacSelectionAccess.Focus.source
        let result = await MacSelectionAccess.resolve(
            allowPrompt: true, context: { focus }, check: { prompt in
                if prompt { prompts += 1 }
                XCTAssertNotEqual(focus, .systemPanel)
                return ticks >= 30
            }, guide: .init(show: { open in
                XCTAssertTrue(open)
                XCTAssertEqual(ticks, 5)
                opened += 1
                focus = .settings
                return true
            }, granted: {
                XCTAssertEqual(focus, .settings)
                returns += 1
            }), wait: {
                ticks += 1
                if ticks == 8 { focus = .systemPanel }
                if ticks == 32 { focus = .settings }
                if ticks == 38 { focus = .source }
            })
        XCTAssertEqual(result, .ready)
        XCTAssertEqual(ticks, 38)
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(returns, 1)
        XCTAssertEqual(prompts, 1)
    }

    func testSettingsWaitAbortsOnSwitchRefusalExpiryOrCancellation() async {
        for event in ["switch", "refused", "expiry", "cancel", "failedOpen"] {
            var ticks = 0
            var focus = MacSelectionAccess.Focus.source
            var attempts = 0
            let result = await MacSelectionAccess.resolve(
                allowPrompt: true, context: { focus }, check: { _ in false },
                guide: .init(show: { _ in
                    attempts += 1
                    focus = .settings
                    return event != "failedOpen"
                }, granted: { XCTFail("No access") }),
                wait: {
                    ticks += 1
                    guard ticks == 8 else { return }
                    switch event {
                    case "switch": focus = .changed
                    case "refused": focus = .source
                    case "cancel": throw CancellationError()
                    default: break
                    }
                })
            XCTAssertEqual(attempts, 1)
            XCTAssertEqual(result, event == "failedOpen" ? .unavailable : .changed)
            XCTAssertLessThanOrEqual(ticks, 365)
        }
    }

    func testSystemAlreadyOpenedSettingsAndRevokedAccessBeforeReturn() async {
        var focus = MacSelectionAccess.Focus.source
        var calls: [Bool] = []
        var tick = 0
        let result = await MacSelectionAccess.resolve(
            allowPrompt: true, context: { focus }, check: { _ in tick == 2 },
            guide: .init(show: { open in calls.append(open); return true },
                         granted: { focus = .source }),
            wait: { tick += 1; if tick == 1 { focus = .settings } })
        XCTAssertEqual(result, .changed)
        XCTAssertEqual(calls, [false])
    }

    func testSelectionGuideDoesNotTakeFocusAndCloses() throws {
        let before = NSApp.keyWindow
        let guide = MacSelectionGuide(target: "Kat Sample", cancel: {})
        defer { guide.dismiss() }
        XCTAssertTrue(guide.present(openSettings: false))
        let window = try XCTUnwrap(NSApp.windows.first { $0.identifier?.rawValue == "kat.selection.guide" })
        XCTAssertTrue(window.styleMask.contains(.nonactivatingPanel))
        XCTAssertGreaterThan(window.frame.height, 120)
        XCTAssertEqual(NSApp.keyWindow, before)
        guide.showGranted()
        XCTAssertEqual(NSApp.keyWindow, before)
        guide.dismiss()
        XCTAssertFalse(window.isVisible)
    }

    func testSelectionOptionsScopeTheCheckAndRequestToExactlyOneApp() throws {
        #if compiler(>=6.4.4)
        guard #available(macOS 27.3, *) else { throw XCTSkip("macOS 27.3 SDK required") }
        let app = "org.example.KatTestEditor"
        let key = kAXTrustedCheckOptionTargetBundleIdentifier as String
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        for prompt in [false, true] {
            let options = try XCTUnwrap(MacSelectionAccess.scopedOptions(bundleID: app, prompt: prompt))
            XCTAssertEqual(Set(options.keys), [key, promptKey])
            XCTAssertEqual(options[key] as? String, app)
            XCTAssertEqual(options[promptKey] as? Bool, prompt)
            let invalid: [String?] = [nil, "", "*", "com.foo.*", "a,b", "com.test\n", "com..test", " ",
                Bundle.main.bundleIdentifier, kAXTrustedCheckTargetAllApplications as String]
            for id in invalid {
                XCTAssertNil(MacSelectionAccess.scopedOptions(bundleID: id, prompt: prompt))
            }
        }
        #else
        XCTAssertFalse(MacSelectionAccess.supportsScopedRequests)
        XCTAssertNil(MacSelectionAccess.scopedOptions(bundleID: "org.example.KatTestEditor", prompt: true))
        #endif
    }

    func testServiceUsesOnlySuppliedTextAndLeavesRichPasteboardUntouched() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("Where is the station?", forType: .string)
        let richData = Data("{\\rtf1 Selected text}".utf8)
        item.setData(richData, forType: .rtf)
        board.writeObjects([item])
        let version = board.changeCount
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        let integration = model.integration
        defer { integration.cancel() }
        integration.showPermissionWarning(.selection)
        XCTAssertNil(integration.selectionAccessLabel, "No target means no app permission button")
        integration.requestAccessibility()
        var error: NSString?
        integration.translateSelection(board, userData: nil, error: &error)
        XCTAssertNil(error)
        XCTAssertEqual(integration.text, "Where is the station?")
        XCTAssertFalse(integration.needsAccessibility)
        XCTAssertFalse(integration.needsScreenCapture)
        XCTAssertNil(integration.message)
        XCTAssertEqual(board.changeCount, version)
        XCTAssertEqual(board.string(forType: .string), "Where is the station?")
        XCTAssertEqual(board.data(forType: .rtf), richData)
    }

    func testVoxPriorityForCompactMacAndIndexFallback() throws {
        let defaults = UserDefaults.standard
        let key = "deviceProbeResult"
        let oldProbe = defaults.object(forKey: key)
        let packages = PackageDownloadCoordinator.shared
        let oldAuto = packages.autoTranslation
        let oldSelection = packages.selectedTranslation
        let oldKeys = ["selectedTranslationModel", AutoTranslation.preferenceKey].map { ($0, defaults.object(forKey: $0)) }
        defer {
            packages.selectTranslation(oldSelection)
            packages.setAutoTranslation(oldAuto)
            for (name, value) in oldKeys { defaults.set(value, forKey: name) }
            defaults.set(oldProbe, forKey: key)
        }
        defaults.set(try JSONEncoder().encode(DeviceProbeResult(cpuGbps: 10, gpuGbps: 12, estimate9B: 1, strong: false)), forKey: key)
        packages.setAutoTranslation(true)
        XCTAssertTrue(packages.autoPrefersVox)
        XCTAssertTrue(packages.recommends(.voxNexus))
        XCTAssertEqual(packages.autoPlan(LanguageSetup(primaryID: "ru", targetIDs: ["fi", "en"])).models, [.voxNexus])
        XCTAssertEqual(packages.resolvedTranslation(source: .russian, target: .english), .voxNexus)
        XCTAssertNil(packages.translationURL(for: .index2B))
        XCTAssertTrue(packages.translationFiles(.index2B).isEmpty)
        XCTAssertFalse(packages.downloaders.contains { $0.model.id == RetiredTranslationModels.index2BID })
        XCTAssertFalse(OpusDirectionRoutes.languages.contains("uk"))
        XCTAssertNil(OpusDirectionRoutes.route("uk", "fi"))
        XCTAssertNil(OpusDirectionRoutes.route("fi", "uk"))
        XCTAssertEqual(OpusDirectionRoutes.all.filter(\.hosted).count, 14)
        XCTAssertEqual(OpusDirectionRoutes.languages.count, 34)
        for (src, dst, name) in [("ru","fi","zle-fi"),("fi","ru","fi-zle"),("fi","en","fi-en"),("en","fi","en-fi")] {
            let from = try XCTUnwrap(SpeechLanguage(rawValue: src)), to = try XCTUnwrap(SpeechLanguage(rawValue: dst))
            let pack = try XCTUnwrap(packages.direction(from, to))
            XCTAssertEqual(pack.route.direction, name)
            XCTAssertTrue(pack.route.hosted)
            XCTAssertEqual(pack.route.parts.count, 5)
            XCTAssertTrue(pack.route.parts.allSatisfy {
                $0.remoteURL.absoluteString == "https://github.com/etcusr/kat-translator/releases/download/opus-fi-ct2-int8-v1/" + $0.path.replacingOccurrences(of: "/", with: "-")
            })
            let reuseIndex = pack.directory == nil && packages.translationURL(for: .index9B) != nil
            let expected: TranslationModel = reuseIndex ? .index9B : .opusDirections
            XCTAssertEqual(packages.modelForPair(source: from, target: to), expected)
            let plan = packages.autoPlan(LanguageSetup(primaryID: src, targetIDs: [dst]))
            XCTAssertEqual(plan.models, reuseIndex ? [.index9B] : [])
            XCTAssertEqual(plan.directions.map(\.id), reuseIndex ? [] : [pack.id])
            if reuseIndex || pack.directory != nil {
                XCTAssertEqual(try XCTUnwrap(packages.translationResolver)(from, to).model, expected)
            } else {
                XCTAssertThrowsError(try XCTUnwrap(packages.translationResolver)(from, to))
            }
        }
        XCTAssertEqual(packages.modelForPair(source: .russian, target: .lang_kk), .index9B)
        XCTAssertEqual(try XCTUnwrap(packages.translationResolver)(.english, .russian).model, .voxNexus)
        packages.setAutoTranslation(false)
        packages.selectTranslation(.index9B)
        XCTAssertFalse(packages.prefersVox)
        XCTAssertNil(packages.translationResolver)
        packages.selectTranslation(.index2B)
        XCTAssertEqual(packages.selectedTranslation, .index9B)
        packages.selectTranslation(.voxNexus)
        XCTAssertTrue(packages.prefersVox)
        XCTAssertEqual(try XCTUnwrap(packages.translationResolver)(.english, .russian).model, .voxNexus)
        XCTAssertEqual(packages.selectedTranslation, .voxNexus)
        defaults.set(try JSONEncoder().encode(DeviceProbeResult(cpuGbps: 100, gpuGbps: 200, estimate9B: 20, strong: true)), forKey: key)
        XCTAssertEqual(packages.modelForPair(source: .russian, target: .english), .voxNexus)
        packages.setAutoTranslation(true)
        if packages.strongDevice {
            XCTAssertEqual(packages.autoPlan(LanguageSetup(primaryID: "ru", targetIDs: ["fi", "en"])).models, [.index9B])
            if packages.translationURL(for: .index9B) != nil {
                XCTAssertEqual(packages.modelForPair(source: .russian, target: .english), .index9B)
            }
        }
    }

    func testExternalTextIgnoresLegacyShortcutLanguage() {
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        let previous = model.languages
        let defaults = UserDefaults.standard
        let key = "quickTranslationTarget"
        let oldTarget = defaults.object(forKey: key)
        defer {
            model.integration.cancel()
            model.languages = previous
            if let oldTarget { defaults.set(oldTarget, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        let pair = LanguageSelection(sourceID: "ru", targetID: "en")
        model.languages = pair
        for stale in ["ru", "de", "invalid", ""] {
            defaults.set(stale, forKey: key)
            model.integration.accept("Добрый день.")
            XCTAssertTrue(model.integration.working)
            XCTAssertEqual(model.languages, pair)
            XCTAssertEqual(defaults.string(forKey: "translationTarget"), "en")
            model.integration.cancel()
        }
    }
    func testExternalTextFollowsMainTargetAcrossRequests() async throws {
        let pipeline = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let defaults = UserDefaults.standard
        let saved = model.languages
        defer { model.integration.cancel(); model.languages = saved }
        await model.packages.restore()
        await pipeline.prepare(PipelineFiles(asr: nil, translation: FileManager.default.temporaryDirectory, voices: [:], translationModel: .index9B), memorySaving: false)
        let pair = LanguageSelection(sourceID: "ru", targetID: "en", automaticRequested: false)
        model.languages = pair
        model.integration.accept("Добрый день.")
        XCTAssertEqual(model.languages, pair)
        XCTAssertEqual(defaults.string(forKey: "translationTarget"), "en")
        model.integration.activateRequestedText()
        for _ in 0..<200 where model.integration.working { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.integration.working)
        XCTAssertNil(pipeline.textFields.error)
        XCTAssertEqual(pipeline.textFields.resolvedSource, .russian)
        XCTAssertEqual(pipeline.textFields.translatedText, "Translated: Добрый день.")
        XCTAssertEqual(model.languages, pair)

        for next in [LanguageSelection(sourceID: "en", targetID: "ru"),
                     LanguageSelection(sourceID: "ru", targetID: "fr", automaticRequested: true)] {
            model.languages = next
            model.integration.accept("A second selection")
            XCTAssertTrue(model.integration.working)
            XCTAssertEqual(model.languages, next)
            XCTAssertEqual(defaults.string(forKey: "translationTarget"), next.targetID)
            model.integration.cancel()
            XCTAssertEqual(model.languages, next)
        }
        await pipeline.unload()
    }
    func testPermissionRefreshRemovesOnlyGrantedPermissionNotice() {
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        let integration = model.integration
        defer { integration.cancel() }
        for permission: MacIntegration.Permission in [.selection, .screen] {
            integration.showPermissionWarning(permission)
            XCTAssertNotNil(integration.message)
            integration.applyPermissionStatus(accessibility: permission == .screen, screenCapture: permission == .selection)
            XCTAssertNotNil(integration.message, "Granting a different permission must not hide the notice")
            integration.applyPermissionStatus(accessibility: true, screenCapture: true)
            XCTAssertNil(integration.message)
            XCTAssertFalse(integration.needsAccessibility); XCTAssertFalse(integration.needsScreenCapture)
        }
        integration.message = "Independent translation error"
        integration.applyPermissionStatus(accessibility: true, screenCapture: true)
        XCTAssertEqual(integration.message, "Independent translation error")
    }
    func testShortcutPersistenceDisablingAndConflicts() throws {
        let name = "shortcut-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = MacShortcutSettings(defaults: defaults)
        XCTAssertEqual(settings.shortcut(for: .submit)?.keyCode, 36)
        let chosen = MacShortcut(keyCode: 40, modifiers: [.control, .shift], character: "k")
        XCTAssertNil(settings.set(chosen, for: .submit))
        XCTAssertEqual(MacShortcutSettings(defaults: defaults).shortcut(for: .submit), chosen)
        XCTAssertNotNil(settings.set(chosen, for: .selectedText))
        XCTAssertNil(settings.set(nil, for: .submit))
        XCTAssertNil(MacShortcutSettings(defaults: defaults).shortcut(for: .submit))
        XCTAssertNil(settings.set(chosen, for: .selectedText))
        XCTAssertNotNil(settings.set(MacShortcut(keyCode: 12, modifiers: .command, character: "q"), for: .screenRegion))
        XCTAssertNotNil(settings.set(MacShortcut(keyCode: 0, modifiers: [], character: "a"), for: .selectedText))
        settings.reset()
        XCTAssertEqual(settings.shortcut(for: .submit)?.keyCode, 36)
        XCTAssertEqual(settings.shortcut(for: .selectedText), MacShortcutAction.selectedText.defaultShortcut)
    }
    func testOptionDigitDefaultsDoNotLimitCustomModifierCount() throws {
        let name = "shortcut-count-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = MacShortcutSettings(defaults: defaults)
        let actions: [MacShortcutAction] = [.selectedText, .screenRegion, .clipboardText]
        XCTAssertEqual(MacShortcutAction.allCases.filter(\.global), actions)
        for (index, action) in actions.enumerated() {
            XCTAssertEqual(action.defaultShortcut.modifiers, .option)
            XCTAssertEqual(settings.shortcut(for: action)?.label, "⌥" + String(index + 1))
            // Enabled OS assignments are user-specific and may conflict with any default.
        }
        for modifiers: NSEvent.ModifierFlags in [[.control, .option, .command], [.control, .option, .command, .shift]] {
            let shortcut = MacShortcut(keyCode: 40, modifiers: modifiers, character: "k")
            XCTAssertNil(settings.set(shortcut, for: .selectedText))
            XCTAssertEqual(MacShortcutSettings(defaults: defaults).shortcut(for: .selectedText), shortcut)
        }
    }
    func testNativeEditingCommandsCannotBecomeSubmitShortcuts() throws {
        let settings = MacShortcutSettings(defaults: UserDefaults(suiteName: "kat-reserved-" + UUID().uuidString)!)
        for (code, modifiers, character): (UInt16, NSEvent.ModifierFlags, String) in [
            (6, [.command, .shift], "z"), (123, .option, "x"), (123, [.command, .shift], "x"),
            (51, .option, "x"), (0, .control, "a"), (9, [.command, .option, .shift], "v")
        ] { XCTAssertNotNil(settings.validationError(MacShortcut(keyCode: code, modifiers: modifiers, character: character), for: .submit)) }
        XCTAssertNil(settings.validationError(MacShortcut(keyCode: 40, modifiers: [.control, .option, .shift, .command], character: "k"), for: .submit))
    }
    func testTemporaryAudioCleanupPreservesPersistentHistoryAndOtherFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["KatTextSpeech", "KatSpeechReplay", "KatTextShare", "KatShare", "HistoryExports", "History", "Unrelated"] {
            let directory = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data([1, 2]).write(to: directory.appendingPathComponent("audio.m4a"))
        }
        TemporarySpeechFiles.removeExports(in: root)
        for name in ["KatTextSpeech", "KatSpeechReplay", "KatTextShare", "KatShare", "HistoryExports"] { XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path)) }
        for name in ["History", "Unrelated"] { XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).appendingPathComponent("audio.m4a").path)) }
    }
    func testSharePayloadContainsTextAndAudioTogether() {
        let url = URL(fileURLWithPath: "/fixture.m4a")
        let items = MacSharePresenter.items(text: "Translated text", file: url)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first as? String, "Translated text")
        XCTAssertEqual(items.last as? URL, url)
        XCTAssertEqual(MacSharePresenter.items(text: "Text only", file: nil).count, 1)
    }
    func testCaptureRectangleUsesLocalCoordinatesAndClipsToDisplay() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
        XCTAssertEqual(ScreenRegionCapture.clampedRect(from: CGPoint(x: 500, y: 300), to: CGPoint(x: 100, y: 20), bounds: bounds), CGRect(x: 100, y: 20, width: 400, height: 280))
        XCTAssertEqual(ScreenRegionCapture.clampedRect(from: CGPoint(x: 500, y: 300), to: CGPoint(x: 1200, y: 800), bounds: bounds), CGRect(x: 500, y: 300, width: 500, height: 400))
    }
    func testRegistrationConflictSuspensionAndRelease() throws {
        let name = "shortcut-registration-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = MacShortcutSettings(defaults: defaults)
        for action in MacShortcutAction.allCases { settings.set(nil, for: action) }
        let key = MacShortcut(keyCode: 40, modifiers: [.control, .option, .shift, .command], character: "k")
        XCTAssertNil(settings.set(key, for: .selectedText))
        var occupied: EventHotKeyRef?
        XCTAssertEqual(RegisterEventHotKey(UInt32(key.keyCode), key.carbonModifiers, EventHotKeyID(signature: 0x54455354, id: 99), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &occupied), noErr)
        let hotkeys = MacGlobalHotkeys(settings: settings)
        defer { hotkeys.stop(); if let occupied { UnregisterEventHotKey(occupied) } }
        hotkeys.start(); hotkeys.reload()
        XCTAssertNotNil(settings.registrationErrors[.selectedText])
        if let occupied { UnregisterEventHotKey(occupied) }; occupied = nil
        hotkeys.reload(); XCTAssertTrue(settings.registrationErrors.isEmpty)
        settings.recordingAction = .selectedText; hotkeys.reload()
        XCTAssertEqual(RegisterEventHotKey(UInt32(key.keyCode), key.carbonModifiers, EventHotKeyID(signature: 0x54455354, id: 99), GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &occupied), noErr)
        hotkeys.stop(); hotkeys.reload() // A queued Combine reload must not register after stop.
        XCTAssertTrue(settings.registrationErrors.isEmpty)
    }
    func testExternalTextPreservesManualSourceAndSameLanguageTarget() async throws {
        let pipeline = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let oldLanguages = model.languages
        defer { model.languages = oldLanguages; model.integration.cancel() }
        await model.packages.restore()
        await pipeline.prepare(PipelineFiles(asr: nil, translation: FileManager.default.temporaryDirectory, voices: [:], translationModel: .index9B), memorySaving: false)
        model.languages = LanguageSelection(sourceID: "en", targetID: "fr", automaticRequested: false)
        model.integration.accept("12345") // Auto cannot reliably identify this input.
        XCTAssertEqual(model.languages.runtimeTarget, .french)
        model.integration.activateRequestedText()
        for _ in 0..<200 where model.integration.working { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.integration.working)
        XCTAssertNil(pipeline.textFields.error)
        XCTAssertFalse(model.languages.automaticRequested)
        XCTAssertEqual(pipeline.textFields.resolvedSource, .english)
        XCTAssertEqual(pipeline.textFields.translatedText, "Translated: 12345")
        model.languages = LanguageSelection(sourceID: "ru", targetID: "ru", automaticRequested: false)
        model.integration.accept("12345")
        model.integration.activateRequestedText()
        for _ in 0..<200 where model.integration.working { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(pipeline.textFields.error)
        XCTAssertEqual(pipeline.textFields.resolvedSource, .russian)
        XCTAssertEqual(pipeline.textFields.translatedText, "12345")
        await pipeline.unload()
    }
    func testExternalTextWaitsForRecognitionPreparationAndReleasesIt() async throws {
        let asr = SuspendedIntegrationASR()
        let pipeline = ConversationPipeline(asr: asr, translator: SlowIntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let oldLanguages = model.languages
        defer { model.languages = oldLanguages; model.integration.cancel() }
        model.languages = LanguageSelection(sourceID: "en", targetID: "ru", automaticRequested: false)
        await model.packages.restore()
        let url = FileManager.default.temporaryDirectory
        await pipeline.prepare(PipelineFiles(asr: url, translation: url, voices: [:], translationModel: .index9B), memorySaving: false, resultMode: .text)
        let warm = Task { await pipeline.setRecognitionNeeded(true, source: .english) }
        for _ in 0..<200 where !(await asr.loading) { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(pipeline.isPreparingRecognition)
        model.integration.accept("The library opens at nine.")
        XCTAssertTrue(model.integration.working)
        XCTAssertEqual(model.inputMode, .text)
        model.integration.activateRequestedText()
        await Task.yield()
        XCTAssertTrue(pipeline.textFields.sourceText.isEmpty)
        await asr.resolveLoad(); await warm.value
        for _ in 0..<300 where pipeline.textFields.sourceText.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(pipeline.textFields.sourceText, "The library opens at nine.")
        let unloaded = await asr.unloaded
        XCTAssertTrue(unloaded); XCTAssertFalse(pipeline.isRecognitionReady)
        XCTAssertTrue(model.integration.unavailable, "Active translation must still reject another request")
        model.cancel()
        for _ in 0..<300 where model.integration.working { try await Task.sleep(for: .milliseconds(5)) }
        await pipeline.unload()
    }
    func testServicesRoutesToMainTextAndRejectsBusyRequests() async throws {
        let pipeline = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let oldLanguages = model.languages
        defer { model.languages = oldLanguages; model.integration.cancel() }
        model.languages = LanguageSelection(sourceID: "en", targetID: "ru", automaticRequested: true)
        await model.packages.restore()
        await pipeline.prepare(PipelineFiles(asr: nil, translation: FileManager.default.temporaryDirectory, voices: [:], translationModel: .index9B), memorySaving: false)
        let integration = model.integration
        var mainOpened = 0
        integration.showMain = { mainOpened += 1 }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let generalChangeCount = NSPasteboard.general.changeCount
        var error: NSString?
        integration.translateSelection(board, userData: nil, error: &error)
        XCTAssertNotNil(error); XCTAssertEqual(integration.text, "")
        board.setString("The library opens at nine.", forType: .string); error = nil
        integration.translateSelection(board, userData: nil, error: &error)
        XCTAssertNil(error); XCTAssertTrue(integration.working); XCTAssertEqual(mainOpened, 1)
        XCTAssertEqual(integration.textRequestID, 1)
        integration.accept("Must not replace the pending source")
        XCTAssertEqual(integration.text, "The library opens at nine.")
        XCTAssertEqual(integration.textRequestID, 1)
        XCTAssertTrue(model.languages.automaticActive(in: .text))
        XCTAssertEqual(model.languages.runtimeTarget, .russian)
        // The main view starts the request after selecting its Text tab.
        integration.activateRequestedText()
        for _ in 0..<200 where integration.working { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(integration.working)
        XCTAssertEqual(pipeline.textFields.sourceText, integration.text)
        XCTAssertFalse(pipeline.textFields.translatedText.isEmpty)
        XCTAssertTrue(pipeline.quickFields.translatedText.isEmpty)
        XCTAssertEqual(pipeline.activeMode, .text)
        XCTAssertFalse(model.externalOperation)
        XCTAssertEqual(NSPasteboard.general.changeCount, generalChangeCount)
        integration.accept("Cancel before the main window appears")
        model.cancel(); integration.activateRequestedText()
        XCTAssertFalse(integration.working); XCTAssertFalse(model.externalOperation)
        XCTAssertTrue(pipeline.textFields.translatedText.isEmpty)
        await pipeline.unload()
    }
    func testMainTextRequestLeavesImageAndCancellationReleasesControls() async throws {
        let pipeline = ConversationPipeline(asr: IntegrationASR(), translator: SlowIntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let oldLanguages = model.languages
        defer { model.languages = oldLanguages; model.integration.cancel() }
        // Fix both sides of the pair; saved equal languages bypass translation entirely.
        model.languages = LanguageSelection(sourceID: "en", targetID: "ru", automaticRequested: false)
        await model.packages.restore()
        model.camera = CameraModel(packages: model.packages, backend: IntegrationMT())
        await model.openCamera()
        await pipeline.prepare(PipelineFiles(asr: nil, translation: FileManager.default.temporaryDirectory, voices: [:], translationModel: .index9B), memorySaving: false)
        model.integration.accept("The library is open.")
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 1000, height: 820), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ConversationView(model: model))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        for _ in 0..<300 where model.usingCamera || !pipeline.isBusy || pipeline.activeMode != .text { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.usingCamera)
        XCTAssertTrue(model.integration.working)
        model.cancel()
        for _ in 0..<300 where model.integration.working { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.integration.working); XCTAssertFalse(model.externalOperation)
        XCTAssertFalse(model.usingCamera, "The shortcut now leaves Image and stays in Text")
        XCTAssertEqual(pipeline.activeMode, .text)
        await pipeline.unload()
    }
    func testScreenImageHandoffOpensImageBeforeOCRAndPreservesText() async throws {
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        await model.packages.restore()
        let oldSource = UserDefaults.standard.object(forKey: "translationSource")
        let oldTarget = UserDefaults.standard.object(forKey: "translationTarget")
        let oldAuto = UserDefaults.standard.object(forKey: "automaticLanguage")
        defer {
            for (key, value) in [("translationSource", oldSource), ("translationTarget", oldTarget), ("automaticLanguage", oldAuto)] {
                if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        let defaults = UserDefaults.standard
        model.languages = LanguageSelection(sourceID: "en", targetID: "en", automaticRequested: true)
        model.camera = CameraModel(packages: model.packages, backend: IntegrationMT())
        let picture = NSImage(size: NSSize(width: 900, height: 250), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("The library opens at nine." as NSString).draw(at: NSPoint(x: 30, y: 110), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
            return true
        }
        let data = try XCTUnwrap(picture.tiffRepresentation)
        // Capture may finish before the main window is recreated.
        model.requestScreenImage(data)
        XCTAssertTrue(model.importingScreenImage)
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 1000, height: 820), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ConversationView(model: model))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        for _ in 0..<2400 where !model.camera.translation.complete { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(model.usingCamera)
        XCTAssertTrue(model.camera.translation.complete, model.camera.error ?? "Image activation interrupted OCR")
        XCTAssertFalse(model.externalOperation)
        XCTAssertFalse(model.importingScreenImage)
        XCTAssertTrue(model.camera.translation.translated.map(\.original).joined().contains("library"))
        XCTAssertEqual(model.camera.source, .english)
        XCTAssertEqual(model.camera.target, .english)
        XCTAssertTrue(model.camera.automaticSource)
        XCTAssertTrue(model.languages.automaticRequested)
        XCTAssertEqual(model.languages.targetID, "en")
        XCTAssertEqual(defaults.string(forKey: "translationTarget"), "en")
        model.languages = LanguageSelection(sourceID: "en", targetID: "fr", automaticRequested: false)
        // A second capture while Image is already selected must still import.
        model.requestScreenImage(data)
        for _ in 0..<2400 where model.importingScreenImage || model.camera.recognizing || model.camera.translation.working { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(model.screenImageRequestID, 2)
        XCTAssertTrue(model.camera.translation.complete)
        XCTAssertEqual(model.camera.target, SpeechLanguage(rawValue: "fr"))
        XCTAssertFalse(model.camera.automaticSource)
        XCTAssertEqual(model.camera.source, .english)
        XCTAssertEqual(model.languages.targetID, "fr")
        XCTAssertEqual(defaults.string(forKey: "translationTarget"), "fr")
        XCTAssertEqual(AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())).languages.targetID, "fr")
        XCTAssertFalse(model.externalOperation)
        // A recreated main view must not reapply an old screenshot over a new text request.
        model.integration.accept("The museum is open today.")
        window.contentView = NSHostingView(rootView: ConversationView(model: model))
        for _ in 0..<200 where model.integration.working { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(model.integration.working, "An old screenshot must not strand a new text request on Image")
        XCTAssertFalse(model.usingCamera)
        XCTAssertEqual(model.session.textFields.sourceText, "The museum is open today.")
        model.cancel()
        await model.closeCamera()
    }
    func testRegionCancellationCompletesOnlyOnceAndRestoresWindows() {
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 300, height: 200), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        var completions = 0
        let capture = ScreenRegionCapture()
        capture.begin { result in
            completions += 1
            if case .success(nil) = result {} else { XCTFail("Cancel must produce no image") }
        }
        capture.cancel(); capture.cancel()
        XCTAssertEqual(completions, 1)
        XCTAssertTrue(window.isVisible)
    }
    func testShortcutMatchingIgnoresCapsLockButPreservesModifiers() throws {
        let key = MacShortcut(keyCode: 36, modifiers: [], character: "\r")
        func event(_ code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: code))
        }
        XCTAssertTrue(key.matches(try event(36, .capsLock)))
        XCTAssertTrue(key.matches(try event(76, .numericPad)))
        XCTAssertFalse(key.matches(try event(36, .shift)))
    }
    // Activation without an outstanding request must not republish unchanged state.
    func testUnchangedPermissionPollDoesNotRedrawWindow() {
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        let integration = model.integration
        defer { integration.cancel() }
        integration.applyPermissionStatus(accessibility: true, screenCapture: true)
        var changes = 0
        let token = integration.objectWillChange.sink { _ in changes += 1 }
        for _ in 0..<5 { integration.refreshPermissions() }
        token.cancel()
        XCTAssertEqual(changes, 0, "an idle permission check should not redraw observers")
    }
    // Audit 22.10 (B7): only the running capture engine may finish a recording.
    func testUnrelatedEngineConfigurationChangeDoesNotFinishRecording() {
        let recorder = AudioRecorder()
        var finished = 0
        recorder.onLimit = { finished += 1 }
        XCTAssertFalse(recorder.engineConfigurationChanged(AVAudioEngine()))
        XCTAssertFalse(recorder.engineConfigurationChanged(nil))
        XCTAssertEqual(finished, 0)
    }
    // A service request without text cannot silently fall back to another pasteboard.
    func testNonTextServiceRequestPreservesTypeOrder() throws {
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let item = NSPasteboardItem()
        let types = ["com.example.kat.a", "com.example.kat.b", "com.example.kat.c", "com.example.kat.d", "com.example.kat.e", "com.example.kat.f"].map { NSPasteboard.PasteboardType(rawValue: $0) }
        for (index, type) in types.enumerated() { item.setData(Data("value \(index)".utf8), forType: type) }
        board.clearContents(); board.writeObjects([item])
        let original = try XCTUnwrap(board.pasteboardItems?.first?.types)
        let version = board.changeCount
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        var error: NSString?
        model.integration.translateSelection(board, userData: nil, error: &error)
        XCTAssertNotNil(error)
        XCTAssertTrue(model.integration.text.isEmpty)
        XCTAssertNil(model.integration.selectionAccessLabel)
        XCTAssertEqual(board.changeCount, version)
        XCTAssertEqual(board.pasteboardItems?.first?.types, original)
    }
    // Audit 22.10 (B28): the test host must not auto-load the owner's models while tests run.
    func testHostedTestsDisableAutomaticModelLoad() {
        XCTAssertTrue(KatMacApp.isHostingTests)
        XCTAssertNotNil(UserDefaults.standard.object(forKey: "automaticModelLoad"))
        XCTAssertFalse(UserDefaults.standard.bool(forKey: "automaticModelLoad"))
    }
    // Audit 22.10 (B29): stopping the OPUS worker is bounded, also when the worker ignores SIGTERM.
    func testOpusWorkerStopIsBoundedAndKills() throws {
        for script in ["exec sleep 30", "trap '' TERM; exec sleep 30"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", script]
            try process.run()
            usleep(300_000)
            let start = ProcessInfo.processInfo.systemUptime
            OpusGPUTranslationBackend.stop(process, grace: 0.5)
            XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 5, script)
            XCTAssertEqual(kill(process.processIdentifier, 0), -1, script)
        }
    }
    // Audit 22.10 (B25): cancel stops the request inside the OPUS worker and keeps the warm worker;
    // a worker that ignores cancel is killed after the grace period and replaced on the next request.

    func testOpusReadyBatchWireRetryCancellationAndReuse() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kat-opus-ready-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("fake_opus_ready.py")
        try """
        import sys, time
        import opus_gpu
        class Fake:
            stopped = staticmethod(lambda: False)
            seen = {}
            def count(self, request):
                return {"code": 0, "count": 480 if request["text"].lstrip().startswith("Large") else 3}
            def run(self, request):
                return {"code": 2} if self.stopped() else {"code": 0, "text": "ok " + request["text"], "device": "mps:0"}
            def run_batch(self, request):
                texts = request["texts"]
                assert 1 <= len(texts) <= 8
                assert sum(480 if text.startswith("Large") else 3 for text in texts) <= 960
                if texts == ["bad-count"]:
                    return {"code": 0, "items": []}
                end = time.monotonic() + 20
                while "slow" in texts and not self.stopped() and time.monotonic() < end:
                    time.sleep(0.01)
                if self.stopped():
                    return {"code": 2}
                rows = []
                for text in texts:
                    self.seen[text] = self.seen.get(text, 0) + 1
                    if text in ("Kept sentence.", "Last paragraph.", "Other block."):
                        assert self.seen[text] == 1, "Successful neighbours must not be generated twice"
                    rows.append({"code": 1} if text == "Retry words." else {"code": 0, "text": "ok " + text})
                return {"code": 0, "items": rows}
        opus_gpu.serve(Fake(), sys.stdin.buffer, sys.stdout)
        """.write(to: script, atomically: true, encoding: .utf8)
        let backend = OpusGPUTranslationBackend(script: script)
        try await backend.load(modelURL: folder)
        let pid = try XCTUnwrap(backend.workerProcessIdentifier)
        let result = try await backend.translateReady(texts: ["Retry words. Kept sentence.\n\nLast paragraph.", "Other block."],
            source: .english, target: .russian, progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(result.items.count, 2)
        XCTAssertTrue(result.items[0].text.hasSuffix("ok Kept sentence.\n\nok Last paragraph."))
        XCTAssertEqual(result.items[0].fragments, 4)
        XCTAssertEqual(result.items[1].text, "ok Other block.")
        let budget = try await backend.translateReady(texts: ["Large one.", "Large two.", "Large three."],
            source: .english, target: .russian, progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(budget.items.map(\.text), ["ok Large one.", "ok Large two.", "ok Large three."])
        do {
            _ = try await backend.translateReady(texts: ["bad-count"], source: .english, target: .russian,
                progress: { _, _ in }, completed: { _, _ in })
            XCTFail("Malformed item count was accepted")
        } catch PipelineError.inference {} catch { XCTFail("Wrong protocol error: \(error)") }
        let slow = Task { try await backend.translateReady(texts: ["slow", "Neighbour."], source: .english, target: .russian,
            progress: { _, _ in }, completed: { _, _ in }) }
        try await Task.sleep(nanoseconds: 300_000_000); slow.cancel()
        do { _ = try await slow.value; XCTFail("Batch cancellation ignored") }
        catch is CancellationError {} catch { XCTFail("Wrong cancellation: \(error)") }
        XCTAssertEqual(backend.workerProcessIdentifier, pid, "A cancelled batch must leave a synchronized worker reusable")
        let scalar = try await backend.translate(text: "Again.", source: .english, target: .russian)
        XCTAssertEqual(scalar.text, "ok Again.")
        let next = try await backend.translateReady(texts: ["Ready again."], source: .english, target: .russian,
            progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(next.items.first?.text, "ok Ready again.")
        XCTAssertEqual(backend.workerProcessIdentifier, pid)
        await backend.unload()
        XCTAssertNil(backend.workerProcessIdentifier)
    }

    func testOpusCancellationKeepsWarmWorker() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kat-opus-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("fake_opus.py")
        try """
        import sys, time
        import opus_gpu  # the bundled worker protocol, with a model-free engine
        class Fake:
            stopped = staticmethod(lambda: False)
            def count(self, request): return {"code": 0, "count": 3}
            def run(self, request):
                end = time.monotonic() + 20
                while request["text"] == "slow" and not self.stopped() and time.monotonic() < end: time.sleep(0.01)
                while request["text"] == "stuck" and time.monotonic() < end: time.sleep(0.01)
                return {"code": 2} if self.stopped() else {"code": 0, "text": "ok " + request["text"], "device": "mps:0"}
        opus_gpu.serve(Fake(), sys.stdin.buffer, sys.stdout)
        """.write(to: script, atomically: true, encoding: .utf8)
        let backend = OpusGPUTranslationBackend(script: script)
        try await backend.load(modelURL: folder)
        let first = try await backend.translate(text: "Hello.", source: .english, target: .russian)
        XCTAssertEqual(first.text, "ok Hello.")
        let pid = try XCTUnwrap(backend.workerProcessIdentifier)
        func cancelled(_ text: String) async throws -> TimeInterval {
            let task = Task { try await backend.translate(text: text, source: .english, target: .russian) }
            try await Task.sleep(nanoseconds: 500_000_000)
            let start = ProcessInfo.processInfo.systemUptime; task.cancel()
            do { _ = try await task.value; XCTFail("Cancellation ignored") } catch is CancellationError {} catch { XCTFail("Wrong cancellation: \(error)") }
            return ProcessInfo.processInfo.systemUptime - start
        }
        let slow = try await cancelled("slow"); XCTAssertLessThan(slow, 1)
        XCTAssertEqual(backend.workerProcessIdentifier, pid)
        let again = try await backend.translate(text: "Bye.", source: .english, target: .russian)
        XCTAssertEqual(again.text, "ok Bye.")
        XCTAssertEqual(backend.workerProcessIdentifier, pid)
        let stuck = try await cancelled("stuck"); XCTAssertLessThan(stuck, OpusGPUTranslationBackend.cancelGrace + 4)
        XCTAssertEqual(kill(pid, 0), -1)
        let replaced = try await backend.translate(text: "Again.", source: .english, target: .russian)
        XCTAssertEqual(replaced.text, "ok Again.")
        XCTAssertNotEqual(backend.workerProcessIdentifier, pid)
        await backend.unload()
        XCTAssertNil(backend.workerProcessIdentifier)
    }
    // Audit 22.10 (iOS M1): a scene activation while the retention slider passes "1 day" must not prune;
    // only limits confirmed by closing the settings apply.
    @MainActor func testHistoryRetentionAppliesOnlyConfirmedLimits() async throws {
        let suite = "history-retention-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite)); defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TranslationHistory(root: root)
        _ = try await store.save(original: "Two days old", translation: "Два дня назад", source: .english,
                                 now: Date().addingTimeInterval(-2 * 86_400), target: .russian)
        let history = HistoryModel(store: store, defaults: defaults)
        await history.refresh(); XCTAssertEqual(history.entries.count, 1)
        defaults.set(1.0, forKey: "historyTextDays")
        await history.refresh()
        XCTAssertEqual(history.entries.count, 1, "An intermediate slider value pruned history")
        defaults.set(30.0, forKey: "historyTextDays"); await history.confirmPolicy()
        XCTAssertEqual(history.entries.count, 1)
        defaults.set(1.0, forKey: "historyTextDays"); await history.confirmPolicy()
        XCTAssertEqual(history.entries.count, 0)
    }
    // Audit 22.10 (iOS M10): a failed GPU pass (app in background) is not saved as a CPU-only "weak" result.
    func testDeviceProbeDoesNotSaveFailedPass() {
        XCTAssertFalse(DeviceProbe.shouldSave(cpuGbps: 60, gpuGbps: -1, hasGPU: true))
        XCTAssertFalse(DeviceProbe.shouldSave(cpuGbps: -1, gpuGbps: 100, hasGPU: true))
        XCTAssertTrue(DeviceProbe.shouldSave(cpuGbps: 60, gpuGbps: 100, hasGPU: true))
        XCTAssertTrue(DeviceProbe.shouldSave(cpuGbps: 60, gpuGbps: -1, hasGPU: false))
    }
    // Audit 22.10 (iOS M12): OPUS direction routing now runs on the backend queue; keep its outcomes.
    func testOpusDirectionRoutingOnQueue() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kat-opus-routes-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let backend = OpusTranslationBackend()
        try await backend.load(modelURL: root, model: .opusDirections)
        let same = try await backend.translate(text: "Hello.", source: .english, target: .english)
        XCTAssertEqual(same.text, "Hello.")
        let readySame = try await backend.translateReady(texts: ["Hello.", "Again."], source: .english, target: .english,
            progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(readySame.items.map(\.text), ["Hello.", "Again."])
        do {
            _ = try await backend.translateReady(texts: ["Hello."], source: .english, target: .russian,
                progress: { _, _ in }, completed: { _, _ in })
            XCTFail("No installed direction for a ready request")
        } catch PipelineError.modelLanguageUnavailable {} catch { XCTFail("Wrong ready routing error: \(error)") }
        do { _ = try await backend.translate(text: "Hello.", source: .english, target: .russian); XCTFail("No installed direction") }
        catch PipelineError.modelLanguageUnavailable {} catch { XCTFail("Wrong error: \(error)") }
        await backend.unload()
    }
    // Audit 22.10 (iOS M7): conversion falling ~0.9 s behind (preview Whisper and MT on the CPU) must not fail the recording.
    func testRecordingSinkToleratesConversionBacklog() async throws {
        final class Flag: @unchecked Sendable {
            private let lock = NSLock(); private var value = false
            func set() { lock.lock(); value = true; lock.unlock() }
            var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        }
        let vad = try XCTUnwrap(Bundle.main.url(forResource: "silero_vad", withExtension: "onnx"))
        let detector = try SpeechActivityDetector(modelURL: vad, silenceSeconds: 30)
        let gate = DispatchSemaphore(value: 0), failed = Flag()
        // Reaching the 1 s limit blocks the conversion queue, so the remaining buffers queue up.
        let sink = RecordingSink(detector: detector, maxSeconds: 1, onLimit: { gate.wait() }, onFailure: { failed.set() })
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        for _ in 0..<44 {
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2048)); buffer.frameLength = 2048
            for index in 0..<2048 { buffer.floatChannelData![0][index] = 0 }
            sink.append(buffer)
        }
        XCTAssertFalse(failed.isSet, "About 20 queued buffers failed the recording")
        gate.signal()
        // Silent input completes as "no speech"; a backlog failure would throw the conversion error instead.
        do { _ = try await sink.finish(); XCTFail("Silence reported as speech") } catch PipelineError.noSpeech {}
    }
    // Audit 22.10 (iOS M8): the legacy transfer folder is the data root that holds History; it must stay in backups.
    func testLegacyTransferRootKeepsHistoryInBackups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kat-backup-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var folder = root; var values = URLResourceValues(); values.isExcludedFromBackup = true
        try folder.setResourceValues(values) // as left by older builds
        // Read the stored attribute: URL resource values may come from a process-wide cache.
        func excluded(_ url: URL) throws -> Bool? {
            getxattr(url.path, ModelDownloader.backupExclusionAttribute, nil, 0, 0, 0) >= 0
        }
        try ModelDownloader.prepareTransferRoot(root, dataRoot: root)
        XCTAssertEqual(try excluded(root), false, "History stays excluded from backups")
        let keyed = root.appendingPathComponent("Downloads/audit-model")
        try ModelDownloader.prepareTransferRoot(keyed, dataRoot: root)
        XCTAssertEqual(try excluded(keyed), true)
        XCTAssertEqual(try excluded(root), false)
    }
    // Audit 22.10 (macOS B13): Mac recording errors no longer name the phone.
    func testMacRecordingErrorsDoNotNameThePhone() {
        XCTAssertEqual(RecordingSink.backlogMessage, L10n.text("Mac не успевает обработать запись. Попробуйте снова."))
        XCTAssertFalse(RecordingSink.backlogMessage.contains("Телефон"))
        XCTAssertFalse(RecordingSink.backlogMessage.lowercased().contains("phone"))
    }
    // Audit 22.10 (B20): pasting an image file copied in Finder translates the file, not its icon.
    func testPastedFinderImageUsesFileInsteadOfIcon() throws {
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kat-paste-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("photo.png")
        let image = NSImage(size: NSSize(width: 8, height: 8)); image.lockFocus(); NSColor.red.setFill(); NSRect(x: 0, y: 0, width: 8, height: 8).fill(); image.unlockFocus()
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
        try png.write(to: file)
        let item = NSPasteboardItem()
        item.setString(file.absoluteString, forType: .fileURL)
        item.setData(Data("icon".utf8), forType: .tiff)
        board.clearContents(); board.writeObjects([item])
        XCTAssertEqual(try MacImagePasteboard.imageData(board), png)
    }
}

private actor IntegrationASR: ASRBackend {
    func load(modelURL: URL) async throws {}
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult { ASRResult(text: "Original", language: .english, processingSeconds: 0) }
    nonisolated func cancel() {}
    func unload() async {}
}
private actor SuspendedIntegrationASR: ASRBackend {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var loading = false
    private(set) var unloaded = false
    func load(modelURL: URL) async throws {
        loading = true
        await withCheckedContinuation { continuation = $0 }
    }
    func resolveLoad() { continuation?.resume(); continuation = nil }
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult { ASRResult(text: "Original", language: .english, processingSeconds: 0) }
    nonisolated func cancel() {}
    func unload() async { unloaded = true }
}
private actor IntegrationMT: TranslationBackend {
    func load(modelURL: URL) async throws {}
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        TranslationResult(text: "Translated: " + text, firstTokenSeconds: 0, processingSeconds: 0, fragments: 1)
    }
    nonisolated func cancel() {}
    func unload() async {}
}
private actor IntegrationSpeech: SpeechSynthesisBackend {
    func load(directory: URL, language: SpeechLanguage) async throws {}
    func synthesize(text: String) async throws -> SpeechPCM { SpeechPCM(samples: [0], sampleRate: 22050) }
    nonisolated func cancel() {}
    func unload() async {}
}
@MainActor private final class IntegrationPlayer: SpeechPlayback {
    func play(_ pcm: SpeechPCM) async throws {}
    func play(file: URL) async throws {}
    func stop() {}
    func pause() {}
    func resume() {}
    func setRate(_ rate: Float) {}
}

private actor SlowIntegrationMT: TranslationBackend {
    func load(modelURL: URL) async throws {}
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        try await Task.sleep(for: .seconds(3))
        return TranslationResult(text: "Slow translation", firstTokenSeconds: 0, processingSeconds: 3, fragments: 1)
    }
    nonisolated func cancel() {}
    func unload() async {}
}
