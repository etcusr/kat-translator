import XCTest
import SwiftUI
import AppKit
import AVFoundation
import Vision
import Combine
import OfflineCore
@testable import Kat_translator

final class MacRuntimeTests: XCTestCase {
    @MainActor func testMenuBarIconFillsItsSlotWithoutDockPadding() throws {
        let icon = KatMacApp.menuBarIcon
        XCTAssertEqual(icon.size, NSSize(width: 20, height: 20))
        XCTAssertFalse(icon.isTemplate)
        for scale in [1, 2] {
            let pixels = 20 * scale
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = icon.size
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            icon.draw(in: NSRect(origin: .zero, size: icon.size))
            NSGraphicsContext.restoreGraphicsState()
            let columns = (0..<pixels).filter { x in
                (0..<pixels).contains { y in
                    guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return c.alphaComponent > 0.45 && c.greenComponent > 0.28 && c.greenComponent > c.blueComponent * 1.25
                }
            }
            let width = try XCTUnwrap(columns.last) - XCTUnwrap(columns.first) + 1
            XCTAssertGreaterThanOrEqual(width, 14 * scale)
            XCTAssertLessThan(width, pixels)
        }
    }

    func testRecognitionTransferShowsResumeAndVerificationForMultipartDownloads() {
        let status = MacRecognitionTransfer.status
        XCTAssertEqual(status([.installed, .paused], false, false), .paused)
        XCTAssertEqual(status([.installed, .checking], true, false), .verifying)
        XCTAssertEqual(status([.installed, .installed], true, false), .verifying)
        XCTAssertEqual(status([.installed, .installed], false, false), .idle)
        XCTAssertEqual(status([.paused, .downloading], true, false), .active)
        XCTAssertEqual(status([.downloading], true, true), .managing)
        XCTAssertEqual(status([], false, false), .idle)
    }

