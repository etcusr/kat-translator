import XCTest
import SwiftUI
import AppKit
import OfflineCore
@testable import Kat_translator

/// Opt-in native view previews, not desktop screenshots or model benchmarks.
final class PublicationPreviewTests: XCTestCase {
    @MainActor func testLanguageMenuPreviews() async throws {
        guard let directory = ProcessInfo.processInfo.environment["KAT_LANGUAGE_PREVIEW_DIR"] else {
            throw XCTSkip("Opt-in language menu preview export")
        }
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        for language in ["en", "ru", "es", "tr"] {
            defaults.setVolatileDomain(saved.merging([
                "appInterfaceLanguage": language, "automaticModelLoad": false,
                "languageSetupCompleted": true, "favoriteTranslationLanguages": ""
            ]) { _, new in new }, forName: UserDefaults.argumentDomain)
            let model = AppModel()
            let view = LanguageSearchSheet(selection: .constant(LanguageSelection()), side: .target,
                mode: .text, model: .index9B, app: model, packages: .shared)
                .environment(\.locale, Locale(identifier: language))
                .tint(KatTheme.accent).preferredColorScheme(.dark)
                .frame(width: 560, height: 640)
            let host = NSHostingView(rootView: view)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderBack(nil)
            try await Task.sleep(for: .milliseconds(600))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let output = URL(fileURLWithPath: directory)
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: output.appendingPathComponent(language + ".png"))
            XCTAssertEqual(bitmap.pixelsWide, 560)
            window.close()
        }
    }

    /// Exercise the actual SwiftUI form without running the device benchmark,
    /// clicking system controls, or capturing the user's desktop.
    @MainActor func testQuickSetupScrollKeepsControlsSeparate() async throws {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        let profile = DeviceProbeResult(cpuGbps: 60, gpuGbps: 85, estimate9B: 10,
                                        strong: true, projectionGFLOPS: 120)
        let probe = try JSONEncoder().encode(profile)
        let reports = ProcessInfo.processInfo.environment["KAT_SETUP_SCROLL_REPORT"].map { URL(fileURLWithPath: $0) }
        if let reports { try FileManager.default.createDirectory(at: reports, withIntermediateDirectories: true) }

        func outerScroll(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = outerScroll(in: child) { return scroll }
            }
            return nil
        }

        for (language, width, height) in [("ru", 684, 552), ("en", 812, 656), ("es", 684, 552),
                                          ("tr", 684, 552), ("ru", 540, 310)] {
            defaults.setVolatileDomain(saved.merging([
                "appInterfaceLanguage": language, "automaticModelLoad": false, "deviceProbeResult": probe,
                "languageSetupCompleted": true, "automaticRequiredWiFiDownloads": false,
                "chatGPTTranslationMode": "offline", "showTechnicalInfo": false
            ]) { _, new in new }, forName: UserDefaults.argumentDomain)
            XCTAssertNotNil(DeviceProbe.saved?.projectionGFLOPS)
            let size = CGSize(width: width, height: height)
            let host = NSHostingView(rootView: LanguageSetupView(model: AppModel())
                .environment(\.katPanelHostSize, CGSize(width: width + 48, height: height + 64))
                .environment(\.locale, Locale(identifier: language))
                .tint(KatTheme.accent).preferredColorScheme(.dark)
                .frame(width: size.width, height: size.height))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            try await Task.sleep(for: .milliseconds(260))
            host.layoutSubtreeIfNeeded()
            let scroll = try XCTUnwrap(outerScroll(in: host))
            let doc = try XCTUnwrap(scroll.documentView)
            let extent = doc.bounds.height - scroll.contentSize.height
            XCTAssertGreaterThan(extent, 100)
            let viewport = host.convert(scroll.bounds, from: scroll)
            let top = host.isFlipped ? viewport.minY : size.height - viewport.maxY
            let bottom = host.isFlipped ? size.height - viewport.maxY : viewport.minY
            XCTAssertGreaterThanOrEqual(top, 44, "Rows must never run under the close control")
            if height > 400 {
                XCTAssertGreaterThanOrEqual(bottom, 110, "Reserve space for Wi-Fi and the action bar")
                XCTAssertGreaterThanOrEqual(viewport.height, 210)
            } else {
                XCTAssertLessThan(bottom, 12, "Tall actions must join the scrollable form")
                XCTAssertGreaterThan(viewport.height, 180)
            }
            for (step, offset) in [CGFloat.zero, extent / 2, extent].enumerated() {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
                scroll.reflectScrolledClipView(scroll.contentView)
                try await Task.sleep(for: .milliseconds(120))
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(scroll.contentView.bounds.minY, offset, accuracy: 2)
                XCTAssertEqual(host.convert(scroll.bounds, from: scroll), viewport)
                if let reports {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        .write(to: reports.appendingPathComponent("\(language)-\(height)-\(step).png"))
                }
            }
        }
    }

    @MainActor func testLocalizedSettingsPreviews() async throws {
        guard let directory = ProcessInfo.processInfo.environment["KAT_PUBLICATION_PREVIEW_DIR"] else {
            throw XCTSkip("Opt-in publication preview export")
        }
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        for language in ["en", "ru", "es", "tr"] {
            defaults.setVolatileDomain(saved.merging([
                "appInterfaceLanguage": language, "automaticModelLoad": false,
                "languageSetupCompleted": true, "showTechnicalInfo": false,
                "historyRecordText": false, "historyRecordAudio": false
            ]) { _, new in new }, forName: UserDefaults.argumentDomain)
            let model = AppModel()
            let views: [(String, AnyView)] = [
                ("01-settings", AnyView(SettingsView(model: model))),
                ("02-models-and-voices", AnyView(SettingsView(model: model, initialPage: .models))),
                ("03-voices", AnyView(SettingsView(model: model, initialPage: .voices))),
                ("04-quick-setup", AnyView(LanguageSetupView(model: model)))
            ]
            for (name, view) in views {
                let host = NSHostingView(rootView: view
                    .environment(\.locale, Locale(identifier: language))
                    .tint(KatTheme.accent).preferredColorScheme(.dark)
                    .frame(width: 1000, height: 800))
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 800),
                    styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                // Render only this application's view; never capture another window or screen.
                window.orderBack(nil)
                try await Task.sleep(for: .milliseconds(600))
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let output = URL(fileURLWithPath: directory).appendingPathComponent(language)
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: output.appendingPathComponent(name + ".png"))
                XCTAssertGreaterThan(bitmap.pixelsWide, 0)
                window.close()
            }
        }
    }
}