    func testTransferFailureDoesNotExposeSystemDescriptionsOrLocations() {
        let synthetic = "https://example.invalid/private-fixture"
        let error = NSError(domain: NSURLErrorDomain, code: URLError.networkConnectionLost.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: "Raw system error " + synthetic,
                                       NSURLErrorFailingURLErrorKey: URL(string: synthetic)!])
        let restart = DownloadInterruption.message(error, canResume: false)
        let resume = DownloadInterruption.message(error, canResume: true)
        XCTAssertEqual(restart, L10n.text("Файл скачан не полностью. Попробуйте скачать модель заново."))
        XCTAssertEqual(resume, L10n.text("Загрузка прервана. Можно продолжить."))
        XCTAssertNotEqual(restart, resume)
        let receipt = DownloadInterruption.receiptFailure(error)
        XCTAssertTrue(receipt.contains(restart))
        for message in [restart, resume, receipt] {
            XCTAssertFalse(message.contains("Raw system error"))
            XCTAssertFalse(message.contains(synthetic))
        }
    }

    func testTransferFailureKeepsUsefulOfflineAndStorageReasons() {
        let offline = URLError(.notConnectedToInternet) as NSError
        XCTAssertTrue(DownloadInterruption.message(offline, canResume: false)
            .hasPrefix(L10n.text("Нет подключения к интернету")))
        let disk = CocoaError(.fileWriteOutOfSpace) as NSError
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
        for error in [disk, posix] {
            XCTAssertEqual(DownloadInterruption.message(error, canResume: false),
                           L10n.text("Недостаточно свободного места для модели."))
        }
    }

    @MainActor func testDownloadConsentAndCancellation() async throws {
        let suite = "download-consent-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = DownloadAccessSettings(defaults: defaults)
        let request = DownloadRequest(network: DownloadNetworkMonitor(fixedState: .cellular), settings: settings)
        let items = [DownloadAccessItem(id: "model", bytes: 5_780_000_000, phase: .idle, installed: false)]
        var started = 0
        await request.request(items) { started += 1 }
        XCTAssertEqual(request.prompt?.maximumBytes, 5_780_000_000)
        XCTAssertEqual(started, 0)
        request.confirm(allowCellular: false)
        XCTAssertNotNil(request.prompt)
        request.cancel(); request.didDismiss()
        XCTAssertEqual(started, 0)
        XCTAssertFalse(settings.allowCellular)
        await request.request(items) { started += 1 }
        request.confirm(allowCellular: true)
        XCTAssertNil(request.prompt)
        XCTAssertEqual(started, 0, "Wait for dismissal before starting or navigating")
        XCTAssertTrue(DownloadAccessSettings(defaults: defaults).allowCellular)
        request.didDismiss(); request.didDismiss()
        XCTAssertEqual(started, 1)
        // A previously granted permission still shows the size before a new costly transfer.
        await request.request(items) { started += 1 }
        XCTAssertNotNil(request.prompt)
        request.cancel(); request.didDismiss()
        XCTAssertEqual(started, 1)
    }
    /// Opt-in: real network download, SHA-256 check and install inside the running app's storage
    /// (the sandbox container in the Mac App Store configuration).
    @MainActor func testRealDownloadInstallsIntoAppStorage() async throws {
        guard ProcessInfo.processInfo.environment["KAT_REAL_DOWNLOAD_TEST"] == "1" else { throw XCTSkip("Opt-in network download") }
        let defaults = UserDefaults.standard
        let previousLiveIDs = defaults.object(forKey: "liveDownloadIDs")
        defer {
            if let previousLiveIDs { defaults.set(previousLiveIDs, forKey: "liveDownloadIDs") }
            else { defaults.removeObject(forKey: "liveDownloadIDs") }
        }
        let part = try XCTUnwrap(RecognitionPackages.definitions.first { $0.id == RecognitionCatalog.ultraID }?.parts.first { $0.path == "JointDecisionv3.mlmodelc/weights/weight.bin" })
        let item = ModelDownloader(model: ModelDescriptor(id: "sandbox-download-check-" + UUID().uuidString.lowercased(), title: "Sandbox download check", remoteURL: part.remoteURL, byteCount: part.byteCount, sha256: part.sha256))
        func cleanup() async throws {
            if item.installedURL != nil { await item.remove() } else { await item.cancel() }
            if FileManager.default.fileExists(atPath: item.transferRoot.path) {
                try FileManager.default.removeItem(at: item.transferRoot)
            }
        }
        do {
            await item.restore()
            XCTAssertNil(item.installedURL)
            item.start()
            let deadline = Date().addingTimeInterval(300)
            while item.installedURL == nil && Date() < deadline {
                XCTAssertFalse([.failed, .restartRequired].contains(item.state.phase), item.state.error ?? "transfer failed")
                if [.failed, .restartRequired].contains(item.state.phase) { break }
                try await Task.sleep(for: .milliseconds(200))
            }
            let installed = try XCTUnwrap(item.installedURL, "not installed: \(item.state.phase.rawValue)")
            XCTAssertTrue(installed.path.hasPrefix(ModelDownloader.root.path))
            print("SANDBOX_DOWNLOAD_OK bytes=\(part.byteCount) sandboxed=\(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil) root=\(ModelDownloader.root.path.contains("/Containers/"))")
        } catch {
            try await cleanup()
            throw error
        }
        try await cleanup()
    }
    /// Pair an online control with a test copy signed without network-client access.
    @MainActor func testNetworkAccessControl() async throws {
        let expectation = ProcessInfo.processInfo.environment["KAT_NETWORK_EXPECTATION"]
        guard expectation == "allowed" || expectation == "denied" else {
            throw XCTSkip("Opt-in sandbox network control")
        }
        let part = try XCTUnwrap(RecognitionPackages.definitions.first { $0.id == RecognitionCatalog.ultraID }?.parts.first { $0.path == "JointDecisionv3.mlmodelc/weights/weight.bin" })
        var request = URLRequest(url: part.remoteURL)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 15
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        do {
            let (_, rawResponse) = try await session.data(for: request)
            let response = try XCTUnwrap(rawResponse as? HTTPURLResponse)
            XCTAssertEqual(expectation, "allowed", "Network must be denied for the offline test copy")
            XCTAssertTrue((200..<400).contains(response.statusCode))
            print("KAT_NETWORK_CONTROL allowed status=\(response.statusCode) host=\(response.url?.host ?? "unknown")")
        } catch let error as URLError {
            XCTAssertEqual(expectation, "denied", "Online control failed: \(error)")
            XCTAssertTrue([.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost].contains(error.code), "Unexpected failure: \(error)")
            print("KAT_NETWORK_CONTROL denied code=\(error.code.rawValue)")
        }
    }

    @MainActor func testInstalledThaiSynthesis() async throws {
        guard ProcessInfo.processInfo.environment["KAT_SPEECH_INTEGRATION"] == "1" else {
            throw XCTSkip("Opt-in installed Thai voice")
        }
        let packages = PackageDownloadCoordinator.shared
        await packages.restore()
        let directory = try XCTUnwrap(packages.voiceDirectories[ModelCatalog.wayuVoice.id])
        var components = try XCTUnwrap(URLComponents(url: directory, resolvingAgainstBaseURL: false))
        components.fragment = "wayu:" + WayuVoice.defaultVoice.rawValue
        let speech = SherpaSpeechBackend()
        do {
            try await speech.load(directory: try XCTUnwrap(components.url), language: .thai)
            for text in ["สวัสดีค่ะ สบายดีไหมคะ?", "ราคา 250 บาท", "เรียก Grab"] {
                let pcm = try await speech.synthesize(text: text)
                XCTAssertEqual(pcm.sampleRate, 24000)
                XCTAssertGreaterThan(pcm.samples.count, 2400)
                XCTAssertTrue(pcm.samples.allSatisfy { $0.isFinite })
                XCTAssertGreaterThan(pcm.samples.map(abs).max() ?? 0, 0.001)
                print("KAT_MAC_WAYU samples=\(pcm.samples.count)")
            }
        } catch {
            await speech.unload()
            throw error
        }
        await speech.unload()
    }

    /// Opt-in for store-build checks: copy installed model folders (never History) from a direct
    /// build's data folder into this sandboxed app's container. APFS clones, so no extra space.
    func testSandboxSeedModels() throws {
        guard let source = ProcessInfo.processInfo.environment["KAT_SANDBOX_SEED_FROM"] else { throw XCTSkip("Opt-in sandbox seeding") }
        let root = ModelDownloader.root
        try SandboxTestStorage.validate(root: root, home: URL(fileURLWithPath: NSHomeDirectory()),
            bundleID: Bundle.main.bundleIdentifier, containerID: ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"])
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Downloads/<id>/transfer.json records which archives are installed; merge it per item.
        var items = ["Models", "RecognitionPackages", "TranslationPackages", "VoicePackages", "transfer.json"]
        let transfers = URL(fileURLWithPath: source).appendingPathComponent("Downloads")
        items += ((try? FileManager.default.contentsOfDirectory(atPath: transfers.path)) ?? []).map { "Downloads/" + $0 }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Downloads"), withIntermediateDirectories: true)
        for name in items {
            let from = URL(fileURLWithPath: source).appendingPathComponent(name), to = root.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: from.path), !FileManager.default.fileExists(atPath: to.path) else { continue }
            try FileManager.default.copyItem(at: from, to: to)
        }
        // Optional settings snapshot (`defaults export <direct bundle id>`), so state matches the direct build.
        if let plist = ProcessInfo.processInfo.environment["KAT_SANDBOX_SEED_DEFAULTS"],
           let values = NSDictionary(contentsOfFile: plist) as? [String: Any] {
            for (key, value) in values where !key.hasPrefix("NS") && !key.hasPrefix("Apple") { UserDefaults.standard.set(value, forKey: key) }
        }
        print("SANDBOX_SEEDED", (try? FileManager.default.contentsOfDirectory(atPath: root.path).sorted()) ?? [])
    }
    /// Opt-in: return the sandbox container to a first-launch state after store-build checks.
    func testSandboxResetContainerData() throws {
        guard ProcessInfo.processInfo.environment["KAT_SANDBOX_RESET"] == "1" else { throw XCTSkip("Opt-in sandbox reset") }
        let root = ModelDownloader.root
        try SandboxTestStorage.reset(root: root, home: URL(fileURLWithPath: NSHomeDirectory()),
            bundleID: Bundle.main.bundleIdentifier, containerID: ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"],
            clearDefaults: { UserDefaults.standard.removePersistentDomain(forName: SandboxTestStorage.bundleID) })
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertTrue(UserDefaults.standard.persistentDomain(forName: SandboxTestStorage.bundleID)?.isEmpty ?? true)
        print("SANDBOX_RESET_OK")
    }

    func testSandboxResetRejectsWrongContainerAndSymlink() throws {
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let home = fixture.appendingPathComponent("Library/Containers/app.kattranslator/Data")
        let root = home.appendingPathComponent("Library/Application Support/OfflineTranslator")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let marker = root.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: marker)
        var cleared = false
        for id in [nil, "org.openoffline.translator.mac", "app.kattranslator.extra"] as [String?] {
            XCTAssertThrowsError(try SandboxTestStorage.reset(root: root, home: home, bundleID: id,
                containerID: "app.kattranslator", clearDefaults: { cleared = true }))
        }
        XCTAssertThrowsError(try SandboxTestStorage.reset(root: root, home: home, bundleID: "app.kattranslator",
            containerID: nil, clearDefaults: { cleared = true }))
        XCTAssertThrowsError(try SandboxTestStorage.reset(root: root.deletingLastPathComponent(), home: home,
            bundleID: "app.kattranslator", containerID: "app.kattranslator", clearDefaults: { cleared = true }))
        let outside = fixture.appendingPathComponent("outside")
        try FileManager.default.moveItem(at: root, to: outside)
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: outside)
        XCTAssertThrowsError(try SandboxTestStorage.reset(root: root, home: home, bundleID: "app.kattranslator",
            containerID: "app.kattranslator", clearDefaults: { cleared = true }))
        XCTAssertEqual(try Data(contentsOf: outside.appendingPathComponent("keep.txt")), Data("keep".utf8))
        XCTAssertFalse(cleared)
    }

    func testSandboxResetPropagatesRemovalFailureAndChecksResult() throws {
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let home = fixture.appendingPathComponent("Library/Containers/app.kattranslator/Data")
        let root = home.appendingPathComponent("Library/Application Support/OfflineTranslator")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var cleared = false
        XCTAssertThrowsError(try SandboxTestStorage.reset(root: root, home: home, bundleID: "app.kattranslator",
            containerID: "app.kattranslator", remove: { _ in throw CocoaError(.fileWriteNoPermission) },
            clearDefaults: { cleared = true })) { error in
                XCTAssertEqual((error as NSError).code, CocoaError.fileWriteNoPermission.rawValue)
            }
        XCTAssertThrowsError(try SandboxTestStorage.reset(root: root, home: home, bundleID: "app.kattranslator",
            containerID: "app.kattranslator", remove: { _ in }, clearDefaults: { cleared = true }))
        XCTAssertFalse(cleared)
        try SandboxTestStorage.reset(root: root, home: home, bundleID: "app.kattranslator",
            containerID: "app.kattranslator", clearDefaults: { cleared = true })
        XCTAssertTrue(cleared)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        // An already empty test container is a successful, idempotent reset.
        try SandboxTestStorage.reset(root: root, home: home, bundleID: "app.kattranslator",
            containerID: "app.kattranslator", clearDefaults: {})
    }
    @MainActor func testDownloadOfflineAndUnmeteredPaths() async throws {
        let suite = "download-network-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = DownloadAccessSettings(defaults: defaults)
        let items = [DownloadAccessItem(id: "voice", bytes: 100_000_000, phase: .idle, installed: false)]
        for state: DownloadNetworkState in [.offline, .wifi, .wired, .expensive] {
            let request = DownloadRequest(network: DownloadNetworkMonitor(fixedState: state), settings: settings)
            var started = 0
            await request.request(items) { started += 1 }
            if state == .wifi || state == .wired {
                XCTAssertNil(request.prompt); XCTAssertEqual(started, 1)
            } else {
                XCTAssertNotNil(request.prompt); XCTAssertEqual(started, 0)
                request.confirm(allowCellular: true); request.didDismiss()
                XCTAssertEqual(started, state == .offline ? 0 : 1)
            }
        }
        let request = DownloadRequest(network: DownloadNetworkMonitor(fixedState: .offline), settings: settings)
        var localAction = false
        await request.request([]) { localAction = true }
        XCTAssertTrue(localAction, "Already installed packages need no connection")
        XCTAssertNil(request.prompt)
    }
    @MainActor func testInterruptedSetupCanCancelAndRetryWithoutStartingTwice() async throws {
        let suite = "download-retry-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = DownloadAccessSettings(defaults: defaults)
        let request = DownloadRequest(network: DownloadNetworkMonitor(fixedState: .expensive), settings: settings)
        let paused = DownloadAccessItem(id: "voice", bytes: 100_000_000, phase: .paused, installed: false)
        let installed = DownloadAccessItem(id: "translation", bytes: 362_850_848, phase: .installed, installed: true)
        var starts: [String] = []

        await request.request([paused, paused, installed]) { starts.append("cancelled") }
        let first = try XCTUnwrap(request.prompt)
        XCTAssertEqual(first.maximumBytes, paused.bytes)
        request.cancel()
        request.didDismiss()
        XCTAssertTrue(starts.isEmpty)
        XCTAssertFalse(settings.allowCellular)

        await request.request([paused, installed]) { starts.append("retry") }
        let second = try XCTUnwrap(request.prompt)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(second.maximumBytes, paused.bytes)
        request.confirm(allowCellular: true)
        await request.request([paused]) { starts.append("duplicate") }
        XCTAssertNil(request.prompt)
        XCTAssertTrue(starts.isEmpty)
        request.didDismiss()
        request.didDismiss()
        XCTAssertEqual(starts, ["retry"])
    }
    @MainActor func testDownloadWarningRendering() async throws {
        let request = DownloadRequest(network: DownloadNetworkMonitor(fixedState: .cellular))
        let host = NSHostingView(rootView: DownloadAccessPrompt(request: request, maximumBytes: 7_600_000_000))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 360), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(200))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: artifactURL("cellular-download/mac-warning.png"))
        let recognition = VNRecognizeTextRequest()
        recognition.recognitionLevel = .accurate; recognition.recognitionLanguages = ["en-US", "ru-RU"]
        try VNImageRequestHandler(cgImage: try XCTUnwrap(bitmap.cgImage)).perform([recognition])
        let text = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        XCTAssertTrue(text.contains("7.6") || text.contains("7,6"), text)
        XCTAssertTrue(text.contains("Download") || text.contains("Скачать"), text)
        XCTAssertTrue(text.contains("Cancel") || text.contains("Отмена"), text)
    }
    @MainActor func testVoiceCardsVisibleWhileAutomaticPlaybackStillFinishing() async throws {
        let player = VoiceCardTestPlayer()
        let pipeline = ConversationPipeline(asr: VoiceCardTestASR(), translator: VoiceCardTestMT(), speech: VoiceCardTestSpeech(), player: player)
        let model = AppModel(session: pipeline)
        await model.packages.restore()
        let url = FileManager.default.temporaryDirectory
        await pipeline.prepare(PipelineFiles(asr: url, translation: url, voices: [.english: url], translationModel: .index9B), memorySaving: false)
        model.finishing = true // finishRecording awaits the entire automatic playback.
        let host = NSHostingView(rootView: ConversationView(model: model).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 900), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.makeKeyAndOrderFront(nil)
        let job = Task { await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english, speakResult: true, inputMode: "fixture", thermal: "nominal") }
        defer { pipeline.cancel(); job.cancel(); model.finishing = false; window.close() }
        for _ in 0..<1000 {
            if player.continuation != nil { break }
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertTrue(pipeline.isSpeaking)
        try await Task.sleep(for: .milliseconds(250))
        func assertVisibleCards(_ name: String) throws {
            // Read actual rendered pixels: in-process SwiftUI accessibility proxies
            // do not expose their descendants through NSAccessibilityProtocol.
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let image = try XCTUnwrap(bitmap.cgImage)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: artifactURL("voice-playback-results/mac-\(name).png"))
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US", "ru-RU"]
            try VNImageRequestHandler(cgImage: image).perform([request])
            let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            XCTAssertTrue(text.contains("Your room is ready"), text)
            XCTAssertTrue(text.contains("Ваш номер готов"), text)
        }
        try assertVisibleCards("playing")
        pipeline.toggleSpeechPause()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(pipeline.isSpeechPaused)
        try assertVisibleCards("paused")
        pipeline.cancel(); await job.value
        XCTAssertEqual(pipeline.voiceFields.translatedText, "Your room is ready. Check in at eleven thirty.")
    }
    @MainActor func testDesktopResourceSampling() async throws {
        let monitor = ResourceMonitor()
        monitor.reset(); monitor.sample()
        XCTAssertNil(monitor.appCPU, "CPU needs two samples, never display an invented initial zero")
        try await Task.sleep(for: .milliseconds(250))
        monitor.sample()
        XCTAssertTrue((0...100).contains(try XCTUnwrap(monitor.appCPU)))
        XCTAssertTrue((0...100).contains(try XCTUnwrap(monitor.systemCPU)))
        XCTAssertGreaterThan(try XCTUnwrap(monitor.footprint), 0)
        XCTAssertGreaterThan(try XCTUnwrap(monitor.residentMemory), 0)
        XCTAssertGreaterThanOrEqual(monitor.peakFootprint, try XCTUnwrap(monitor.footprint))
        XCTAssertEqual(monitor.physicalMemory, ProcessInfo.processInfo.physicalMemory)
        XCTAssertNil(monitor.availableToApp, "The iOS allocation-budget metric is unavailable on Mac")
        XCTAssertGreaterThan(try XCTUnwrap(monitor.storageTotal), 0)
        XCTAssertLessThanOrEqual(try XCTUnwrap(monitor.storageFree), try XCTUnwrap(monitor.storageTotal))
    }
    @MainActor func testAirborneCatHasUnclippedDrawingSpace() throws {
        var motion = CatProgressMotion(progress: 0.4, now: 0)
        motion.advance(progress: 0.55, active: true, now: 0.4)
        motion.advance(progress: 0.6, active: true, now: 0.8)
        for width: CGFloat in [72, 160] {
            for degrees in stride(from: 0.0, through: 360, by: 30) {
                let headroom = width * 0.6
                let view = CatProgressDrawing(motion: motion, playfulLeap: sin(.pi * degrees / 360), playfulRotation: degrees, headroom: headroom)
                    .frame(width: width, height: width * 0.8 + headroom).background(Color.black)
                let renderer = ImageRenderer(content: view); renderer.scale = 1
                let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
                var top = image.pixelsHigh, bottom = 0, left = image.pixelsWide, right = 0
                for y in 0..<image.pixelsHigh {
                    for x in 0..<image.pixelsWide {
                        guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.greenComponent > 0.5 else { continue }
                        top = min(top, y); bottom = max(bottom, y); left = min(left, x); right = max(right, x)
                    }
                }
                XCTAssertGreaterThan(bottom, top, "Cat must be visible")
                XCTAssertGreaterThan(top, 1, "Airborne cat must not touch the Canvas ceiling at \(degrees) degrees")
                XCTAssertLessThan(bottom, image.pixelsHigh - 1)
                XCTAssertGreaterThan(left, 0)
                XCTAssertLessThan(right, image.pixelsWide - 1)
            }
        }
    }
    @MainActor func testResponsivePreparationRendering() throws {
        func render(_ size: CGSize) throws -> NSBitmapImageRep {
            let content = ModelPreparationView(checking: false, status: "Loading translation…", canCancel: false, cancel: {}, availableSize: size)
                .frame(width: size.width, height: size.height).background(Color.black)
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: content); renderer.scale = 1
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: artifactURL("responsive-preparation/render-\(Int(size.width)).png"))
            return bitmap
        }
        func greenBounds(_ image: NSBitmapImageRep) -> (width: Int, height: Int, count: Int) {
            var xs: [Int] = [], ys: [Int] = []
            for y in 0..<image.pixelsHigh {
                for x in 0..<image.pixelsWide {
                    guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.greenComponent > 0.65 && color.redComponent > 0.4 && color.blueComponent < 0.4 {
                        xs.append(x); ys.append(y)
                    }
                }
            }
            return ((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0), xs.count)
        }
        let small = try render(CGSize(width: 420, height: 500))
        let large = try render(CGSize(width: 1440, height: 900))
        let a = greenBounds(small), b = greenBounds(large)
        XCTAssertGreaterThan(a.count, 100)
        XCTAssertGreaterThan(b.width, a.width * 2)
        XCTAssertGreaterThan(b.height, a.height * 3 / 2)
        XCTAssertGreaterThan(b.count, a.count * 2)
        for image in [small, large] {
            for point in [(0, 0), (image.pixelsWide - 1, image.pixelsHigh - 1), (20, image.pixelsHigh / 2)] {
                let color = try XCTUnwrap(image.colorAt(x: point.0, y: point.1)?.usingColorSpace(.deviceRGB))
                XCTAssertLessThan(color.redComponent + color.greenComponent + color.blueComponent, 0.01)
            }
        }
    }
    @MainActor func testArchivedSpeechPlayerPauseResumeSpeedAndStop() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let history = TranslationHistory(root: root)
        let saved = try await history.save(original: "fixture", translation: "fixture", source: .russian, target: .english)
        let id = try XCTUnwrap(saved)
        try await history.appendAudio(SpeechPCM(samples: Array(repeating: 0, count: 22050), sampleRate: 22050), to: id)
        try await history.finishAudio(id)
        let file = try await history.copyAudio(id, into: root.appendingPathComponent("exports"))
        let player = SpeechPlayer()
        defer { player.stop() }
        player.setRate(2)
        player.pause()
        var completed = false
        let playback = Task { try await player.play(file: file); completed = true }
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertFalse(completed, "Playback must stay paused even after the full audio duration")
        player.resume()
        try await playback.value
        XCTAssertTrue(completed)
        player.stop()
        player.pause()
        let stopped = Task { try await player.play(file: file) }
        try await Task.sleep(for: .milliseconds(100))
        player.stop()
        do { try await stopped.value; XCTFail("Stop must cancel the pending file playback") }
        catch is CancellationError {} catch { throw error }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
    private var root: URL {
        // Source is apps/macos/tests/runtime/MacRuntimeTests.swift.
        (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    }
    private func artifactURL(_ relativePath: String) throws -> URL {
        let directory = ProcessInfo.processInfo.environment["KAT_RUNTIME_REPORT_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("kat-runtime-tests")
        let file = directory.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return file
    }
    private func transferFixture() -> ModelDescriptor {
        ModelDescriptor(id: "mac-restore-" + UUID().uuidString.lowercased(),
            title: "Test", remoteURL: URL(string: "https://example.invalid/fixture.bin")!,
            byteCount: 3, sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @MainActor func testIdleCatalogEntryStaysLocalUntilFirstImport() async throws {
        let model = transferFixture()
        let item = ModelDownloader(model: model)
        let fm = FileManager.default
        let root = item.transferRoot
        let record = root.appendingPathComponent("transfer.json")
        let fixture = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: fixture); try? fm.removeItem(at: root) }
        XCTAssertFalse(item.hasBackgroundSession)
        XCTAssertFalse(fm.fileExists(atPath: root.path))
        // Two callers must both see completed restoration.
        let first = Task { @MainActor in await item.restore(); return item.restored }
        let second = Task { @MainActor in await item.restore(); return item.restored }
        let ready = await (first.value, second.value)
        XCTAssertTrue(ready.0 && ready.1)
        XCTAssertEqual(item.state.phase, .idle)
        XCTAssertFalse(item.hasBackgroundSession)
        XCTAssertFalse(fm.fileExists(atPath: root.path))

        try Data("abc".utf8).write(to: fixture)
        await item.importFile(fixture)
        for _ in 0..<500 where item.state.phase == .checking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(item.state.phase, .installed, item.state.error ?? "")
        XCTAssertNotNil(item.installedURL)
        XCTAssertTrue(fm.fileExists(atPath: record.path))
        XCTAssertFalse(item.hasBackgroundSession)
        XCTAssertGreaterThanOrEqual(getxattr(root.path, ModelDownloader.backupExclusionAttribute, nil, 0, 0, 0), 0)

        // A previously installed model is readable without rewriting transfer.json.
        let stamp = Date(timeIntervalSince1970: 1_700_000_000)
        try fm.setAttributes([.modificationDate: stamp], ofItemAtPath: record.path)
        let reopened = ModelDownloader(model: model)
        await reopened.restore()
        XCTAssertEqual(reopened.installedURL, item.installedURL)
        XCTAssertEqual(reopened.state.phase, .installed)
        XCTAssertFalse(reopened.hasBackgroundSession)
        XCTAssertEqual(try fm.attributesOfItem(atPath: record.path)[.modificationDate] as? Date, stamp)

        // Installed assets are discovered independently of download metadata.
        try fm.removeItem(at: root)
        let recovered = ModelDownloader(model: model)
        await recovered.restore()
        XCTAssertEqual(recovered.installedURL, item.installedURL)
        XCTAssertEqual(recovered.state.phase, .installed)
        XCTAssertFalse(recovered.hasBackgroundSession)
        XCTAssertTrue(fm.fileExists(atPath: record.path))
        await recovered.remove()
        XCTAssertNil(recovered.installedURL)
        let idle = ModelDownloader(model: model)
        await idle.restore()
        XCTAssertEqual(idle.state.phase, .idle)
        XCTAssertEqual(idle.state.generation, recovered.state.generation)
        XCTAssertFalse(idle.hasBackgroundSession)
    }

    @MainActor func testInterruptedMacDownloadReattachesAndKeepsResumeData() async throws {
        let model = transferFixture()
        let fm = FileManager.default
        let root = ModelDownloader.root.appendingPathComponent("Downloads/" + model.id)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        var state = TransferState(expectedBytes: model.byteCount)
        state.start()
        let record = root.appendingPathComponent("transfer.json")
        let transfer: [String: Any] = [
            "state": try JSONSerialization.jsonObject(with: JSONEncoder().encode(state)),
            "taskID": 23, "allowCellular": false
        ]
        try JSONSerialization.data(withJSONObject: transfer).write(to: record)
        let resume = root.appendingPathComponent("resume.data")
        let bytes = Data("resume fixture".utf8)
        try bytes.write(to: resume)
        let item = ModelDownloader(model: model)
        XCTAssertTrue(item.hasBackgroundSession)
        await item.restore()
        XCTAssertEqual(item.state.phase, .paused)
        XCTAssertEqual(item.state.generation, state.generation)
        XCTAssertEqual(try Data(contentsOf: resume), bytes)
        let paused = ModelDownloader(model: model)
        await paused.restore()
        XCTAssertEqual(paused.state.phase, .paused)
        XCTAssertFalse(paused.hasBackgroundSession)
        XCTAssertEqual(try Data(contentsOf: resume), bytes)
    }

    @MainActor func testIndexDownloadCallbacksReuseVerifiedPackageAndRepairChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PackageStore(root: root.appendingPathComponent("Packages"))
        let file = PackageFile(path: "weights", byteCount: 3,
            sha256: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let package = ModelPackage(id: "test-index", archiveRoot: "test-index", files: [file])
        let source = root.appendingPathComponent("part.bin")
        let files = [file.path: source]
        let bytes = Data("abc".utf8)
        try bytes.write(to: source)
        let first = try await MacIndexPackage.resolveInstallation(in: store, package: package, files: files)
        XCTAssertTrue(first.didInstall)
        let installed = first.directory.appendingPathComponent(file.path)
        let repeated = try await MacIndexPackage.resolveInstallation(in: store, package: package, files: files)
        XCTAssertFalse(repeated.didInstall)
        XCTAssertEqual(repeated.directory, first.directory)
        try Data("xyz".utf8).write(to: installed, options: .atomic)
        let repaired = try await MacIndexPackage.resolveInstallation(in: store, package: package, files: files)
        XCTAssertTrue(repaired.didInstall)
        XCTAssertEqual(try Data(contentsOf: installed), bytes)
    }

    @MainActor func testFirstAutomaticRouteSurvivesRelaunchWithoutOverridingManualSelection() throws {
        let suite = "kat.auto.route." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        typealias Catalog = PackageDownloadCoordinator
        XCTAssertTrue(Catalog.automaticTranslationEnabled(in: defaults))
        Catalog.persistTranslation(.voxNexus, automatic: true, in: defaults)
        XCTAssertTrue(Catalog.automaticTranslationEnabled(in: defaults))
        XCTAssertEqual(defaults.string(forKey: "selectedTranslationModel"), TranslationModel.voxNexus.rawValue)
        Catalog.persistTranslation(.index9B, automatic: true, in: defaults)
        XCTAssertTrue(Catalog.automaticTranslationEnabled(in: defaults))
        defaults.set(false, forKey: AutoTranslation.preferenceKey)
        Catalog.persistTranslation(.index9B, automatic: false, in: defaults)
        XCTAssertFalse(Catalog.automaticTranslationEnabled(in: defaults))
        defaults.removeObject(forKey: AutoTranslation.preferenceKey)
        XCTAssertFalse(Catalog.automaticTranslationEnabled(in: defaults), "Keep explicit selections from older versions")
    }

    @MainActor func testAutoRoutingPublishesOnlyWhenModelChanges() throws {
        let packages = PackageDownloadCoordinator.shared
        let defaults = UserDefaults.standard
        let oldAuto = packages.autoTranslation
        let oldSelection = packages.selectedTranslation
        let oldKeys = ["selectedTranslationModel", AutoTranslation.preferenceKey].map { ($0, defaults.object(forKey: $0)) }
        defer {
            packages.selectTranslation(oldSelection)
            packages.setAutoTranslation(oldAuto)
            for (name, value) in oldKeys { defaults.set(value, forKey: name) }
        }
        packages.setAutoTranslation(true)
        packages.selectTranslation(.index9B)
        let bundled = try XCTUnwrap(CompactPack.bundledVoxURL)
        XCTAssertEqual(bundled, Bundle.main.url(forResource: VoxNexus.filename, withExtension: nil))
        let resolver = try XCTUnwrap(packages.translationResolver)
        let quick = try XCTUnwrap(packages.translationResolver(selectingModel: false))
        var updates: [TranslationModel] = []
        let observer = packages.$selectedTranslation.dropFirst().sink { updates.append($0) }
        defer { observer.cancel() }
        XCTAssertEqual(try quick(.english, .russian).model, .voxNexus)
        XCTAssertTrue(updates.isEmpty)
        XCTAssertEqual(try resolver(.english, .russian).model, .voxNexus)
        XCTAssertEqual(try resolver(.russian, .english).model, .voxNexus)
        XCTAssertEqual(updates, [.voxNexus])
    }

    @MainActor func testDraftLanguageSkipsManualInputAndCancelsSupersededWork() async throws {
        let automatic = LanguageSelection(automaticRequested: true)
        XCTAssertNil(MacDraftLanguageRequest("", languages: automatic))
        XCTAssertNil(MacDraftLanguageRequest("Hello", languages: LanguageSelection()))
        let stale = try XCTUnwrap(MacDraftLanguageRequest("Hello", languages: automatic))
        let task = Task { try await stale.detect() }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled detection must not assign a language")
        } catch is CancellationError {}
        let draft = "[20:14, 29.12.2026] Привет! https://example.com/next"
        let request = try XCTUnwrap(MacDraftLanguageRequest(draft, languages: automatic))
        let language = try await request.detect()
        XCTAssertEqual(language, .russian)
        XCTAssertEqual(request.text, draft)
        let pair = try XCTUnwrap(MacDraftLanguageRequest("Bonjour", languages: LanguageSelection(twoWay: true)))
        let outsidePair = try await pair.detect()
        XCTAssertNil(outsidePair)
        XCTAssertNotEqual(request, MacDraftLanguageRequest(draft, languages: LanguageSelection(twoWay: true)))
    }

    @MainActor func testEditedDraftDropsStaleTranslationAndKeepsVoiceResult() async throws {
        let pipeline = ConversationPipeline(asr: VoiceCardTestASR(), translator: VoiceCardTestMT(),
            speech: VoiceCardTestSpeech(), player: VoiceCardTestPlayer())
        let url = FileManager.default.temporaryDirectory
        await pipeline.prepare(PipelineFiles(asr: url, translation: url, voices: [:], translationModel: .index9B),
            memorySaving: false)
        await pipeline.run(audio: CapturedAudio(samples: [0.1]), source: .russian, target: .english,
            speakResult: false, inputMode: "fixture", thermal: "nominal")
        let voice = pipeline.voiceFields.translatedText
        XCTAssertFalse(voice.isEmpty)
        await pipeline.run(audio: nil, text: "Ваш номер готов", source: .russian, target: .english,
            speakResult: false, inputMode: "fixture", thermal: "nominal")
        XCTAssertTrue(pipeline.textFields.isCompletedTranslation)
        pipeline.invalidateEditedMacText(" Ваш номер готов ")
        XCTAssertFalse(pipeline.textFields.displayedTranslation.isEmpty)
        pipeline.invalidateEditedMacText("Ваш номер ещё не готов")
        XCTAssertTrue(pipeline.textFields.displayedTranslation.isEmpty)
        XCTAssertNil(pipeline.textFields.resolvedTarget)
        XCTAssertEqual(pipeline.latestCompletedTranslationMode, .voice)
        await pipeline.run(audio: nil, text: "12345", source: nil, target: .english,
            speakResult: false, inputMode: "fixture", thermal: "nominal")
        XCTAssertNotNil(pipeline.textFields.error)
        pipeline.invalidateEditedMacText("Доброе утро!")
        XCTAssertNil(pipeline.textFields.error)
        XCTAssertEqual(pipeline.voiceFields.translatedText, voice)
        await pipeline.unload()
    }

    @MainActor func testAutomaticDetectedTextSwitchesRealVoxAndIndexModels() async throws {
        guard ProcessInfo.processInfo.environment["KAT_AUTO_ROUTING_INTEGRATION"] == "1" else { throw XCTSkip("Opt-in installed VoxNexus and Index models") }
        let packages = PackageDownloadCoordinator.shared
        await packages.restore()
        let vox = try XCTUnwrap(packages.translationURL(for: .voxNexus))
        let index = try XCTUnwrap(packages.translationURL(for: .index9B))
        let pipeline = ConversationPipeline(asr: VoiceCardTestASR(), translator: RoutedTranslationBackend(),
            speech: VoiceCardTestSpeech(), player: VoiceCardTestPlayer())
        await pipeline.prepare(PipelineFiles(asr: nil, translation: vox, voices: [:], translationModel: .voxNexus,
            translationResolver: { source, target in
                let model = try XCTUnwrap(AutoTranslation.resolve(source: source, target: target, strongDevice: false,
                    installed: { [.voxNexus, .index9B].contains($0) }))
                return TranslationInstallation(model: model, url: model == .voxNexus ? vox : index)
            }), memorySaving: false, resultMode: .text, deferUntilTextDetection: true)
        XCTAssertTrue(pipeline.isReady, pipeline.error ?? "Preparation failed")
        for (text, language, expectedModel) in [
            ("Juna Berliiniin lähtee huomenna klo 07:45.", SpeechLanguage.lang_fi, TranslationModel.index9B),
            ("Поезд до Москвы отправится завтра в 07:45.", .russian, .voxNexus)
        ] {
            await pipeline.run(audio: nil, text: text, source: nil, target: .english, speakResult: false, inputMode: "test", thermal: "nominal")
            XCTAssertNil(pipeline.error)
            XCTAssertEqual(pipeline.resolvedSource, language)
            XCTAssertEqual(pipeline.samples.last?.translationModelID, expectedModel.rawValue)
            XCTAssertTrue(pipeline.translatedText.localizedCaseInsensitiveContains("train"), pipeline.translatedText)
            XCTAssertTrue(pipeline.translatedText.contains("07:45") || pipeline.translatedText.contains("7:45"), pipeline.translatedText)
            print("AUTO_REAL_MODEL", expectedModel.rawValue, pipeline.translatedText)
        }
        for (text, expected) in [("Juna on tyttäreni nimi.", "Juna"),
                                 ("Lumi peittää tiet ja pellot.", "snow"),
                                 ("Kuusi kasvaa pihalla.", "spruce")] {
            await pipeline.run(audio: nil, text: text, source: .lang_fi, target: .english,
                speakResult: false, inputMode: "test", thermal: "nominal")
            XCTAssertNil(pipeline.error)
            XCTAssertTrue(pipeline.translatedText.localizedCaseInsensitiveContains(expected), pipeline.translatedText)
        }
        await pipeline.unload()
    }
    /// Two known synthetic speech fixtures. No physical input or playback.
    @MainActor func testWhisperSegmentedRussianNumbersAndFinalPhrase() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["KAT_SEGMENTED_ASR"] == "1", let path = env["KAT_ASR_FIXTURES"] else {
            throw XCTSkip("Opt-in numbers-ru.aiff and short.aiff fixtures")
        }
        let packages = PackageDownloadCoordinator.shared
        await packages.restore()
        let asr = RoutedASRBackend()
        try await asr.load(modelURL: try XCTUnwrap(packages.whisper.installedURL))
        func read(_ name: String) throws -> [Float] {
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: path).appendingPathComponent(name))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
            try file.read(into: buffer)
            let normalizer = AudioNormalizer()
            return try normalizer.convert(buffer) + normalizer.finish()
        }
        let numbers = try read("numbers-ru.aiff")
        let tail = try read("short.aiff")
        let rate = 16_000
        XCTAssertTrue((23 * rate...24 * rate).contains(numbers.count))
        guard numbers.count <= 24 * rate else { await asr.unload(); return }
        let padded = numbers + Array(repeating: Float(0), count: 24 * rate - numbers.count)
        for audio in [padded, padded + tail] {
            var sizes: [Int] = []
            let worker = RecordingPreviewCoordinator(source: .russian, target: .english, snapshot: { range in
                XCTAssertLessThanOrEqual(range.count, DictationSegmenter.lookaheadSamples)
                return CapturedAudio(samples: Array(audio[range]))
            }, recognize: { pcm, _ in
                sizes.append(pcm.samples.count)
                return try await asr.transcribe(pcm, language: .russian)
            }, translate: { text, _, _ in
                TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)
            }, prepareSpeech: nil, publish: { _ in }, segmentMinimum: 12)
            let result = await worker.finish(end: audio.count)
            XCTAssertEqual(result.committedSamples, audio.count)
            XCTAssertEqual(sizes.reduce(0,+), audio.count)
            let text = result.sourceText.lowercased()
            print("SEGMENTED_WHISPER", sizes, text)
            for term in ["отел", "октябр", "завтрак", "сдач"] {
                XCTAssertTrue(text.contains(term), text)
            }
            if audio.count > padded.count { XCTAssertTrue(text.contains("сахар"), text) }
        }
        await asr.unload()
    }

    @MainActor func testNativeBackendsWithExistingModels() async throws {
        var report: [String: Any] = [:]
        let packages = PackageDownloadCoordinator.shared
        await packages.restore()
        let mt = RoutedTranslationBackend()
        try await mt.load(modelURL: try XCTUnwrap(packages.translationURL(for: .index9B), "Installed Mac MLX package required"), model: .index9B)
        let phrase = "Я приеду 15 октября в 23:30. Нужен номер на двоих на две ночи."
        let start = Date()
        let translation = try await mt.translate(text: phrase, source: .russian, target: .english)
        report["translation"] = translation.text; report["translationSeconds"] = Date().timeIntervalSince(start)
        XCTAssertFalse(translation.text.isEmpty)
        XCTAssertTrue(translation.text.contains("15"), translation.text)
        XCTAssertTrue(translation.text.contains("23:30") || translation.text.contains("11:30"), translation.text)
        await mt.unload()

        let asr = RoutedASRBackend()
        try await asr.load(modelURL: try XCTUnwrap(packages.recognition.ultra ?? packages.omnilingualDirectory ?? packages.whisper.installedURL))
        // Sandboxed store-build checks pass locations the container may read and write.
        let environment = ProcessInfo.processInfo.environment
        let fixtures = environment["KAT_ASR_FIXTURES"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent(".build/apple-asr/fixtures")
        let file = try AVAudioFile(forReading: fixtures.appendingPathComponent("short.aiff"))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let normalizer = AudioNormalizer()
        let audio = CapturedAudio(samples: try normalizer.convert(buffer) + normalizer.finish())
        let transcript = try await asr.transcribe(audio, language: .russian)
        report["transcription"] = transcript.text
        XCTAssertTrue(transcript.text.lowercased().contains("сахар"), transcript.text)
        await asr.unload()

        let tts = SherpaSpeechBackend()
        try await tts.load(directory: try XCTUnwrap(packages.voiceDirectories[ModelCatalog.englishVoice.id] ?? packages.voiceDirectories.first { $0.key.contains("en_US") }?.value), language: .english)
        let pcm = try await tts.synthesize(text: "Your room is ready. Check in at eleven thirty.")
        report["speechSamples"] = pcm.samples.count; report["speechRate"] = pcm.sampleRate
        XCTAssertGreaterThan(pcm.samples.count, pcm.sampleRate)
        XCTAssertGreaterThan(pcm.samples.map { abs($0) }.max() ?? 0, 0.01)
        await tts.unload()

        // Check embedded Python + resources, without using the host's Python installation.
        XCTAssertNotEqual(ot_wayu_frontend_init(Bundle.main.resourcePath!), 0)
        var tokens = [Int64](repeating: 0, count: 512)
        let count = ot_wayu_frontend_tokens("สวัสดีครับ", &tokens, 512)
        XCTAssertGreaterThan(count, 2)
        report["thaiTokenCount"] = count
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: artifactURL("runtime-report.json"))
    }
    /// Opt-in (KAT_SPEECH_INTEGRATION=1): installed Whisper ASR, English TTS and the embedded Thai
    /// frontend, without translation models. Used for sandboxed store-build checks.
    @MainActor func testInstalledSpeechAndThaiFrontend() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["KAT_SPEECH_INTEGRATION"] == "1" else { throw XCTSkip("Opt-in installed speech models") }
        let packages = PackageDownloadCoordinator.shared
        await packages.restore()
        // Same routed ASR as the app: Parakeet (Core ML) when installed, else Omnilingual or Whisper.
        let asr = RoutedASRBackend()
        let asrURL = try XCTUnwrap(packages.recognition.ultra ?? packages.omnilingualDirectory ?? packages.whisper.installedURL)
        try await asr.load(modelURL: asrURL)
        let fixtures = environment["KAT_ASR_FIXTURES"].map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent(".build/apple-asr/fixtures")
        let file = try AVAudioFile(forReading: fixtures.appendingPathComponent("short.aiff"))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let normalizer = AudioNormalizer()
        let transcript = try await asr.transcribe(CapturedAudio(samples: try normalizer.convert(buffer) + normalizer.finish()), language: .russian)
        XCTAssertTrue(transcript.text.lowercased().contains("сахар"), transcript.text)
        await asr.unload()
        let tts = SherpaSpeechBackend()
        func installedVoice() -> URL? { packages.voiceDirectories[ModelCatalog.englishVoice.id] ?? packages.voiceDirectories.first { $0.key.contains("en_US") }?.value }
        // Copied packages are re-verified once (new file identities); allow that to finish.
        for _ in 0..<60 where installedVoice() == nil { try await Task.sleep(for: .seconds(1)); await packages.restore() }
        let voice = try XCTUnwrap(installedVoice(), "voices=\(packages.voiceDirectories.keys.sorted()) errors=\(packages.errors) piper=\(packages.downloaders.filter { $0.model.id.contains("en_US") }.map { "\($0.model.id) installed=\($0.installedURL?.lastPathComponent ?? "nil") phase=\($0.state.phase.rawValue) error=\($0.state.error ?? "-")" })")
        try await tts.load(directory: voice, language: .english)
        let pcm = try await tts.synthesize(text: "Your room is ready. Check in at eleven thirty.")
        XCTAssertGreaterThan(pcm.samples.count, pcm.sampleRate)
        XCTAssertGreaterThan(pcm.samples.map { abs($0) }.max() ?? 0, 0.01)
        await tts.unload()
        XCTAssertNotEqual(ot_wayu_frontend_init(Bundle.main.resourcePath!), 0)
        var tokens = [Int64](repeating: 0, count: 512)
        let count = ot_wayu_frontend_tokens("สวัสดีครับ", &tokens, 512)
        XCTAssertGreaterThan(count, 2)
        print("SPEECH_INTEGRATION_OK model=\(asrURL.lastPathComponent) voice=\(voice.lastPathComponent) asr=\(transcript.text) ttsSamples=\(pcm.samples.count) thaiTokens=\(count)")
    }
    @MainActor func testImageOCRAndInvalidImport() async throws {
        let image = NSImage(size: NSSize(width: 1000, height: 240), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("Check in at 23:30 on October 15." as NSString).draw(at: NSPoint(x: 35, y: 110), withAttributes: [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black])
            return true
        }
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let ocr = HybridOCR()
        let result = try await ocr.recognize(cg, source: .english, forceOpen: false, modelURL: nil)
        let text = result.blocks.map(\.text).joined(separator: " ")
        XCTAssertTrue(text.contains("23:30"), text)
        XCTAssertTrue(text.contains("15"), text)
        await ocr.unload()
        let model = CameraModel(packages: .shared)
        model.importData(Data("not an image".utf8))
        XCTAssertNotNil(model.error); XCTAssertNil(model.image)
    }
    @MainActor func testImageResultPersistsAndArchivesOnlyOnce() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ImageHistory-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = UserDefaults.standard
        let keys = ["historyRecordText", "historyRecordImages"]
        let previous = keys.map { defaults.object(forKey: $0) }
        for key in keys { defaults.set(true, forKey: key) }
        defer { for (index, key) in keys.enumerated() { if let old = previous[index] { defaults.set(old, forKey: key) } else { defaults.removeObject(forKey: key) } } }
        let history = HistoryModel(store: TranslationHistory(root: directory))
        let model = CameraModel(packages: .shared, history: history, backend: VoiceCardTestMT())
        model.source = .english; model.target = .russian
        let fixture = NSImage(size: NSSize(width: 1000, height: 300), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("Check in at 23:30 on October 15." as NSString).draw(at: NSPoint(x: 35, y: 150), withAttributes: [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black])
            return true
        }
        model.importData(try XCTUnwrap(fixture.tiffRepresentation))
        XCTAssertNotNil(model.image)
        XCTAssertFalse(model.translation.complete)
        // Import may arrive while AppModel is still restoring packages for this tab.
        await model.open(modelURL: directory)
        for _ in 0..<200 where model.recognizing { try await Task.sleep(for: .milliseconds(50)) }
        await model.translation.waitForIdle()
        XCTAssertTrue(model.translation.complete, model.error ?? "No image translation")
        let translated = model.translation.translated.map(\.translation)
        let preview = try XCTUnwrap(model.translatedImage())
        XCTAssertEqual(preview.size, model.image?.size)
        let originalPixels = try XCTUnwrap(model.image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let previewPixels = try XCTUnwrap(preview.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertNotEqual(NSBitmapImageRep(cgImage: originalPixels).representation(using: .png, properties: [:]),
                          NSBitmapImageRep(cgImage: previewPixels).representation(using: .png, properties: [:]))
        let edit = "Edited " + model.displayedText
        model.editedTranslation = edit
        XCTAssertEqual(ImageTextLayout.plainText(try XCTUnwrap(model.overlayBlocks)), edit)
        XCTAssertNotNil(model.translatedImage())
        XCTAssertEqual(model.displayedText, edit)
        model.editedTranslation = nil
        await model.close() // Same unload path as tab navigation.
        XCTAssertNotNil(model.image)
        XCTAssertEqual(model.translation.translated.map(\.translation), translated)
        XCTAssertFalse(model.translation.ready)
        for _ in 0..<3 { await model.open(modelURL: directory); await model.close() }
        await history.refresh()
        XCTAssertEqual(history.entries.count, 1, "Tab switches must not duplicate history")
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertTrue(entry.hasImage); XCTAssertEqual(entry.kind, .imageTranslation)
        let copy = await history.imageURL(entry.id)
        let file = try XCTUnwrap(copy)
        defer { try? FileManager.default.removeItem(at: file) }
        let stored = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: file)))
        XCTAssertEqual(stored.pixelsWide, Int(preview.size.width))
        XCTAssertEqual(stored.pixelsHigh, Int(preview.size.height))
        let host = NSHostingView(rootView: HistoryView(history: history).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 850), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: artifactURL("voice-playback-results/image-history-mac.png"))
        await model.open(modelURL: directory)
        await model.clear()
        XCTAssertNil(model.image); XCTAssertFalse(model.translation.complete); XCTAssertTrue(model.translation.translated.isEmpty)
        await history.refresh(); XCTAssertEqual(history.entries.count, 1, "Clear removes current view only")
        await model.close()
    }

    @MainActor func testPrivateImageWholeProgress() async throws {
        guard let path = ProcessInfo.processInfo.environment["KAT_IMAGE_PROGRESS_FIXTURE"] else {
            throw XCTSkip("Set KAT_IMAGE_PROGRESS_FIXTURE to run real OCR/Index image progress validation")
        }
        let packages = PackageDownloadCoordinator.shared
        await packages.restore()
        let previousModel = packages.selectedTranslation
        let previousPreference = UserDefaults.standard.object(forKey: "selectedTranslationModel")
        let previousChunks = UserDefaults.standard.object(forKey: "macExperimentalTranslationChunks")
        packages.selectTranslation(.index9B)
        UserDefaults.standard.set(true, forKey: "macExperimentalTranslationChunks")
        defer {
            packages.selectTranslation(previousModel)
            if let previousPreference { UserDefaults.standard.set(previousPreference, forKey: "selectedTranslationModel") }
            else { UserDefaults.standard.removeObject(forKey: "selectedTranslationModel") }
            if let previousChunks { UserDefaults.standard.set(previousChunks, forKey: "macExperimentalTranslationChunks") }
            else { UserDefaults.standard.removeObject(forKey: "macExperimentalTranslationChunks") }
        }
        let model = CameraModel(packages: packages)
        model.source = .russian; model.target = .english
        var events: [TranslationProgress?] = []
        let observation = model.translation.$progress.sink { events.append($0) }
        defer { observation.cancel() }
        await model.open(modelURL: try XCTUnwrap(packages.translationURL(for: .index9B)))
        model.importData(try Data(contentsOf: URL(fileURLWithPath: path)))
        let deadline = Date().addingTimeInterval(180)
        while (model.recognizing || model.translation.working) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertNil(model.error); XCTAssertNil(model.translation.error)
        XCTAssertTrue(model.translation.complete)
        let values = events.compactMap { $0 }
        let first = try XCTUnwrap(events.firstIndex(where: { $0 != nil }))
        let last = try XCTUnwrap(events.lastIndex(where: { $0 != nil }))
        XCTAssertFalse(events[first...last].contains(where: { $0 == nil }), "Progress must not disappear between OCR blocks")
        XCTAssertGreaterThan(try XCTUnwrap(values.first).totalParts, 1)
        XCTAssertEqual(Set(values.map(\.totalParts)).count, 1)
        XCTAssertEqual(Set(values.map(\.totalCharacters)).count, 1)
        for (before, after) in zip(values, values.dropFirst()) {
            XCTAssertGreaterThanOrEqual(after.completedCharacters, before.completedCharacters)
        }
        XCTAssertEqual(values.first?.totalParts, model.translation.translated.count)
        if let output = ProcessInfo.processInfo.environment["KAT_IMAGE_PROGRESS_REPORT"] {
            let report: [String: Any] = [
                "complete": model.translation.complete,
                "blocks": model.translation.translated.count,
                "blockCharacters": model.translation.translated.map { $0.original.count },
                "progress": values.map { ["completed": $0.completedCharacters, "total": $0.totalCharacters, "parts": $0.completedParts, "totalParts": $0.totalParts] },
                "recognitionSeconds": model.translation.timing?.recognitionSeconds ?? 0,
                "translationSeconds": model.translation.timing?.translationSeconds ?? 0
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: output))
        }
        await model.close()
    }

    @MainActor func testImageImportAndTranslation() async throws {
        let packages = PackageDownloadCoordinator.shared
        await packages.restore()
        let model = CameraModel(packages: packages)
        model.source = .english; model.target = .russian
        let previousModel = packages.selectedTranslation
        let previousPreference = UserDefaults.standard.object(forKey: "selectedTranslationModel")
        packages.selectTranslation(.index9B)
        defer {
            packages.selectTranslation(previousModel)
            if let previousPreference { UserDefaults.standard.set(previousPreference, forKey: "selectedTranslationModel") }
            else { UserDefaults.standard.removeObject(forKey: "selectedTranslationModel") }
        }
        await model.open(modelURL: try XCTUnwrap(packages.translationURL(for: .index9B)))
        XCTAssertFalse(model.translation.ready, "An empty image tab must not load Index")
        XCTAssertFalse(model.opening)
        let image = NSImage(size: NSSize(width: 1000, height: 240), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            for (text, y) in [("The museum opens at 23:30 on October 15", 160.0), ("and brings together art,", 110.0), ("science and technology.", 60.0)] {
                (text as NSString).draw(at: NSPoint(x: 35, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 38), .foregroundColor: NSColor.black])
            }
            return true
        }
        model.importData(try XCTUnwrap(image.tiffRepresentation))
        let deadline = Date().addingTimeInterval(90)
        while model.recognizing && Date() < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(model.recognizing)
        await model.translation.waitForIdle()
        XCTAssertNil(model.error)
        XCTAssertTrue(model.translation.complete, model.translation.error ?? "Image translation incomplete")
        XCTAssertEqual(model.translation.translated.count, 1, "A wrapped sentence must reach translation as one paragraph")
        let timing = try XCTUnwrap(model.translation.timing)
        XCTAssertGreaterThan(try XCTUnwrap(timing.recognitionSeconds), 0)
        XCTAssertGreaterThan(timing.translationSeconds, 0)
        XCTAssertFalse(model.translatedText.contains("\n"))
        let text = model.translation.translated.map(\.translation).joined(separator: " ")
        XCTAssertTrue(text.contains("23:30"), text)
        XCTAssertTrue(text.contains("15"), text)
        await model.close()
        XCTAssertFalse(model.translation.ready)
    }

    @MainActor func testSelectionKeepsOriginalLineEndingsAndIndentation() {
        let plain = "Title\r\n\tItem one  Item two\n    Item three"
        let variants: [[String]] = [[], [plain], ["Unrelated\n\nparagraph"], ["Title\nItem one Item two\nItem three"]]
        for candidates in variants {
            XCTAssertEqual(MacSelectionPayload.best(plain: plain, candidates: candidates), plain)
        }
        XCTAssertEqual(MacSelectionPayload.best(plain: nil, candidates: ["  ", plain]), plain)
        let rich = "Title\nItem one\n\nItem two\nItem three"
        XCTAssertEqual(MacSelectionPayload.best(plain: plain, candidates: [rich]),
                       "Title\r\n\tItem one\r\n\r\nItem two\n    Item three")
        XCTAssertEqual(MacSelectionPayload.best(plain: "A\r\n\tB", candidates: ["A\n\nB"]), "A\r\n\r\n\tB")
    }

    @MainActor func testHTMLSelectionPreservesRepeatedLineBreaksAcrossBlocks() {
        let breaks = String(repeating: "<br>", count: 4096)
        let html = "<p>A\(breaks)</p><p>B</p><p>C</p>"
        XCTAssertEqual(MacSelectionPayload.htmlText(Data(html.utf8)),
                       "A" + String(repeating: "\n", count: 4096) + "B\n\nC")
    }

    @MainActor func testMessengerHandoffExpiresWholeTransfersByExportDate() throws {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let root = folder.appendingPathComponent("KatShare", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: folder) }
        let source = folder.appendingPathComponent("recording.m4a")
        let unrelated = root.appendingPathComponent("other.txt")
        let bytes = Data([1, 2, 3])
        let old = Date().addingTimeInterval(-172_800)
        for file in [source, unrelated] {
            try bytes.write(to: file)
            try manager.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        }
        let first = try MacShareHandoff.attachments(file: source, text: "Перевод", in: root)
        let second = try MacShareHandoff.attachments(file: source, text: "", in: root)
        XCTAssertEqual(first.count, 2)
        XCTAssertEqual(second.count, 1)
        let audio = try XCTUnwrap(first.first)
        XCTAssertEqual(try Data(contentsOf: audio), bytes)
        XCTAssertEqual(try String(contentsOf: XCTUnwrap(first.last), encoding: .utf8), "Перевод")
        try manager.setAttributes([.modificationDate: old], ofItemAtPath: audio.deletingLastPathComponent().path)
        let missing = folder.appendingPathComponent("missing.m4a")
        XCTAssertThrowsError(try MacShareHandoff.attachments(file: missing, text: "unused", in: root))
        for file in first { XCTAssertFalse(manager.fileExists(atPath: file.path)) }
        for file in [source, unrelated] + second { XCTAssertEqual(try Data(contentsOf: file), bytes) }
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: root.path).count, 2)
    }

    @MainActor func testMessengerLinksAvoidOversizedAndBotQueries() {
        let limit = String(repeating: "🙂", count: 2000)
        for messenger in MacMessenger.allCases {
            XCTAssertNotNil(messenger.textURL(limit))
            XCTAssertNil(messenger.textURL(limit + "x"))
        }
        XCTAssertNil(MacMessenger.telegram.textURL(" \n @example"))
        XCTAssertNotNil(MacMessenger.whatsapp.textURL(" \n @example"))
    }

    @MainActor func testMessengerLinksPreserveText() throws {
        let text = "Привет & 23:30 + 15% #ok\nSecond line?"
        for messenger in MacMessenger.allCases {
            let url = try XCTUnwrap(messenger.textURL(text))
            let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
            XCTAssertEqual(query.first?.value, text)
            XCTAssertEqual(url.scheme, messenger.scheme)
        }
    }
    @MainActor func testEmptyImageTabDoesNotPrepareTranslator() async throws {
        var preparations = 0
        let model = CameraModel(packages: .shared) { preparations += 1 }
        for _ in 0..<10 {
            await model.open(modelURL: URL(fileURLWithPath: "/unused.gguf"))
            XCTAssertFalse(model.opening); XCTAssertFalse(model.translation.ready)
            await model.close()
        }
        XCTAssertEqual(preparations, 0)
    }

    func testMacSettingsReopensNestedPagesWithTheirParent() {
        XCTAssertEqual(SettingsPage.initialPath(page: nil, focus: nil), [])
        for page: SettingsPage in [.models, .recording, .interface, .memory, .history,
                                   .shortcuts, .experimental, .about] {
            XCTAssertEqual(SettingsPage.initialPath(page: page, focus: nil), [page])
        }
        for page: SettingsPage in [.translationModels, .recognitionModels, .voices, .ocr, .downloads] {
            XCTAssertEqual(SettingsPage.initialPath(page: page, focus: nil), [.models, page])
        }
    }

    func testMacPackageHintsOverrideLastSettingsPage() {
        let routes: [(PackageShortcut, SettingsPage)] = [
            (.translation, .translationModels), (.recognition(.whisper), .recognitionModels),
            (.voice(.russian), .voices), (.ocr(.english), .ocr)
        ]
        for (hint, destination) in routes {
            XCTAssertEqual(SettingsPage.initialPath(page: .history, focus: hint), [.models, destination])
        }
    }

    @MainActor func testHistoryRefreshPublishesOnlyChangedRows() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "history-refresh-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TranslationHistory(root: root)
        let model = HistoryModel(store: store, defaults: defaults, temporary: root.appendingPathComponent("exports"))
        var updates = 0
        let subscription = model.objectWillChange.sink { updates += 1 }
        defer { subscription.cancel() }
        _ = try await store.save(original: "one", translation: "один", source: .english)
        await model.refresh()
        XCTAssertEqual(updates, 1)
        await model.refresh()
        XCTAssertEqual(updates, 1)
        let first = try XCTUnwrap(model.entries.first)
        await model.remove(first)
        XCTAssertTrue(model.entries.isEmpty)
        XCTAssertEqual(updates, 2)
    }

    @MainActor func testHistoryPlaybackIgnoresSupersededCopyAndDeletesFailedExports() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let model = HistoryModel(store: TranslationHistory(root: root), temporary: root.appendingPathComponent("exports"))
        let entry = HistoryEntry(id: UUID(), createdAt: Date(), source: .english, text: nil, hasAudio: true)
        await model.play(entry) {
            model.stopPlayback()
            throw HistoryError.missing
        }
        XCTAssertNil(model.error)
        XCTAssertNil(model.playingID)
        let export = root.appendingPathComponent("invalid.m4a")
        try Data([0, 1]).write(to: export)
        await model.play(entry) { model.stopPlayback(); return export }
        XCTAssertNil(model.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: export.path))
        try Data([0, 1]).write(to: export)
        await model.play(entry) { export }
        XCTAssertNotNil(model.error)
        XCTAssertNil(model.playingID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: export.path))
    }

    @MainActor func testHistoryPreviewsPreserveFullPairOnReopen() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryPreview-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = "First\nSecond\nThird\nFourth"
        let translation = String(repeating: "猫", count: HistoryPreview.limit) + "最後"
        let store = TranslationHistory(root: root)
        let saved = try await store.save(original: original, translation: translation, source: .english, target: .japanese)
        let id = try XCTUnwrap(saved)
        let entries = try await store.list()
        let text = try XCTUnwrap(entries.first(where: { $0.id == id })?.text)
        XCTAssertEqual(HistoryPreview.text(text.original), "First Second Third Fourth")
        XCTAssertEqual(HistoryPreview.text(text.translation), String(translation.prefix(HistoryPreview.limit)) + "…")

        let reopened = try await TranslationHistory(root: root).list()
        let entry = try XCTUnwrap(reopened.first(where: { $0.id == id }))
        XCTAssertEqual(entry.source, .english)
        XCTAssertEqual(entry.target, .japanese)
        XCTAssertEqual(entry.text?.original, original)
        XCTAssertEqual(entry.text?.translation, translation)
    }

    func testHistoryPreviewPreservesShortTextAndUnicode() {
        let short = "Check in at 23:30.\nOctober 15."
        XCTAssertEqual(HistoryPreview.text(short), short)
        XCTAssertFalse(HistoryPreview.isLong(short))
        let boundary = String(repeating: "猫", count: HistoryPreview.limit)
        XCTAssertEqual(HistoryPreview.text(boundary), boundary)
        XCTAssertFalse(HistoryPreview.isLong(boundary))
        let long = String(repeating: "👨‍👩‍👧‍👦", count: HistoryPreview.limit + 1)
        XCTAssertTrue(HistoryPreview.isLong(long))
        XCTAssertEqual(HistoryPreview.text(long), String(long.prefix(240)) + "…")
        XCTAssertEqual(long.count, 241, "Preview must not mutate the stored text")
        let lines = "One\nTwo\nThree\nFour"
        XCTAssertTrue(HistoryPreview.isLong(lines))
        XCTAssertEqual(HistoryPreview.text(lines), "One Two Three Four")
    }
    func testPanelSizesStayWithinHost() {
        for host in [CGSize(width: 780, height: 680), CGSize(width: 1040, height: 820), CGSize(width: 1700, height: 1200)] {
            let size = KatPanelSize.fit(in: host, maxWidth: 980)
            XCTAssertLessThan(size.width, host.width)
            XCTAssertLessThan(size.height, host.height)
            XCTAssertLessThanOrEqual(size.width, 980)
            XCTAssertGreaterThanOrEqual(size.width, 700)
        }
    }
    @MainActor func testHistoryAudioActionsUseOneRow() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryRow-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranslationHistory(root: directory)
        let id = try await store.save(original: "Проверка компактной истории.", translation: "Checking compact history.", source: .russian, target: .english)!
        try await store.appendAudio(SpeechPCM(samples: [Float](repeating: 0, count: 22050), sampleRate: 22050), to: id)
        try await store.finishAudio(id)
        let history = HistoryModel(store: store)
        await history.refresh()
        let host = NSHostingView(rootView: HistoryView(history: history).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 500), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: artifactURL("voice-playback-results/history-audio-row-mac.png"))
        let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate; request.recognitionLanguages = ["en-US", "ru-RU"]
        try VNImageRequestHandler(cgImage: XCTUnwrap(bitmap.cgImage)).perform([request])
        func box(_ words: String) throws -> CGRect {
            try XCTUnwrap(request.results?.first(where: { $0.topCandidates(1).first?.string.localizedCaseInsensitiveContains(words) == true })?.boundingBox)
        }
        let copy = try box(L10n.text("Скопировать перевод")), share = try box(L10n.text("Поделиться озвучкой"))
        XCTAssertEqual(copy.midY, share.midY, accuracy: 0.025, "Audio share and copy must use the same action row")
    }

    @MainActor func testHistorySharesAudioFileWithoutTextFallback() async throws {
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("KatHistoryTest-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: fixture) }
        let store = TranslationHistory(root: fixture)
        let id = try await store.save(original: "Оригинал", translation: "Translation", source: .russian, target: .english)
        let entryID = try XCTUnwrap(id)
        let model = HistoryModel(store: store)
        let missing = await model.shareURL(entryID)
        XCTAssertNil(missing, "An entry without audio must never export its text instead")
        let step = 2.0 * Double.pi * 440.0 / 16000.0
        let samples: [Float] = (0..<16000).map { Float(sin(Double($0) * step) * 0.1) }
        try await store.appendAudio(SpeechPCM(samples: samples, sampleRate: 16000), to: entryID)
        try await store.finishAudio(entryID)
        let exported = await model.shareURL(entryID)
        let url = try XCTUnwrap(exported)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "m4a")
        let file = try AVAudioFile(forReading: url)
        XCTAssertGreaterThan(file.length, 0)
        let entries = try await store.list()
        XCTAssertEqual(entries.first?.text?.translation, "Translation")
    }

    @MainActor func testQuitWaitsForCleanupAndCoalescesRepeatedRequests() async {
        let coordinator = MacTerminationCoordinator()
        var finish: CheckedContinuation<Void, Never>?
        var cleanups = 0, replies = 0
        let first = coordinator.request(cleanup: {
            cleanups += 1
            await withCheckedContinuation { finish = $0 }
        }, reply: { replies += 1 })
        XCTAssertEqual(first, .terminateLater)
        while finish == nil { await Task.yield() }
        XCTAssertEqual(replies, 0, "AppKit must not exit before resources have been freed")
        let repeated = coordinator.request(cleanup: { cleanups += 1 }, reply: { replies += 1 })
        XCTAssertEqual(repeated, .terminateLater)
        XCTAssertEqual(cleanups, 1)
        finish?.resume()
        for _ in 0..<100 where replies == 0 { await Task.yield() }
        XCTAssertEqual(replies, 1)
        XCTAssertEqual(coordinator.request(cleanup: { cleanups += 1 }, reply: { replies += 1 }), .terminateNow)
        XCTAssertEqual(cleanups, 1)
        XCTAssertEqual(replies, 1)
    }
    @MainActor func testShutdownIsTerminalForPendingUIActions() async {
        let model = AppModel()
        await model.shutdown()
        await model.shutdown()
        await model.load()
        await model.loadAutomaticallyIfNeeded()
        await model.openCamera()
        await model.beginRecording()
        XCTAssertTrue(model.isShuttingDown)
        XCTAssertFalse(model.session.isReady)
        XCTAssertFalse(model.session.isBusy)
        XCTAssertFalse(model.usingCamera)
        XCTAssertFalse(model.recorder.isRecording)
    }

}

// Only the explicit store test container can be seeded/reset. Never infer permission
// from a substring in a path; resolve links before performing recursive deletion.
private enum SandboxTestStorage {
    static let bundleID = "app.kattranslator"
    enum Failure: Error { case invalidContainer, dataStillExists }

    static func validate(root: URL, home: URL, bundleID: String?, containerID: String?) throws {
        let suffix = ["Library", "Containers", Self.bundleID, "Data"]
        let expected = home.appendingPathComponent("Library/Application Support/OfflineTranslator")
        let resolvedExpected = home.resolvingSymlinksInPath().appendingPathComponent("Library/Application Support/OfflineTranslator")
        guard bundleID == Self.bundleID, containerID == Self.bundleID,
              Array(home.standardizedFileURL.pathComponents.suffix(4)) == suffix,
              root.standardizedFileURL.path == expected.standardizedFileURL.path,
              root.resolvingSymlinksInPath().path == resolvedExpected.path else {
            throw Failure.invalidContainer
        }
    }

    static func reset(root: URL, home: URL, bundleID: String?, containerID: String?,
                      remove: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) },
                      clearDefaults: () -> Void) throws {
        try validate(root: root, home: home, bundleID: bundleID, containerID: containerID)
        if FileManager.default.fileExists(atPath: root.path) { try remove(root) }
        guard !FileManager.default.fileExists(atPath: root.path) else { throw Failure.dataStillExists }
        clearDefaults()
    }
}

// Deterministic, silent UI fixture: no model inference, microphone or history writes.
private actor VoiceCardTestASR: ASRBackend {
    func load(modelURL: URL) async throws {}
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        ASRResult(text: "Ваш номер готов. Заселение в одиннадцать тридцать.", language: .russian, processingSeconds: 0.1)
    }
    nonisolated func cancel() {}
    func unload() async {}
}
private actor VoiceCardTestMT: TranslationBackend {
    func load(modelURL: URL) async throws {}
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        TranslationResult(text: "Your room is ready. Check in at eleven thirty.", firstTokenSeconds: 0.1, processingSeconds: 0.2, fragments: 1)
    }
    nonisolated func cancel() {}
    func unload() async {}
}
private actor VoiceCardTestSpeech: SpeechSynthesisBackend {
    func load(directory: URL, language: SpeechLanguage) async throws {}
    func synthesize(text: String) async throws -> SpeechPCM { SpeechPCM(samples: [0], sampleRate: 22050) }
    nonisolated func cancel() {}
    func unload() async {}
}
@MainActor private final class VoiceCardTestPlayer: SpeechPlayback {
    var continuation: CheckedContinuation<Void, Error>?
    func play(_ pcm: SpeechPCM) async throws { try await withCheckedThrowingContinuation { continuation = $0 } }
    func play(file: URL) async throws { try await play(SpeechPCM(samples: [0], sampleRate: 22050)) }
    func stop() { let pending = continuation; continuation = nil; pending?.resume(throwing: CancellationError()) }
    func pause() {}
    func resume() {}
    func setRate(_ rate: Float) {}
}
