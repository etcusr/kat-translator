import XCTest
import AppKit
import CoreText
import Carbon
import ApplicationServices
import Combine
import AVFoundation
import OfflineCore
import SwiftUI
@testable import Kat_translator

@MainActor final class MacIntegrationTests: XCTestCase {
    func testServicePasteboardRetainsRichParagraphsWithoutGeneralClipboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let plain = "第一段文字。第二段文字。第三段文字。"
        let expected = "第一段文字。\n\n第二段文字。\n\n第三段文字。"
        board.setString(plain, forType: .string)
        board.setData(Data("<html><head><style>body{color:red}</style></head><body><p>第一段文字。</p><p><span>第二</span>段文字。</p><div>第三段文字。</div></body></html>".utf8), forType: .html)
        XCTAssertEqual(MacSelectionPayload.read(board), expected)
        board.clearContents()
        let formatted = "First paragraph.\n\nSecond paragraph."
        board.setString("First paragraph. Second paragraph.", forType: .string)
        let rtf = try XCTUnwrap(NSAttributedString(string: formatted).rtf(from: NSRange(location: 0, length: (formatted as NSString).length), documentAttributes: [:]))
        board.setData(rtf, forType: .rtf)
        XCTAssertEqual(MacSelectionPayload.read(board), formatted)
        XCTAssertEqual(MacSelectionPayload.best(plain: plain, candidates: ["Different selection."]), plain)
        XCTAssertEqual(MacSelectionPayload.best(plain: "第一段文字。　　第二段文字。　　第三段文字。", candidates: []), expected)
        XCTAssertEqual(MacSelectionPayload.best(plain: "第一段文字。  第二段文字。  第三段文字。", candidates: []), expected)
        XCTAssertEqual(MacSelectionPayload.best(plain: plain, candidates: []), plain)
        XCTAssertEqual(MacSelectionPayload.htmlText(Data("<p>One</p><script>do not include</script><p>Two</p>".utf8)), "One\n\nTwo")
    }

    func testQuickResizeWindowDispatchesEveryEdgeAndCorner() throws {
        let visible = NSRect(x:0,y:0,width:1400,height:1000)
        let minimum = NSSize(width:350,height:146)
        let initial = NSRect(x:300,y:220,width:560,height:400)
        let panel = MacQuickResizeWindow(contentRect:initial,styleMask:MacQuickTranslationPanel.windowStyle,backing:.buffered,defer:false)
        panel.isReleasedWhenClosed=false
        defer { panel.close() }
        let surface=MacQuickResizeSurface(content:NSView(frame:NSRect(origin:.zero,size:initial.size)))
        panel.contentView=surface
        panel.setFrame(initial,display:false)
        surface.updateTrackingAreas()
        let regions = surface.trackingAreas.filter { $0.options.contains(.activeAlways) && $0.options.contains(.mouseMoved) }
        XCTAssertEqual(regions.count, 8, "Nonactivating result panels must track every resize zone while another app is active")
        XCTAssertTrue(regions.allSatisfy { $0.options.contains(.mouseEnteredAndExited) })
        func mouse(_ type:NSEvent.EventType,_ point:NSPoint)throws->NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1))
        }
        let cases:[(MacQuickResizeEdge,NSPoint,NSPoint)] = [
            (.topLeft,NSPoint(x:8,y:392),NSPoint(x:-50,y:45)),
            (.top,NSPoint(x:280,y:396),NSPoint(x:0,y:45)),
            (.topRight,NSPoint(x:552,y:392),NSPoint(x:50,y:45)),
            (.right,NSPoint(x:556,y:200),NSPoint(x:50,y:0)),
            (.bottomRight,NSPoint(x:552,y:8),NSPoint(x:50,y:-45)),
            (.bottom,NSPoint(x:280,y:4),NSPoint(x:0,y:-45)),
            (.bottomLeft,NSPoint(x:8,y:8),NSPoint(x:-50,y:-45)),
            (.left,NSPoint(x:4,y:200),NSPoint(x:-50,y:0))
        ]
        for (edge,point,outward) in cases {
            for sign in [1.0,-1.0] {
                panel.setFrame(initial,display:false)
                XCTAssertTrue(surface.hitTest(point) === surface)
                var invoked=false
                let delta=NSPoint(x:outward.x*sign,y:outward.y*sign)
                let end=NSPoint(x:point.x+delta.x,y:point.y+delta.y)
                var events=[try mouse(.leftMouseDragged,end),try mouse(.leftMouseUp,end)]
                panel.resizeEdge={ actual,down in
                    XCTAssertEqual(actual,edge);invoked=true
                    panel.trackResize(actual,start:down,minimum:minimum,visible:visible,next:{events.isEmpty ? nil : events.removeFirst()})
                }
                panel.sendEvent(try mouse(.leftMouseDown,point))
                XCTAssertTrue(invoked)
                XCTAssertEqual(panel.frame,edge.frame(from:initial,delta:delta,minimum:minimum,visible:visible))
            }
        }
        XCTAssertFalse(surface.hitTest(NSPoint(x:280,y:200)) === surface)
        let screenEdge=NSRect(x:0,y:0,width:560,height:400)
        let inward=MacQuickResizeEdge.bottomLeft.frame(from:screenEdge,delta:NSPoint(x:40,y:40),minimum:minimum,visible:visible)
        XCTAssertEqual(inward,NSRect(x:40,y:40,width:520,height:360))
    }

    func testQuickTitleDragClickDoesNotMoveAndDragUsesStableScreenDelta() throws {
        let initial = NSRect(x: 300, y: 220, width: 560, height: 400)
        let panel = MacQuickResizeWindow(contentRect: initial,
            styleMask: MacQuickTranslationPanel.windowStyle, backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setFrame(initial, display: false)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 180, y: 375),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let down = try mouse(.leftMouseDown)
        var events = [try mouse(.leftMouseUp)]
        XCTAssertFalse(panel.trackTitleDrag(start: down, next: { events.isEmpty ? nil : events.removeFirst() },
            pointer: { NSPoint(x: 480, y: 595) }))
        XCTAssertEqual(panel.frame, initial)
        // The second event must not add another offset to the already moved frame.
        events = [try mouse(.leftMouseDragged), try mouse(.leftMouseDragged), try mouse(.leftMouseUp)]
        var points = [NSPoint(x:480,y:595), NSPoint(x:500,y:610), NSPoint(x:550,y:640)]
        XCTAssertTrue(panel.trackTitleDrag(start: down,
            next: { events.isEmpty ? nil : events.removeFirst() },
            pointer: { points.removeFirst() }))
        XCTAssertEqual(panel.frame, initial.offsetBy(dx: 70, dy: 45))
        let movedFrame = panel.frame
        events = [try mouse(.leftMouseUp)]
        XCTAssertFalse(panel.trackTitleDrag(start: down, next: { events.isEmpty ? nil : events.removeFirst() },
            pointer: { NSPoint(x: 700, y: 650) }))
        XCTAssertEqual(panel.frame, movedFrame)
    }

    func testSelectionEstimateReservesParagraphsAndStreamingDiagnostics() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let short = MacQuickTranslationPanel.estimatedSelectionSize(source: "Hello.", visible: visible)
        let long = MacQuickTranslationPanel.estimatedSelectionSize(
            source: String(repeating: "A paragraph with the text of the article. ", count: 40), visible: visible)
        let paragraphs = MacQuickTranslationPanel.estimatedSelectionSize(
            source: String(repeating: "A paragraph with the text of the article.\n\n", count: 40), visible: visible)
        XCTAssertGreaterThanOrEqual(short.height, 220)
        XCTAssertGreaterThan(long.width * long.height, short.width * short.height)
        XCTAssertGreaterThanOrEqual(paragraphs.width * paragraphs.height, long.width * long.height)
        let diagnostics = MacQuickTranslationPanel.estimatedSelectionSize(source: "Hello.", visible: visible, diagnosticHeight: 104)
        XCTAssertGreaterThanOrEqual(diagnostics.height, short.height)
        let chinese = MacQuickTranslationPanel.estimatedSelectionSize(source: String(repeating: "这是一个独立的文章段落。\n\n", count: 60), visible: visible)
        XCTAssertGreaterThan(chinese.height, 340)
        XCTAssertLessThanOrEqual(chinese.height, visible.height)
        XCTAssertLessThanOrEqual(chinese.width, visible.width)
        let tiny = NSRect(x: 0, y: 0, width: 320, height: 200)
        let clamped = MacQuickTranslationPanel.estimatedSelectionSize(source: String(repeating: "long ", count: 2000), visible: tiny)
        XCTAssertLessThanOrEqual(clamped.width, tiny.width)
        XCTAssertLessThanOrEqual(clamped.height, tiny.height)
    }

    func testLanguageOverlayPresentationLifecycle() {
        let coordinator = KatLanguageOverlayCoordinator()
        XCTAssertNil(coordinator.picker)
        coordinator.present(AnyView(Text("Synthetic language picker")))
        XCTAssertNotNil(coordinator.picker)
        coordinator.dismiss()
        XCTAssertNil(coordinator.picker)
        coordinator.dismiss()
        XCTAssertNil(coordinator.picker)
    }

    func testLanguageSheetOutsideClickPolicy() {
        let parent = NSRect(x: 20, y: 30, width: 900, height: 700)
        let sheet = NSRect(x: 220, y: 130, width: 500, height: 500)
        func dismiss(_ point: NSPoint, belongs: Bool = true, nested: Bool = false, enabled: Bool = true) -> Bool {
            LanguageSheetOutsideClick.shouldDismiss(point: point, parent: parent, sheet: sheet,
                belongsToSession: belongs, nestedSheet: nested, enabled: enabled)
        }
        XCTAssertTrue(dismiss(NSPoint(x: 100, y: 200)))
        XCTAssertTrue(dismiss(NSPoint(x: 800, y: 680)))
        XCTAssertFalse(dismiss(NSPoint(x: 400, y: 200)))
        XCTAssertFalse(dismiss(NSPoint(x: 0, y: 0)))
        XCTAssertFalse(dismiss(NSPoint(x: 100, y: 200), belongs: false))
        XCTAssertFalse(dismiss(NSPoint(x: 100, y: 200), nested: true))
        XCTAssertFalse(dismiss(NSPoint(x: 100, y: 200), enabled: false))
    }

    func testQuickSelectedSizeFollowsCompletedTextAndInputRemembersManualSize() {
        let screen = NSRect(x:0,y:0,width:1440,height:900)
        let short = MacQuickTranslationPanel.automaticSelectionSize(result:"Hello.",visible:screen)
        let medium = MacQuickTranslationPanel.automaticSelectionSize(result:String(repeating:"The library is open. ",count:30),visible:screen)
        let long = MacQuickTranslationPanel.automaticSelectionSize(result:String(repeating:"A long translated paragraph about the library. ",count:100),visible:screen)
        XCTAssertLessThan(short.height,medium.height)
        XCTAssertGreaterThan(long.width,short.width)
        XCTAssertGreaterThan(long.height,340)
        XCTAssertLessThanOrEqual(long.width,screen.width)
        XCTAssertLessThanOrEqual(long.height,screen.height)
        let tiny=NSRect(x:0,y:0,width:320,height:200)
        let clamped=MacQuickTranslationPanel.automaticSelectionSize(result:String(repeating:"very long ",count:1000),visible:tiny)
        XCTAssertLessThanOrEqual(clamped.width,tiny.width)
        XCTAssertLessThanOrEqual(clamped.height,tiny.height)
        let suite="kat-quick-size-" + UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs=MacQuickWindowPreferences(defaults:defaults)
        let manual=NSSize(width:610,height:390), selection=NSSize(width:900,height:750)
        prefs.saveSize(manual,manual:true); prefs.saveSize(selection,manual:false)
        XCTAssertEqual(prefs.initialSize(manual:true),manual)
        XCTAssertNil(prefs.initialSize(manual:false))
        let before=NSRect(x:100,y:100,width:420,height:300)
        let after=NSRect(x:90,y:100,width:430,height:320)
        XCTAssertNotNil(prefs.commitLiveResize(before:before,after:after,manual:false,displayChanged:false,persistSize:false))
        XCTAssertNil(prefs.initialSize(manual:false))
        XCTAssertEqual(prefs.initialSize(manual:true),manual)
    }

    func testEnglishVoiceDefaultAndSharedSetupPackage() {
        let packages = PackageDownloadCoordinator.shared
        let defaults = UserDefaults.standard
        for (language, preferred) in [(SpeechLanguage.english, packages.lessacVoice), (.russian, packages.irinaVoice)] {
            let key = "voice." + language.rawValue
            let saved = defaults.object(forKey: key)
            defer { defaults.set(saved, forKey: key) }
            defaults.removeObject(forKey: key)
            XCTAssertTrue(packages.voices(language).first === preferred)
            let current = packages.selectedVoice(language)
            if packages.canSelectVoice(preferred) || !packages.canSelectVoice(current) {
                XCTAssertTrue(current === preferred)
            }
            let setup = LanguageSetup(primaryID: language.rawValue, targetIDs: ["de"])
            XCTAssertTrue(packages.setupVoices(setup).first === current)
            if language == .russian {
                defaults.set(packages.russianVoice.model.id, forKey: key)
                XCTAssertTrue(packages.selectedVoice(language) === packages.russianVoice)
                XCTAssertTrue(packages.setupVoices(setup).first === packages.russianVoice)
                defaults.removeObject(forKey: key)
                XCTAssertTrue(packages.selectedVoice(language) === current)
            }
            defaults.set(packages.supertonicVoice.model.id, forKey: key)
            XCTAssertTrue(packages.selectedVoice(language) === packages.supertonicVoice)
            let planned = packages.setupVoices(setup)
            XCTAssertTrue(planned.first === packages.supertonicVoice)
            XCTAssertEqual(planned.map { $0.model.id }.count, Set(planned.map { $0.model.id }).count)
        }
        for language in SpeechLanguage.allCases where language.hasVoice && language != .english && language != .russian {
            let options = packages.voices(language)
            XCTAssertEqual(options.count, 1, language.rawValue)
            XCTAssertTrue(packages.selectedVoice(language) === options.first)
        }
    }

    func testOverlayFitsFinalLineAndLongWordsAtExportSize() throws {
        for (text, width, height) in [
            (String(repeating: "At the reception please show the reservation number. ", count: 8), 536, 166),
            ("Đổi phòng lúc mười giờ.\n\nСмена номера в десять.", 310, 52),
            (String(repeating: "朝食は午前七時からです。", count: 8), 191, 131),
            (String(repeating: "1234567890", count: 6), 91, 13)
        ] {
            let rect = CGRect(x: 24, y: 38, width: width, height: height)
            let label = try XCTUnwrap(MacOverlayLabel.fit(text, in: rect, color: .white))
            let visible = CTFrameGetVisibleStringRange(label.frame)
            XCTAssertEqual(visible.location, 0)
            XCTAssertEqual(visible.length, text.split(whereSeparator: \.isWhitespace).joined(separator: " ").utf16.count)
            XCTAssertLessThanOrEqual(label.ink.width, label.area.width)
            XCTAssertLessThanOrEqual(label.ink.height, label.area.height)
            if width == 536 { XCTAssertGreaterThan(label.size, 12) }
        }
        XCTAssertNil(MacOverlayLabel.fit("Test", in: .zero, color: .white))
    }

    private func imageFixture() -> NSImage {
        NSImage(size: .init(width: 480, height: 640), flipped: false) { rect in
            NSColor(deviceRed: 0.18, green: 0.21, blue: 0.24, alpha: 1).setFill()
            rect.fill()
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: 480, height: 320).fill()
            let entries = [
                ("Thông tin khách sạn", 0.06, 0.07, 27.0),
                ("Quý khách vui lòng xuất trình hộ chiếu khi nhận phòng. Bữa sáng được phục vụ từ 7 giờ đến 10 giờ tại tầng hai. Vui lòng để chìa khóa tại quầy lễ tân khi trả phòng.", 0.2, 0.24, 21.0),
                ("Airport shuttle", 0.56, 0.07, 27.0),
                ("The next bus leaves at 10:30. Please wait near the entrance. Your luggage can be stored at reception until 6 pm.", 0.7, 0.19, 20.0),
                ("Wi-Fi · Guest 24", 0.93, 0.035, 12.0)
            ]
            for (text, top, height, size) in entries {
                (text as NSString).draw(in: CGRect(x: 24, y: (1 - top - height) * 640, width: 432, height: height * 640),
                    withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium),
                                     .foregroundColor: top < 0.5 ? NSColor.white : .black])
            }
            return true
        }
    }

    func testRegionPreviewCopiesRenderedPNGAndKeepsFileModeIndependent() async throws {
        let camera = CameraModel(packages: .shared, backend: IntegrationMT(),
                                 router: PlanRouter(access: .offline) { _, _, _ in throw PlanFailure.invalid })
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Untouched", forType: .string)
        let picture = imageFixture()
        let pixels = try XCTUnwrap(picture.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let prior = UserDefaults.standard.object(forKey: "macImageShowsOverlay") as? Bool
        camera.importPixels(pixels, screenCapture: true)
        XCTAssertEqual(camera.screenPresentation, .overlay)
        XCTAssertFalse(camera.copyResult(fileOverlay: false, to: board))
        XCTAssertEqual(board.string(forType: .string), "Untouched")
        let scene = camera.translation
        await scene.prepare(FileManager.default.temporaryDirectory, model: .voxNexus)
        scene.submit([
            ImageTextBlock(text: "First", box: .init(x: 0.05, y: 0.06, width: 0.9, height: 0.07)),
            ImageTextBlock(text: "Second", box: .init(x: 0.05, y: 0.56, width: 0.9, height: 0.07))
        ], source: .english, target: .russian)
        await scene.waitForIdle()
        let expected = try XCTUnwrap(camera.exportPNG { _ in false })
        for mode in [CameraModel.ScreenPresentation.overlay, .compare] {
            camera.screenPresentation = mode
            XCTAssertTrue(camera.copyResult(fileOverlay: false, to: board))
            XCTAssertEqual(try MacImagePasteboard.imageData(board), expected)
            XCTAssertNil(board.string(forType: .string))
        }
        let png = try XCTUnwrap(NSBitmapImageRep(data: expected))
        XCTAssertEqual(png.pixelsWide, pixels.width)
        XCTAssertEqual(png.pixelsHigh, pixels.height)
        camera.editedTranslation = "New first\n\nNew second"
        XCTAssertTrue(camera.copyResult(fileOverlay: false, to: board))
        let corrected = try XCTUnwrap(board.data(forType: .png))
        XCTAssertNotEqual(expected, corrected)
        camera.screenPresentation = .text
        XCTAssertTrue(camera.copyResult(fileOverlay: true, to: board))
        XCTAssertEqual(board.string(forType: .string), camera.translatedText)
        XCTAssertNil(board.data(forType: .png))
        camera.screenPresentation = .overlay
        XCTAssertTrue(camera.copyResult(fileOverlay: false, to: board))
        XCTAssertEqual(board.data(forType: .png), corrected)
        camera.editedTranslation = "Joined"
        XCTAssertFalse(camera.copyResult(fileOverlay: false, to: board, confirmOriginal: { _ in false }))
        XCTAssertEqual(board.data(forType: .png), corrected)
        camera.screenPresentation = .compare
        camera.importPixels(pixels, screenCapture: true)
        XCTAssertEqual(camera.screenPresentation, .overlay)
        XCTAssertFalse(camera.copyResult(fileOverlay: false, to: board))
        XCTAssertEqual(board.data(forType: .png), corrected)
        camera.importData(try XCTUnwrap(picture.tiffRepresentation))
        XCTAssertNil(camera.screenPresentation)
        XCTAssertFalse(camera.usesImageClipboard(fileOverlay: false))
        XCTAssertTrue(camera.usesImageClipboard(fileOverlay: true))
        XCTAssertEqual(UserDefaults.standard.object(forKey: "macImageShowsOverlay") as? Bool, prior)
        await scene.close()
    }

    func testImageExportRequiresConfirmationOnlyForUnmappedEdits() async throws {
        let router = PlanRouter(access: .offline) { _, _, _ in throw PlanFailure.invalid }
        let camera = CameraModel(packages: .shared, backend: IntegrationMT(), router: router)
        camera.importData(try XCTUnwrap(imageFixture().tiffRepresentation))
        let scene = camera.translation
        await scene.prepare(FileManager.default.temporaryDirectory, model: .voxNexus)
        scene.submit([
            ImageTextBlock(text: "First", box: .init(x: 0.05, y: 0.06, width: 0.9, height: 0.07)),
            ImageTextBlock(text: "Second", box: .init(x: 0.05, y: 0.56, width: 0.9, height: 0.07))
        ], source: .english, target: .russian)
        await scene.waitForIdle()
        let original = try XCTUnwrap(camera.exportPNG { _ in XCTFail("Unedited image"); return false })
        let exported = try XCTUnwrap(NSBitmapImageRep(data: original))
        let imported = try XCTUnwrap(camera.image?.size)
        XCTAssertEqual(exported.pixelsWide, Int(imported.width))
        XCTAssertEqual(exported.pixelsHigh, Int(imported.height))
        for edit in ["Joined", "First\n\nSecond\n\nExtra", "First\n\n  "] {
            camera.editedTranslation = edit
            let warning = try XCTUnwrap(camera.imageEditWarning)
            var confirmations = 0
            XCTAssertNil(camera.exportPNG { message in
                confirmations += 1
                XCTAssertEqual(message, warning)
                return false
            })
            XCTAssertEqual(confirmations, 1)
            XCTAssertEqual(camera.displayedText, edit)
            XCTAssertNil(camera.error)
            XCTAssertEqual(camera.exportPNG { _ in true }, original)
        }
        camera.editedTranslation = "New first\n\nNew second"
        XCTAssertNil(camera.imageEditWarning)
        let corrected = try XCTUnwrap(camera.exportPNG { _ in XCTFail("Mapped edits"); return false })
        XCTAssertNotEqual(corrected, original)
        XCTAssertEqual(camera.displayedText, "New first\n\nNew second")
        await scene.close()
    }

    func testPrimaryLanguageIsIndependentOfPairAndPackageDraft() throws {
        let defaults = UserDefaults.standard
        let keys = ["languageSetup", "translationSource", "translationTarget", "automaticLanguage"]
        let original = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) } }
        let packages = PackageDownloadCoordinator.shared
        defaults.removeObject(forKey: "languageSetup")
        defaults.set("es", forKey: "translationSource")
        defaults.set("de", forKey: "translationTarget")
        let initial = LanguageSetup.initial(preferredLanguages: Locale.preferredLanguages)
        XCTAssertEqual(packages.languageSetup, initial)
        XCTAssertNil(packages.savedLanguageSetup)
        let camera = CameraModel(packages: packages)
        packages.saveLanguageSetup(LanguageSetup(primaryID: "en", targetIDs: ["ru", "de"],
                                                recognition: false, speech: false))
        packages.savePrimaryLanguage("ru")
        XCTAssertEqual(defaults.string(forKey: "translationSource"), "es")
        XCTAssertEqual(defaults.string(forKey: "translationTarget"), "de")
        defaults.set(true, forKey: "automaticLanguage")
        defaults.set("fr", forKey: "translationSource")
        defaults.set("en", forKey: "translationTarget")
        camera.configure(AppModel.savedLanguages())
        XCTAssertEqual(camera.primaryLanguage, .russian)
        XCTAssertEqual(CameraModel(packages: packages).primaryLanguage, .russian)
        let value = try JSONDecoder().decode(LanguageSetup.self, from: XCTUnwrap(defaults.data(forKey: "languageSetup")))
        XCTAssertEqual(value, LanguageSetup(primaryID: "ru", targetIDs: ["en", "de"], recognition: false, speech: false))
        packages.savePrimaryLanguage("auto")
        XCTAssertEqual(packages.languageSetup, value)
        packages.savePrimaryLanguage("tr")
        XCTAssertEqual(camera.primaryLanguage, .turkish)
    }

    func testImageToPrimaryUsesPixelsKeepsPairAndRequiresResubmission() async throws {
        let defaults = UserDefaults.standard
        let keys = ["macOnlineImageToPrimary", "macImageShowsOverlay", "languageSetup"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }
        defaults.set(try JSONEncoder().encode(LanguageSetup(primaryID: "ru", targetIDs: ["en"])), forKey: "languageSetup")
        defaults.set(true, forKey: "macImageShowsOverlay")
        let body = #"""
        {"language":"vi","blocks":[
            {"original":"Thông tin khách sạn","translation":"Информация об отеле","box":[0.05,0.06,0.9,0.07]},
            {"original":"Quý khách","translation":"При заселении покажите паспорт. Завтрак подают с 7 до 10 утра на втором этаже. При выезде оставьте ключ на стойке регистрации.","box":[0.05,0.2,0.9,0.24]},
            {"original":"Airport shuttle","translation":"Автобус в аэропорт","box":[0.05,0.56,0.9,0.07]},
            {"original":"The next bus","translation":"Следующий автобус отправится в 10:30. Подождите у входа. Багаж можно оставить на стойке регистрации до 18:00.","box":[0.05,0.7,0.9,0.19]},
            {"original":"Wi-Fi","translation":"Wi-Fi · Guest 24","box":[0.05,0.93,0.32,0.035]}
        ]}
        """#
        let output: [String: Any] = ["role": "assistant", "type": "message", "content": [["type": "output_text", "text": body]]]
        let payload: [String: Any] = ["status": "completed", "output": [output]]
        let json = try JSONSerialization.data(withJSONObject: ["type": "response.completed", "response": payload])
        let data = Data("event: response.completed\r\ndata: ".utf8) + json + Data("\r\n\r\ndata: [DONE]\n".utf8)
        let sends = expectation(description: "Only import and explicit resubmission send the image")
        sends.expectedFulfillmentCount = 2
        let router = PlanRouter(access: .online) { input, source, target in
            guard case .jpeg(let bytes) = input else { throw PlanFailure.invalid }
            XCTAssertEqual(Array(bytes.prefix(2)), [0xff, 0xd8])
            XCTAssertNil(source)
            XCTAssertEqual(target, .russian)
            sends.fulfill()
            return try PlanWire.result(data, input: input, source: source)
        }
        let app = AppModel()
        let camera = CameraModel(packages: app.packages, backend: IntegrationMT(), router: router)
        app.camera = camera
        let selection = LanguageSelection(sourceID: "ru", targetID: "en", twoWay: true)
        await camera.open(modelURL: nil)
        camera.setPrimaryMode(true, selection: selection)
        camera.importData(try XCTUnwrap(imageFixture().tiffRepresentation))
        for _ in 0..<300 where camera.recognizing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(camera.translation.complete, camera.error ?? "Image incomplete")
        XCTAssertEqual(camera.source.rawValue, "vi")
        XCTAssertEqual(camera.target, .russian)
        XCTAssertEqual(camera.pair, selection.pair)
        let blocks = camera.translation.translated
        XCTAssertEqual(blocks.count, 5)
        for k in [1.0, 3.0] {
            let size = CGSize(width: 480 * k, height: 640 * k)
            XCTAssertEqual(TranslatedImagePreview.block(at: CGPoint(x: 66 * k, y: 600 * k), size: size, blocks: blocks), 4)
            XCTAssertNil(TranslatedImagePreview.block(at: .zero, size: size, blocks: blocks))
        }
        let result = try XCTUnwrap(camera.translatedImage()?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let palette = try XCTUnwrap(OverlayPalette(result))
        let dark = palette.colors(for: try XCTUnwrap(blocks.first?.box))
        XCTAssertEqual(dark.0.usingColorSpace(.deviceRGB)?.greenComponent ?? -1, 0.21, accuracy: 0.06)
        XCTAssertEqual(dark.1, .white)
        let light = palette.colors(for: try XCTUnwrap(blocks.last?.box))
        XCTAssertEqual(light.1, .black)
        if let location = ProcessInfo.processInfo.environment["KAT_MAC_LAYOUT_PREVIEW"] {
            let png = try XCTUnwrap(NSBitmapImageRep(cgImage: result).representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: location).appendingPathComponent("export.png"))
            try await snapshot(CameraView(app: app, expandTranslation: {}), name: "image", width: 1500, height: 900)
            let preview = TranslatedImagePreview(image: try XCTUnwrap(camera.translatedImage()), blocks: blocks, zoom: .constant(1))
            try await snapshot(preview, name: "preview", width: 480, height: 640, click: CGPoint(x: 66, y: 40))
        }
        router.select(.offline)
        XCTAssertFalse(camera.detectsForPrimary)
        router.select(.online)
        camera.recognize()
        XCTAssertTrue(camera.requiresNewSubmission)
        XCTAssertFalse(camera.recognizing)
        let manual = LanguageSelection(sourceID: "en", targetID: "fr")
        camera.submitCurrentImage(manual)
        for _ in 0..<300 where camera.recognizing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(camera.translation.complete)
        XCTAssertEqual(camera.source.rawValue, "vi")
        await fulfillment(of: [sends], timeout: 1)
        // The last detected result must not become the next offline direction.
        router.select(.offline)
        XCTAssertFalse(camera.configure(manual))
        await camera.open(modelURL: FileManager.default.temporaryDirectory)
        camera.importData(try XCTUnwrap(imageFixture().tiffRepresentation))
        for _ in 0..<1000 where camera.recognizing { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(camera.source, .english)
        XCTAssertEqual(camera.target, .french)
        await camera.close()
    }

    private func snapshot<V: View>(_ view: V, name: String, width: CGFloat, height: CGFloat, click: CGPoint? = nil) async throws {
        guard let location = ProcessInfo.processInfo.environment["KAT_MAC_LAYOUT_PREVIEW"] else { return }
        let host = NSHostingView(rootView: view.frame(width: width, height: height).background(.black)
            .tint(KatTheme.accent).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.center()
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(400))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let directory = URL(fileURLWithPath: location)
        try data.write(to: directory.appendingPathComponent(name + ".png"))
        if let click {
            // Events are delivered to this in-process fixture window only.
            let previous = Set(NSApp.windows.filter(\.isVisible).map(ObjectIdentifier.init))
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: click, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(500))
            let popover = try XCTUnwrap(NSApp.windows.first {
                $0.isVisible && !previous.contains(ObjectIdentifier($0)) && $0.frame.width >= 420 &&
                    String(describing: type(of: $0)).localizedCaseInsensitiveContains("popover")
            }?.contentView)
            let bitmap = try XCTUnwrap(popover.bitmapImageRepForCachingDisplay(in: popover.bounds))
            popover.cacheDisplay(in: popover.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: directory.appendingPathComponent("reader.png"))
        }
    }

    func testWhisperDialogAlternatesFromLocalFixtures() async throws {
        guard let path = ProcessInfo.processInfo.environment["KAT_MAC_DIALOG_SAMPLES"] else {
            throw XCTSkip("Set KAT_MAC_DIALOG_SAMPLES to an isolated ru-date.wav / en-date.wav fixture folder")
        }
        let session = ConversationPipeline(asr: RoutedASRBackend(), translator: IntegrationMT(),
            speech: IntegrationSpeech(), player: IntegrationPlayer())
        let app = AppModel(session: session)
        try XCTSkipIf(app.chatAccount.router.enabled, "Requires offline test defaults")
        await app.packages.restore()
        let saved = app.languages
        defer { app.languages = saved }
        let selection = LanguageSelection(sourceID: "en", targetID: "ru", twoWay: true)
        app.languages = selection
        app.selectInputMode(.voice)
        await app.load(resultMode: .voice)
        await app.useDialogDetection(true)
        XCTAssertEqual(app.voicePair, selection.pair)
        for language in [SpeechLanguage.english, .russian] {
            let url = URL(fileURLWithPath: path).appendingPathComponent(language.rawValue + "-date.wav")
            await app.importAudioFile(url)
            let result = session.voiceFields
            XCTAssertFalse(result.sourceText.isEmpty, result.error ?? app.message ?? "No transcript")
            XCTAssertEqual(result.resolvedSource, language)
            XCTAssertEqual(result.resolvedTarget, selection.pair?.other(than: language))
            XCTAssertEqual(app.languages, selection)
        }
        await session.unload()
    }

    func testDialogRecognitionOverrideDoesNotReplaceTinyPreference() async throws {
        let session = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let app = AppModel(session: session)
        await app.packages.restore()
        try XCTSkipUnless(app.packages.whisper.installedURL != nil &&
                          !app.packages.recognition.compactDirectories.isEmpty &&
                          app.packages.requestedRecognition == .tinyASR, "Needs TinyASR ru/en and Whisper in the test profile")
        let saved = app.languages
        defer { app.languages = saved }
        app.languages = LanguageSelection(sourceID: "en", targetID: "ru", twoWay: true)
        app.selectInputMode(.voice)
        await app.load(resultMode: .voice)
        XCTAssertEqual(app.compactPair, app.languages.pair)
        XCTAssertNil(app.voicePair)
        XCTAssertEqual(app.microphoneSource, .english)
        XCTAssertTrue(app.isVoiceReady)
        try await snapshot(ConversationView(model: app), name: "manual", width: 1200, height: 720)
        await app.useDialogDetection(true)
        XCTAssertNil(app.compactPair)
        XCTAssertEqual(app.voicePair, app.languages.pair)
        XCTAssertNil(app.microphoneSource)
        XCTAssertEqual(app.packages.requestedRecognition, .tinyASR)
        XCTAssertTrue(app.isVoiceReady)
        try await snapshot(ConversationView(model: app), name: "automatic", width: 1200, height: 720)
        try await snapshot(ConversationView(model: app), name: "narrow", width: 780, height: 575)
        await app.useDialogDetection(false)
        XCTAssertEqual(app.compactPair, app.languages.pair)
        await app.useDialogDetection(true)
        app.languages.twoWay = false
        XCTAssertNil(app.whisperDialog)
        XCTAssertEqual(app.packages.requestedRecognition, .tinyASR)
        await session.unload()
    }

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
    func testMacDownloadDoesNotStartANotificationPermissionRequest() {
        let id = UUID().uuidString
        let key = "downloadNotice." + id
        defer { UserDefaults.standard.removeObject(forKey: key) }
        XCTAssertNil(DownloadNotifications.permissionRequest)
        DownloadNotifications.started(id)
        XCTAssertNil(DownloadNotifications.permissionRequest)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: key), "Existing grants still get a completion notice")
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

    func testTelegramFreshSelectionRestoresEveryRepresentation() async throws {
        XCTAssertTrue(MacSelectedText.isTelegram("ru.keepcoder.Telegram"))
        XCTAssertTrue(MacSelectedText.isTelegram("com.tdesktop.Telegram"))
        XCTAssertFalse(MacSelectedText.isTelegram("com.tdesktop.Telegram.other"))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let custom = NSPasteboard.PasteboardType("app.kattranslator.test-format")
        let first = NSPasteboardItem(), second = NSPasteboardItem()
        XCTAssertTrue(first.setData(Data([8, 1, 2]), forType: custom))
        XCTAssertTrue(first.setString("Before", forType: .string))
        XCTAssertTrue(second.setString("Second", forType: .string))
        XCTAssertTrue(board.writeObjects([first, second]))
        let selected = "Дякую за допомогу"
        let text = await MacSelectedText.temporarySelection(on: board, current: { true }) {
            board.clearContents()
            return board.setString(selected, forType: .string)
        }
        XCTAssertEqual(text, selected)
        let items = try XCTUnwrap(board.pasteboardItems)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first?.data(forType: custom), Data([8, 1, 2]))
        XCTAssertEqual(items.first?.string(forType: .string), "Before")
        XCTAssertEqual(items.last?.string(forType: .string), "Second")
    }

    func testTelegramNeverUsesStaleSelectionOrOverwritesANewerCopy() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("Old clipboard", forType: .string)
        let revision = board.changeCount
        let absent = await MacSelectedText.temporarySelection(on: board, current: { true }) { true }
        XCTAssertNil(absent)
        XCTAssertEqual(board.changeCount, revision)
        let lost = await MacSelectedText.temporarySelection(on: board, current: { false }) {
            XCTFail("Do not press Copy after a focus change"); return false
        }
        XCTAssertNil(lost)
        let raced = await MacSelectedText.temporarySelection(on: board, current: { true }) {
            board.clearContents(); board.setString("Selection", forType: .string)
            board.clearContents(); return board.setString("Newer copy", forType: .string)
        }
        XCTAssertNil(raced)
        XCTAssertEqual(board.string(forType: .string), "Newer copy")
        board.clearContents()
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        let protected = await MacSelectedText.temporarySelection(on: board, current: { true }) {
            XCTFail("Do not replace a concealed pasteboard"); return false
        }
        XCTAssertNil(protected)
    }

    func testTelegramCancelledOrForeignUpdateIsNotTranslated() async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString("Before", forType: .string)
        let cancelled = await Task { @MainActor in
            await MacSelectedText.temporarySelection(on: board, current: { true }) {
                board.clearContents()
                withUnsafeCurrentTask { $0?.cancel() }
                return board.setString("Selection", forType: .string)
            }
        }.value
        XCTAssertNil(cancelled)
        XCTAssertEqual(board.string(forType: .string), "Before")
        let foreign = await MacSelectedText.temporarySelection(on: board, current: { true }) {
            board.clearContents()
            board.setString("unrelated.app", forType: .init("org.nspasteboard.source"))
            return board.setString("External", forType: .string)
        }
        XCTAssertNil(foreign)
        XCTAssertEqual(board.string(forType: .string), "External")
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
        XCTAssertNil(MacShortcutAction(rawValue: "clipboardText"))
        XCTAssertEqual(MacShortcutSettings(defaults: defaults, selectionManagedBySystem: false)
            .shortcut(for: .selectedText), custom)
        XCTAssertNil(store.set(nil, for: .screenRegion))
        store.reset()
        XCTAssertNil(store.shortcut(for: .selectedText))
        XCTAssertEqual(store.shortcut(for: .screenRegion), MacShortcutAction.screenRegion.defaultShortcut)
        XCTAssertEqual(MacShortcutSettings(defaults: defaults, selectionManagedBySystem: false)
            .shortcut(for: .selectedText), custom, "Resetting visible shortcuts must not erase the hidden Direct binding")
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
        XCTAssertNil(MacShortcutAction(rawValue: "clipboardText"))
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

    func testShortcutButtonsNameTheActionEvenWithIdenticalBindings() {
        let disabled = L10n.text("Отключено")
        let names = MacShortcutAction.allCases.map { action in
            let name = HotkeySettingsView.bindingName(action, label: disabled)
            XCTAssertTrue(name.hasPrefix(action.title))
            XCTAssertTrue(name.hasSuffix(disabled))
            let key = action.defaultShortcut.label
            XCTAssertEqual(HotkeySettingsView.bindingName(action, label: key), action.title + ", " + key)
            return name
        }
        XCTAssertEqual(Set(names).count, names.count)
        let service = L10n.text("Настроить в macOS…")
        XCTAssertEqual(HotkeySettingsView.bindingName(.selectedText, label: service),
                       MacShortcutAction.selectedText.title + ", " + service)
    }

    func testSelectionFallbackUsesOnlyQuickPanelAndOrdinaryManualPaste() throws {
        let suite = "kat.selection.fallback." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = MacShortcutSettings(defaults: defaults, selectionManagedBySystem: false)
        let hint = HotkeySettingsView.selectionFallback(settings: settings)
        XCTAssertTrue(hint.contains(L10n.text("Быстрый перевод")))
        XCTAssertTrue(hint.contains("⌘V"))
        XCTAssertFalse(hint.contains("⌥3"))
        XCTAssertNil(MacShortcutAction(rawValue: "clipboardText"))
        // Legacy stored bindings must no longer reserve a key.
        let retired = MacShortcut(keyCode: 20, modifiers: .option, character: "3")
        let data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(retired))
        defaults.set(try JSONSerialization.data(withJSONObject: ["clipboardText": ["shortcut": data]]), forKey: "macShortcuts")
        let upgraded = MacShortcutSettings(defaults: defaults, selectionManagedBySystem: false)
        // A user may already have reserved Option-3 in macOS. Verify the
        // retired binding independently of the workstation's global keys.
        if MacShortcutSettings.systemConflict(retired) {
            XCTAssertNotNil(upgraded.set(retired, for: .screenRegion))
        } else {
            XCTAssertNil(upgraded.set(retired, for: .screenRegion))
            XCTAssertEqual(upgraded.shortcut(for: .screenRegion), retired)
            upgraded.reset()
        }
        XCTAssertNil(upgraded.set(retired, for: .imageOpen))
        XCTAssertEqual(upgraded.shortcut(for: .imageOpen), retired)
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
        XCTAssertTrue(integration.message?.hasPrefix(L10n.text("Выделенный текст недоступен.")) == true)
        XCTAssertTrue(integration.message?.contains("⌘V") == true)
        integration.showPermissionWarning(.selection)
        XCTAssertTrue(integration.message?.contains("⌘V") == true)
        XCTAssertEqual(integration.textRequestID, 0)
        XCTAssertFalse(integration.working)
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

    func testQuickInputAfterSelectionWarningDoesNotFetchClipboardOrMainText() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(board.setString("Untouched marker", forType: .string))
        let version = board.changeCount
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        let integration = model.integration
        defer { integration.cancel() }
        integration.showPermissionWarning(.selection)
        integration.openQuickInput()
        let result = try XCTUnwrap(integration.quickResult)
        XCTAssertTrue(result.manual)
        XCTAssertTrue(result.draft.isEmpty)
        XCTAssertEqual(integration.textRequestID, 0)
        XCTAssertFalse(integration.needsAccessibility)
        XCTAssertNil(integration.message)
        XCTAssertEqual(board.changeCount, version)
    }

    func testSelectionGuideDoesNotTakeFocusAndCloses() throws {
        let before = NSApp.keyWindow
        let guide = MacSelectionGuide(target: "Kat Sample", cancel: {}, openQuickInput: { XCTFail("Unexpected quick input") })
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
        XCTAssertEqual(packages.autoPlan(LanguageSetup(primaryID: "ru", targetIDs: ["fi", "en"])), [.voxNexus])
        XCTAssertEqual(packages.resolvedTranslation(source: .russian, target: .english), .voxNexus)
        XCTAssertNil(packages.translationURL(for: .index2B))
        XCTAssertTrue(packages.translationFiles(.index2B).isEmpty)
        XCTAssertFalse(packages.downloaders.contains { $0.model.id == RetiredTranslationModels.index2BID })
        XCTAssertFalse(packages.downloaders.contains { RetiredTranslationModels.isLegacyPackage($0.model.id) })
        for retired in [TranslationModel.opusTiny, .opusDirections, .opusBig] {
            packages.selectTranslation(retired)
            XCTAssertFalse(packages.accepts(retired))
            XCTAssertNil(packages.translationURL(for: retired))
            XCTAssertTrue(packages.translationFiles(retired).isEmpty)
            XCTAssertEqual(packages.translationBytes(retired), 0)
        }
        for (src, dst) in [("ru","fi"),("fi","ru"),("fi","en"),("en","fi")] {
            let from = try XCTUnwrap(SpeechLanguage(rawValue: src)), to = try XCTUnwrap(SpeechLanguage(rawValue: dst))
            XCTAssertEqual(packages.modelForPair(source: from, target: to), .index9B)
            XCTAssertEqual(packages.autoPlan(LanguageSetup(primaryID: src, targetIDs: [dst])), [.index9B])
            XCTAssertEqual(packages.readyURL(for: .index9B, source: from, target: to), packages.translationURL(for: .index9B))
        }
        XCTAssertNil(packages.readyURL(for: .index9B, source: nil, target: .lang_ban))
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
        XCTAssertTrue(packages.autoPrefersVox)
        XCTAssertTrue(packages.recommends(.voxNexus, source: .russian, target: .english))
        XCTAssertTrue(packages.recommends(.index9B, source: .russian, target: .lang_fi))
        XCTAssertEqual(packages.autoPlan(LanguageSetup(primaryID: "ru", targetIDs: ["fi", "en"])), [.voxNexus])
        XCTAssertEqual(packages.autoPlan(LanguageSetup(primaryID: "ru", targetIDs: ["fi"])), [.index9B])
        XCTAssertEqual(packages.modelForPair(source: .russian, target: .english), .voxNexus)
        XCTAssertEqual(packages.modelForPair(source: nil, target: .english), .voxNexus)
        XCTAssertEqual(packages.modelForPair(source: .lang_fi, target: .english), .index9B)
        packages.setAutoTranslation(false)
        packages.selectTranslation(.index9B)
        XCTAssertEqual(packages.modelForPair(source: .russian, target: .english), .index9B)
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
    func testTwoWaySelectionServiceAndImageKeepOriginalPair() async throws {
        let session = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: session)
        let suite = "kat.quick.twoway." + UUID().uuidString
        let isolated = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { isolated.removePersistentDomain(forName: suite) }
        model.integration = MacIntegration(model: model, quickPreferences: MacQuickWindowPreferences(defaults: isolated))
        var copied: [String] = []
        model.integration.quickCopy = { copied.append($0); return true }
        let saved = model.languages
        let defaults = UserDefaults.standard
        let oldPreference = defaults.object(forKey: "twoWayTranslation")
        defer {
            model.integration.cancel()
            model.languages = saved
            defaults.set(oldPreference, forKey: "twoWayTranslation")
        }
        try XCTSkipIf(model.chatAccount.router.enabled, "Requires offline test defaults")
        await model.packages.restore()
        let pair = LanguageSelection(sourceID: "ru", targetID: "en", twoWay: true)
        model.languages = pair
        model.selectInputMode(.text)
        await session.prepare(PipelineFiles(asr: nil, translation: FileManager.default.temporaryDirectory, voices: [:],
            translationModel: .voxNexus), memorySaving: false, resultMode: .text)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var error: NSString?
        board.setString("Where is the nearest train station?", forType: .string)
        model.integration.translateSelection(board, userData: nil, error: &error)
        XCTAssertNil(error)
        for _ in 0..<500 where model.integration.quickWorking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.quickFields.resolvedSource, .english)
        XCTAssertEqual(session.quickFields.resolvedTarget, .russian)
        XCTAssertEqual(copied, [session.quickFields.translatedText])
        XCTAssertNil(isolated.object(forKey: MacQuickWindowPreferences.languageKey))
        model.integration.dismissQuickResult()
        XCTAssertEqual(model.languages, pair)
        model.integration.accept("Где находится ближайший вокзал?")
        model.integration.activateRequestedText()
        for _ in 0..<500 where model.integration.working { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(session.textFields.resolvedSource, .russian)
        XCTAssertEqual(session.textFields.resolvedTarget, .english)
        model.integration.accept("12345")
        model.integration.activateRequestedText()
        for _ in 0..<500 where model.integration.working { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.textLanguageChoice, "12345")
        XCTAssertTrue(session.textFields.translatedText.isEmpty)
        await model.translateText("12345", forceSource: .english)
        XCTAssertEqual(session.textFields.resolvedTarget, .russian)
        XCTAssertNil(model.textLanguageChoice)
        model.camera = CameraModel(packages: model.packages, backend: IntegrationMT())
        for (text, source) in [("The library opens at nine.", SpeechLanguage.english), ("Где находится ближайший вокзал?", .russian)] {
            let picture = NSImage(size: NSSize(width: 1200, height: 250), flipped: false) { rect in
                NSColor.white.setFill(); rect.fill()
                (text as NSString).draw(at: NSPoint(x: 30, y: 110), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
                return true
            }
            model.requestScreenImage(try XCTUnwrap(picture.cgImage(forProposedRect: nil, context: nil, hints: nil)))
            XCTAssertTrue(model.importingScreenImage)
            model.activateRequestedScreenImage()
            for _ in 0..<1200 where model.importingScreenImage || !model.camera.translation.complete {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(model.camera.translation.complete, model.camera.error ?? "Image incomplete")
            XCTAssertEqual(model.camera.source, source)
            XCTAssertEqual(model.camera.target, pair.pair?.other(than: source))
            XCTAssertEqual(model.languages, pair)
            XCTAssertEqual(defaults.string(forKey: "translationTarget"), "en")
        }
        await model.closeCamera()
        await session.unload()
    }

    func testExternalTextFollowsMainTargetAcrossRequests() async throws {
        let pipeline = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let defaults = UserDefaults.standard
        let saved = model.languages
        let packages = model.packages
        let oldAuto = packages.autoTranslation
        let oldSelection = packages.selectedTranslation
        let oldKeys = ["selectedTranslationModel", AutoTranslation.preferenceKey].map { ($0, defaults.object(forKey: $0)) }
        defer {
            model.integration.cancel()
            model.languages = saved
            packages.selectTranslation(oldSelection)
            packages.setAutoTranslation(oldAuto)
            for (name, value) in oldKeys { defaults.set(value, forKey: name) }
        }
        await packages.restore()
        // The test also runs on a Mac with no downloaded Index weights.
        packages.setAutoTranslation(true)
        packages.selectTranslation(.index9B)
        await pipeline.prepare(PipelineFiles(asr: nil, translation: FileManager.default.temporaryDirectory, voices: [:], translationModel: .index9B), memorySaving: false)
        let pair = LanguageSelection(sourceID: "ru", targetID: "en", automaticRequested: false)
        model.languages = pair
        model.integration.accept("Добрый день.")
        XCTAssertEqual(model.languages, pair)
        XCTAssertEqual(defaults.string(forKey: "translationTarget"), "en")
        XCTAssertTrue(model.pairTranslationReady)
        XCTAssertEqual(model.pairTranslation, .voxNexus)
        // A queued language observer may run between accepting and presenting.
        // Unloading the session here used to cancel the pending input.
        await model.applyAutoTranslation()
        XCTAssertTrue(model.integration.working)
        XCTAssertTrue(model.externalOperation)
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
    func testScreenDenialOffersFileAndOnlyRechecksAccessOnReturn() async {
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        var checks = 0, requests = 0, settings = 0
        var allowed = false
        let integration = MacIntegration(model: model, screenAccess: .init(
            granted: { checks += 1; return allowed },
            request: { requests += 1; return false },
            openSettings: { settings += 1 }))
        integration.refreshPermissions()
        integration.requestScreenCapture()
        XCTAssertEqual(checks, 0)
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(settings, 0)

        integration.perform(.screenRegion)
        for _ in 0..<100 where integration.unavailable { await Task.yield() }
        XCTAssertTrue(integration.needsScreenCapture)
        XCTAssertFalse(integration.needsAccessibility)
        XCTAssertTrue(integration.message?.contains(MacShortcutAction.imageOpen.title) == true)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(settings, 0)
        integration.perform(.screenRegion)
        integration.requestScreenCapture()
        XCTAssertEqual(settings, 1)
        XCTAssertEqual(requests, 1)
        integration.refreshPermissions()
        XCTAssertTrue(integration.needsScreenCapture)
        allowed = true
        integration.refreshPermissions()
        XCTAssertNil(integration.message)
        XCTAssertFalse(integration.needsScreenCapture)
        XCTAssertFalse(integration.unavailable)
        XCTAssertFalse(model.importingScreenImage)
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(settings, 1)
    }

    func testImageImportDismissesOnlyTheScreenNotice() {
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        let integration = model.integration
        integration.showPermissionWarning(.screen)
        integration.dismissScreenCaptureNotice()
        XCTAssertNil(integration.message)
        XCTAssertFalse(integration.needsScreenCapture)
        integration.showPermissionWarning(.selection)
        integration.dismissScreenCaptureNotice()
        XCTAssertTrue(integration.needsAccessibility)
        XCTAssertNotNil(integration.message)
    }

    func testCancelledScreenRequestIgnoresLateDenial() async {
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer()))
        var pending: CheckedContinuation<Bool, Never>?
        let integration = MacIntegration(model: model, screenAccess: .init(
            granted: { false },
            request: { await withCheckedContinuation { pending = $0 } },
            openSettings: { XCTFail("Unexpected Settings") }))
        integration.showMain = { XCTFail("Cancelled request must not reopen Kat") }
        integration.perform(.screenRegion)
        for _ in 0..<100 where pending == nil { await Task.yield() }
        XCTAssertNotNil(pending)
        integration.cancel()
        pending?.resume(returning: false)
        await Task.yield()
        XCTAssertFalse(integration.unavailable)
        XCTAssertNil(integration.message)
    }

    func testRestoreSingleShortcutKeepsOtherBindingsAndRejectsConflicts() throws {
        let suite = "kat.shortcut.restore." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = MacShortcutSettings(defaults: defaults, selectionManagedBySystem: false)
        let submit = MacShortcut(keyCode: 36, modifiers: .command, character: "\r")
        XCTAssertNil(settings.set(submit, for: .submit))
        XCTAssertNil(settings.set(nil, for: .cancel))
        XCTAssertNil(settings.set(nil, for: .imageOpen))
        let escape = MacShortcutAction.cancel.defaultShortcut
        XCTAssertNil(settings.set(escape, for: .cancel))
        let restored = MacShortcutSettings(defaults: defaults, selectionManagedBySystem: false)
        XCTAssertEqual(restored.shortcut(for: .cancel), escape)
        XCTAssertEqual(restored.shortcut(for: .submit), submit)
        XCTAssertNil(restored.shortcut(for: .imageOpen))
        let open = MacShortcutAction.imageOpen.defaultShortcut
        XCTAssertNil(restored.set(open, for: .submit))
        XCTAssertNotNil(restored.set(open, for: .imageOpen))
        XCTAssertEqual(restored.shortcut(for: .submit), open)
        XCTAssertNil(restored.shortcut(for: .imageOpen))
    }
    func testGlobalShortcutChangesSkipDuplicateRegistrationsDuringRecording() throws {
        let suite = "kat.shortcut.changes." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = MacShortcutSettings(defaults: defaults, selectionManagedBySystem: false)
        var changes: [[MacShortcutAction: MacShortcut]] = []
        let token = settings.globalShortcuts.sink { changes.append($0) }
        defer { token.cancel() }
        XCTAssertEqual(changes.count, 1)
        XCTAssertNil(settings.set(nil, for: .submit))
        settings.recordingAction = nil
        XCTAssertEqual(changes.count, 1, "Local-only changes must leave Carbon bindings alone")
        settings.recordingAction = .screenRegion
        XCTAssertNil(settings.set(nil, for: .screenRegion))
        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual(changes.last, [:])
        settings.recordingAction = nil
        XCTAssertEqual(changes.count, 3)
        XCTAssertEqual(changes.last, [.selectedText: MacShortcutAction.selectedText.defaultShortcut])
        settings.reset()
        XCTAssertEqual(changes.count, 4)
        XCTAssertEqual(changes.first, changes.last)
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
        let actions: [MacShortcutAction] = [.selectedText, .screenRegion]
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
    func testRegionCaptureKeepsNativeDetailUpToOCRLimit() {
        let retina = ScreenRegionCapture.pixelSize(for: CGSize(width: 940, height: 325), scale: 2)
        XCTAssertEqual(retina.width, 1880)
        XCTAssertEqual(retina.height, 650)
        let wide = ScreenRegionCapture.pixelSize(for: CGSize(width: 3000, height: 2000), scale: 2)
        XCTAssertEqual(wide.width, CameraModel.maximumPixelSize)
        XCTAssertEqual(wide.height, 2048)
        let tall = ScreenRegionCapture.pixelSize(for: CGSize(width: 900, height: 3600), scale: 1)
        XCTAssertEqual(tall.width, 768)
        XCTAssertEqual(tall.height, CameraModel.maximumPixelSize)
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
    func testBusyServiceReportsErrorWithoutOpeningKatOrReplacingPendingText() {
        let pipeline = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let integration = model.integration
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally(); integration.cancel() }
        var opens = 0
        integration.showMain = { opens += 1 }
        var error: NSString?
        board.setString("First request", forType: .string)
        integration.translateSelection(board, userData: nil, error: &error)
        XCTAssertNil(error)
        XCTAssertEqual(opens, 0)
        board.clearContents()
        board.setString("Second request", forType: .string)
        let revision = board.changeCount
        integration.translateSelection(board, userData: nil, error: &error)
        XCTAssertEqual(error as String?, L10n.text("Сейчас выполняется другая операция. Дождитесь её завершения и повторите."))
        XCTAssertEqual(integration.text, "First request")
        XCTAssertEqual(integration.textRequestID, 0)
        XCTAssertTrue(integration.quickWorking)
        XCTAssertNil(integration.message)
        XCTAssertEqual(opens, 0)
        XCTAssertEqual(board.changeCount, revision)
    }
    func testServicesRoutesToQuickResultAndPreservesMainText() async throws {
        let pipeline = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let oldLanguages = model.languages
        defer { model.languages = oldLanguages; model.integration.cancel() }
        model.languages = LanguageSelection(sourceID: "en", targetID: "ru", automaticRequested: true)
        await model.packages.restore()
        await pipeline.prepare(PipelineFiles(asr: nil, translation: FileManager.default.temporaryDirectory, voices: [:], translationModel: .index9B), memorySaving: false)
        model.selectInputMode(.text)
        await pipeline.run(audio: nil, text: "Existing draft result", source: .english, target: .russian,
                           speakResult: false, inputMode: "text", thermal: "nominal", resultMode: .text)
        let integration = model.integration
        var copied: [String] = []
        integration.quickCopy = { copied.append($0); return true }
        var mainOpened = 0
        integration.showMain = { mainOpened += 1 }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var error: NSString?
        integration.translateSelection(board, userData: nil, error: &error)
        XCTAssertNotNil(error); XCTAssertEqual(integration.text, "")
        board.setString("The library opens at nine.", forType: .string); error = nil
        integration.translateSelection(board, userData: nil, error: &error)
        XCTAssertNil(error); XCTAssertTrue(integration.quickWorking); XCTAssertEqual(mainOpened, 0)
        XCTAssertEqual(integration.textRequestID, 0)
        integration.accept("Must not replace the pending source")
        XCTAssertEqual(integration.text, "The library opens at nine.")
        XCTAssertEqual(integration.textRequestID, 0)
        XCTAssertTrue(model.languages.automaticActive(in: .text))
        XCTAssertEqual(model.languages.runtimeTarget, .russian)
        // The popup starts the request independently of any primary window.
        for _ in 0..<200 where integration.quickWorking { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(integration.quickWorking)
        XCTAssertEqual(pipeline.textFields.sourceText, "Existing draft result")
        XCTAssertFalse(pipeline.textFields.translatedText.isEmpty)
        XCTAssertEqual(pipeline.quickFields.sourceText, "The library opens at nine.")
        XCTAssertFalse(pipeline.quickFields.translatedText.isEmpty)
        XCTAssertEqual(pipeline.activeMode, .quick)
        XCTAssertEqual(model.inputMode, .text)
        integration.dismissQuickResult()
        XCTAssertNil(integration.quickResult)
        XCTAssertFalse(model.externalOperation)
        XCTAssertEqual(copied, [pipeline.quickFields.translatedText])
        integration.accept("Cancel before the main window appears")
        model.cancel(); integration.activateRequestedText()
        XCTAssertFalse(integration.working); XCTAssertFalse(model.externalOperation)
        XCTAssertTrue(pipeline.textFields.translatedText.isEmpty)
        await pipeline.unload()
    }
    func testQuickShortcutIntentRoutesOptionalInputWithoutReadOrReplacement() throws {
        let inbox = MacQuickIntentInbox()
        var delivered: [String?] = []
        inbox.deliver = { delivered.append($0); return true }
        try inbox.receive("  selected text  ")
        try inbox.receive(nil)
        try inbox.receive("  ")
        XCTAssertEqual(delivered, ["selected text", nil, nil])
        XCTAssertThrowsError(try inbox.receive(String(repeating: "a", count: 1024 * 1024 + 1)))
        XCTAssertEqual(delivered.count, 3)
        inbox.deliver = { _ in false }
        XCTAssertThrowsError(try inbox.receive("busy"))
        XCTAssertEqual(delivered.count, 3)
    }

    func testQuickCaptureExposesNativeRecorderBoundaries() {
        let recorder = AudioRecorder()
        let capture: any MacQuickAudioCapture = recorder
        var end: Int?
        capture.onBoundary = { samples, _ in end = samples }
        recorder.onBoundary?(16_000, false)
        XCTAssertEqual(end, 16_000)
        capture.onBoundary = nil
        XCTAssertNil(recorder.onBoundary)
    }

    func testQuickDictationPublishesWithoutCopyingAndDrainsOnlyTheTail() async throws {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        var arguments = saved
        arguments[AutoTranslation.preferenceKey] = true
        arguments["selectedTranslationModel"] = TranslationModel.voxNexus.rawValue
        arguments["memorySaving"] = false
        arguments["recordingPreprocessing"] = true
        arguments["recordingPreviewVerification"] = false
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
        let pipeline = ConversationPipeline(asr: QuickSegmentASR(), translator: IntegrationMT(),
                                            speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let integration = model.integration
        defer { integration.cancel() }
        let selection = LanguageSelection(sourceID: "en", targetID: "ru")
        try XCTSkipIf(model.onlineVoice, "Requires offline test defaults")
        await model.packages.restore()
        if let issue = model.quickVoiceIssue(selection) {
            throw XCTSkip("English recognition (\(model.recognitionPreference)) is unavailable. \(issue)")
        }
        try XCTSkipUnless(model.quickTranslationReady(selection),
            "Local en-ru translation unavailable. Vox bundled: \(CompactPack.voxAvailable), auto: \(model.packages.autoTranslation)")
        try XCTSkipIf([.serious, .critical].contains(ProcessInfo.processInfo.thermalState),
                      "Preview suspended due to thermal pressure")
        integration.quickMicrophoneAccess.status = { .authorized }
        integration.quickMicrophoneAccess.request = { XCTFail("No system prompt"); return false }
        var copied = [String]()
        var revision = 1
        integration.quickPasteboardRevision = { revision }
        integration.quickCopy = { copied.append($0); return true }
        for (cancel, newerCopy) in [(true, false), (false, true), (false, false)] {
            let capture = QuickSegmentCapture()
            integration.quickRecorderFactory = { capture }
            integration.openQuickInput()
            let state = try XCTUnwrap(integration.quickResult)
            state.selection = selection
            state.automaticSpeech = false
            state.draft = "Existing draft"
            integration.toggleQuickMicrophone()
            for _ in 0..<500 where state.microphonePhase == .starting { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(state.microphonePhase, .recording)
            let boundary = try XCTUnwrap(capture.onBoundary)
            boundary(20 * 16_000, false)
            for _ in 0..<500 where pipeline.quickFields.displayedTranslation.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertTrue(state.readyForFields)
            XCTAssertTrue(pipeline.isRecordingPreview)
            XCTAssertEqual(pipeline.activeMode, .quick)
            XCTAssertEqual(pipeline.quickFields.sourceText, "Opening.")
            XCTAssertEqual(pipeline.quickFields.displayedTranslation, "Translated: Opening.")
            XCTAssertFalse(pipeline.quickFields.isCompletedTranslation)
            XCTAssertEqual(state.draft, "Existing draft")
            XCTAssertTrue(copied.isEmpty)
            if cancel {
                integration.dismissQuickResult()
                boundary(24 * 16_000, false)
                for _ in 0..<500 where pipeline.isBusy { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertFalse(pipeline.isRecordingPreview)
                XCTAssertTrue(pipeline.quickFields.displayedTranslation.isEmpty)
                XCTAssertTrue(copied.isEmpty)
            } else {
                if newerCopy { revision += 1 }
                integration.toggleQuickMicrophone()
                for _ in 0..<500 where integration.quickWorking { try await Task.sleep(for: .milliseconds(10)) }
                XCTAssertNil(state.error)
                XCTAssertEqual(state.draft, "Opening. Tail.")
                XCTAssertTrue(pipeline.quickFields.isCompletedTranslation)
                XCTAssertEqual(state.copied, !newerCopy)
                XCTAssertEqual(copied, newerCopy ? [] : ["Translated: Opening. Translated: Tail."])
            }
            XCTAssertFalse(capture.isRecording)
            XCTAssertNil(capture.onBoundary)
            XCTAssertFalse(model.externalOperation)
            XCTAssertTrue(pipeline.voiceFields.sourceText.isEmpty)
            XCTAssertTrue(pipeline.textFields.sourceText.isEmpty)
        }
        await pipeline.unload()
    }

    func testQuickReopeningKeepsUnsubmittedDraftUntilDismissal() throws {
        let model = AppModel(session: ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(),
            speech: IntegrationSpeech(), player: IntegrationPlayer()))
        let integration = model.integration
        defer { integration.cancel() }
        integration.quickCopy = { _ in XCTFail("No translation was requested"); return false }
        integration.openQuickInput()
        let input = try XCTUnwrap(integration.quickResult)
        input.draft = "Unfinished paragraph"
        integration.openQuickInput()
        XCTAssertTrue(integration.quickResult === input)
        XCTAssertEqual(integration.quickResult?.draft, "Unfinished paragraph")
        XCTAssertFalse(integration.quickWorking)

        input.source = input.draft
        input.readyForFields = true
        input.draft += " with edits"
        integration.openQuickInput()
        XCTAssertTrue(integration.quickResult === input)
        XCTAssertEqual(integration.quickResult?.draft, "Unfinished paragraph with edits")
        integration.dismissQuickResult()
        integration.openQuickInput()
        XCTAssertFalse(integration.quickResult === input)
        XCTAssertEqual(integration.quickResult?.draft, "")
    }

    func testQuickSwapUsesDetectedLanguageOnlyForCurrentManualDraft() {
        let input = MacQuickTranslationState(source: "", manual: true, selection: .init(automaticRequested: true))
        input.draft = "Guten Morgen"
        let fallback = LanguageSelection(sourceID: "en", targetID: "ru", automaticRequested: true)
        XCTAssertEqual(input.reversedSelection(detected: .german), fallback)
        input.readyForFields = true
        XCTAssertEqual(input.reversedSelection(detected: .german),
                       LanguageSelection(sourceID: "en", targetID: "de", automaticRequested: true))
        XCTAssertEqual(input.reversedSelection(detected: .english), fallback)
        input.draft = "Доброе утро"
        XCTAssertEqual(input.reversedSelection(detected: .german), fallback)
        input.selection = LanguageSelection()
        input.readyForFields = true
        XCTAssertEqual(input.reversedSelection(detected: .german), LanguageSelection(sourceID: "en", targetID: "ru"))
    }

    func testQuickLanguageReturnRequiresUnambiguousMatch() {
        let index = LanguageSearchIndex(languages: TranslationLanguage.online, interfaceLanguage: "en")
        let input = MacQuickTranslationState(source: "", manual: true, languageIndex: index)
        XCTAssertGreaterThan(index.matchingRows(query: "en").count, 1)
        XCTAssertEqual(input.languageForReturn(query: " EN  "), "en")
        XCTAssertEqual(input.languageForReturn(query: "Русский"), "ru")
        XCTAssertEqual(input.languageForReturn(query: "German"), "de")
        XCTAssertNil(input.languageForReturn(query: "germ"))
        XCTAssertEqual(input.languageForReturn(query: "japan"), "ja")
        XCTAssertNil(input.languageForReturn(query: " "))
        XCTAssertNil(input.languageForReturn(query: "e"))
        XCTAssertNil(input.languageForReturn(query: "abcxyz"))
        let restricted = LanguageSearchIndex(languages: [.details(.english)], interfaceLanguage: "en")
        let limited = MacQuickTranslationState(source: "", languageIndex: restricted)
        XCTAssertNil(limited.languageForReturn(query: "ru"))
        XCTAssertNil(limited.languageForReturn(query: ""))
    }

    func testQuickKeysRespectCompositionAndHeldEscape() {
        let state = MacQuickTranslationState(source: "", manual: true)
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], repeated: Bool = false,
                 composing: Bool = false) -> MacQuickTranslationPanel.KeyAction? {
            MacQuickTranslationPanel.keyAction(code, modifiers: flags, repeated: repeated,
                                               markedText: composing, state: state)
        }
        XCTAssertNil(key(53, composing: true))
        XCTAssertNil(key(36, composing: true))
        XCTAssertNil(key(76, composing: true))
        XCTAssertNil(key(36, .shift))
        XCTAssertNil(key(36, .command))
        XCTAssertEqual(key(36), .submit)
        XCTAssertEqual(key(76), .submit)
        XCTAssertEqual(key(36, repeated: true), .consume)
        state.languageSide = .target
        XCTAssertNil(key(53, composing: true))
        XCTAssertNil(key(36))
        XCTAssertEqual(key(53), .back)
        state.languageSide = nil
        XCTAssertEqual(key(53, repeated: true), .consume)
        XCTAssertEqual(key(53), .close)
        state.microphonePhase = .starting
        XCTAssertEqual(key(36), .consume)
        state.microphonePhase = .recording
        XCTAssertEqual(key(36), .stopRecording)
        state.microphonePhase = .finishing
        XCTAssertEqual(key(36), .consume)
    }

    func testQuickAutoCopyPreservesNewerClipboardAndAllowsExplicitCopy() async throws {
        let suite = "kat.quick.copy." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = MacQuickWindowPreferences(defaults: defaults)
        let selection = LanguageSelection(sourceID: "en", targetID: "ru")
        preferences.save(selection)
        preferences.saveAutomaticSpeech(false)
        let pipeline = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(),
                                            speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let integration = MacIntegration(model: model, quickPreferences: preferences)
        model.integration = integration
        defer { integration.cancel() }
        try XCTSkipIf(model.chatAccount.router.enabled, "Requires offline test defaults")
        await model.packages.restore()
        try XCTSkipUnless(model.quickTranslationReady(selection), "Requires English to Russian translation")
        await pipeline.prepare(PipelineFiles(asr: nil, translation: FileManager.default.temporaryDirectory, voices: [:],
                                             translationModel: .index9B), memorySaving: false, resultMode: .text)
        var revision = 1, writes: [String] = []
        integration.quickPasteboardRevision = { revision }
        integration.quickCopy = { writes.append($0); revision += 1; return true }
        integration.openQuickInput()
        let input = try XCTUnwrap(integration.quickResult)
        input.draft = "The library is open."
        integration.submitQuickInput()
        revision += 1 // Another app copied before the request finished.
        for _ in 0..<500 where integration.quickWorking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(pipeline.quickFields.isCompletedTranslation)
        XCTAssertTrue(writes.isEmpty)
        XCTAssertFalse(input.copied)
        integration.copyQuickResult()
        XCTAssertEqual(writes, [pipeline.quickFields.translatedText])
        XCTAssertTrue(input.copied)

        input.draft = "The train is late."
        integration.submitQuickInput()
        for _ in 0..<500 where integration.quickWorking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(input.copied)
        XCTAssertEqual(writes.count, 2)
        XCTAssertEqual(writes.last, pipeline.quickFields.translatedText)

        integration.acceptSelection("The library is closed.")
        let selected = try XCTUnwrap(integration.quickResult)
        revision += 1
        for _ in 0..<500 where integration.quickWorking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(pipeline.quickFields.isCompletedTranslation)
        XCTAssertFalse(selected.copied)
        XCTAssertEqual(writes.count, 2)
        integration.copyQuickResult()
        XCTAssertTrue(selected.copied)
        XCTAssertEqual(writes.count, 3)
        XCTAssertEqual(writes.last, pipeline.quickFields.translatedText)
        await pipeline.unload()
    }

    func testQuickDraftInvalidatesOnlyPreviousSubmission() {
        let state = MacQuickTranslationState(source: "", manual: true)
        state.draft = "First"
        state.source = state.draft
        state.readyForFields = true
        state.copied = true
        state.draft = "First"
        XCTAssertTrue(state.readyForFields)
        state.draft = "Second"
        XCTAssertEqual(state.draft, "Second")
        XCTAssertFalse(state.readyForFields)
        XCTAssertFalse(state.copied)
        XCTAssertTrue(state.source.isEmpty)

        state.choices = [.english, .russian]
        state.draft = "New direction"
        XCTAssertTrue(state.choices.isEmpty)
        state.error = "Missing permission"
        state.microphoneRecovery = .permission
        state.draft = "Type instead"
        XCTAssertNil(state.error)
        XCTAssertNil(state.microphoneRecovery)

        state.microphonePhase = .finishing
        state.readyForFields = true
        state.copied = true
        state.source = "Transcript"
        state.draft = state.source
        state.microphonePhase = .idle
        XCTAssertTrue(state.readyForFields)
        XCTAssertTrue(state.copied)
        XCTAssertEqual(state.draft, state.source)
    }

    func testQuickLayoutIgnoresStreamingPrefixesAndTimerTicks() {
        let state = MacQuickTranslationState(source: "A long sentence.")
        state.readyForFields = true
        var fields = ConversationFields()
        func key() -> MacQuickTranslationPanel.LayoutKey {
            .init(state: state, fields: fields, technical: false)
        }
        let initial = key()
        for i in 1...100 {
            fields.partialTranslation = String(repeating: "abc ", count: i)
            state.microphoneElapsed = Double(i)
            XCTAssertEqual(key(), initial)
        }
        state.languageSide = .target
        XCTAssertNotEqual(key(), initial)
        state.languageSide = nil
        state.error = "Error"
        XCTAssertNotEqual(key(), initial)

        let manual = MacQuickTranslationState(source: "", manual: true)
        manual.readyForFields = true
        let empty = MacQuickTranslationPanel.LayoutKey(state: manual, fields: ConversationFields(), technical: false)
        let preview = MacQuickTranslationPanel.LayoutKey(state: manual, fields: fields, technical: false)
        XCTAssertNotEqual(empty, preview)
        XCTAssertNil(preview.finalText)
        let height = MacQuickTranslationPanel.contentHeight(manual: true, draft: "Sample",
            result: String(repeating: "Long translation. ", count: 100), choices: 0, width: 420)
        XCTAssertGreaterThan(height, MacQuickTranslationPanel.minimumSize(
            manual: true, hasResult: true, pickingLanguage: false).height)
        XCTAssertLessThanOrEqual(height, 440)
    }

    func testQuickInputAndSelectedTextCopyOnlyCompletedResults() async throws {
        let pipeline = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: pipeline)
        let oldLanguages = model.languages
        defer { model.integration.cancel(); model.languages = oldLanguages }
        try XCTSkipIf(model.chatAccount.router.enabled, "Requires offline test defaults")
        model.languages = LanguageSelection(sourceID: "en", targetID: "ru", automaticRequested: false)
        await model.packages.restore()
        try XCTSkipUnless(model.pairTranslationReady, "Requires an installed test translation package")
        await pipeline.prepare(PipelineFiles(asr: nil, translation: FileManager.default.temporaryDirectory, voices: [:],
                                             translationModel: .index9B), memorySaving: false, resultMode: .text)
        model.selectInputMode(.text)
        let integration = model.integration
        var opened = 0, copied: [String] = []
        integration.showMain = { opened += 1 }
        integration.quickCopy = { copied.append($0); return true }
        integration.openQuickInput()
        let input = try XCTUnwrap(integration.quickResult)
        XCTAssertTrue(input.manual)
        XCTAssertFalse(input.loading)
        integration.submitQuickInput()
        XCTAssertTrue(copied.isEmpty)
        input.draft = "A quick translation"
        XCTAssertTrue(copied.isEmpty)
        integration.submitQuickInput()
        for _ in 0..<500 where integration.quickWorking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(integration.quickWorking)
        XCTAssertEqual(copied, [pipeline.quickFields.translatedText])
        XCTAssertFalse(copied.first?.isEmpty ?? true)
        XCTAssertTrue(input.copied)
        let completed = MacQuickTranslationPanel.LayoutKey(state: input, fields: pipeline.quickFields, technical: false)
        XCTAssertEqual(completed.finalText, copied.first)
        input.draft = "Different text"
        let editing = MacQuickTranslationPanel.LayoutKey(state: input, fields: pipeline.quickFields, technical: false)
        XCTAssertNil(editing.finalText)
        XCTAssertFalse(input.copied)
        XCTAssertFalse(input.readyForFields)
        XCTAssertEqual(copied.count, 1)
        XCTAssertEqual(opened, 0)
        XCTAssertEqual(integration.textRequestID, 0)
        XCTAssertTrue(pipeline.textFields.sourceText.isEmpty)
        integration.dismissQuickResult()
        XCTAssertNil(integration.quickResult)
        integration.acceptSelection("The library is open.")
        let selected = try XCTUnwrap(integration.quickResult)
        XCTAssertFalse(selected.manual)
        for _ in 0..<500 where integration.quickWorking { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(integration.quickWorking)
        XCTAssertEqual(copied.count, 2)
        XCTAssertEqual(copied.last, pipeline.quickFields.translatedText)
        XCTAssertTrue(selected.copied)
        XCTAssertEqual(opened, 0)
        XCTAssertEqual(integration.textRequestID, 0)
        XCTAssertTrue(pipeline.textFields.sourceText.isEmpty)
        integration.dismissQuickResult()
        XCTAssertNil(integration.quickResult)
        await pipeline.unload()
    }

    func testQuickWindowSettingsKeepAutoDefaultAndPersistIndependentLanguageSizeSpeech() throws {
        let suite = "kat.quick.userprefs." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = MacQuickWindowPreferences(defaults: defaults)
        let main = LanguageSelection(sourceID: "ru", targetID: "en", automaticRequested: false, twoWay: true)
        XCTAssertEqual(store.selection(fallback: main).targetID, "en")
        XCTAssertTrue(store.selection(fallback: main).automaticRequested)
        XCTAssertFalse(store.selection(fallback: main).twoWay)
        XCTAssertEqual(store.selection(fallback: main, selectedText: true), main)
        var changed = store.selection(fallback: main)
        changed.selectSource("en")
        changed.selectTarget("vi")
        store.save(changed)
        store.saveAutomaticSpeech(false)
        store.saveSize(NSSize(width: 720, height: 480), manual: true)
        let reopened = MacQuickWindowPreferences(defaults: defaults)
        XCTAssertEqual(reopened.selection(fallback: main), changed)
        XCTAssertEqual(reopened.selection(fallback: main, selectedText: true), changed)
        XCTAssertFalse(reopened.automaticSpeech(fallback: true))
        XCTAssertEqual(reopened.size(manual: true), NSSize(width: 720, height: 480))
        XCTAssertNil(reopened.size(manual: false))
        reopened.saveSize(NSSize(width: CGFloat.infinity, height: 100), manual: true)
        XCTAssertEqual(reopened.size(manual: true), NSSize(width: 720, height: 480))
        let found = MacQuickTranslationPanel.constrainedSize(NSSize(width: 720,height: 480),
            minimum: MacQuickTranslationPanel.minimumSize(manual: true, hasResult: false, pickingLanguage: false),
            visible: NSRect(x:0,y:0,width:500,height:300))
        XCTAssertEqual(found, NSSize(width:500,height:300))
        XCTAssertEqual(reopened.size(manual: true),NSSize(width:720,height:480))
        XCTAssertNil(defaults.object(forKey:"translationSource"))
        XCTAssertNil(defaults.object(forKey:"automaticSpeechText"))
    }

    func testQuickPanelPositionPersistsOnlyExplicitMovesAndClampsAfterMonitorRemoval() throws {
        let suite = "kat.quick.position." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let store = MacQuickPanelPosition(defaults:defaults)
        XCTAssertNil(store.read())
        let last = NSPoint(x:-1100,y:800)
        store.save(last)
        XCTAssertEqual(MacQuickPanelPosition(defaults:defaults).read(),last)
        let left = NSRect(x:-1500,y:80,width:1500,height:900)
        let right = NSRect(x:0,y:80,width:1440,height:900)
        XCTAssertEqual(MacQuickPanelPosition.closestVisibleArea(to:last,screens:[right,left]),left)
        let expanded = MacQuickPanelPosition.frame(topLeft:last,visible:left,size:NSSize(width:420,height:320))
        XCTAssertEqual(expanded.minX,last.x)
        XCTAssertEqual(expanded.maxY,last.y)
        let fallback = try XCTUnwrap(MacQuickPanelPosition.closestVisibleArea(to:last,screens:[right]))
        let moved = MacQuickPanelPosition.frame(topLeft:last,visible:fallback,size:NSSize(width:420,height:320))
        XCTAssertTrue(right.contains(moved))
        XCTAssertEqual(store.read(),last,"Automatic clamp must not overwrite the user's saved location")
        store.save(NSPoint(x:CGFloat.infinity,y:100))
        XCTAssertEqual(store.read(),last,"Invalid coordinates are ignored")
    }

    func testNativeResizeRecordsAllEdgeAndCornerChangesAndIgnoresDisplayRelocation() throws {
        XCTAssertTrue(MacQuickTranslationPanel.windowStyle.contains(.resizable))
        XCTAssertTrue(MacQuickTranslationPanel.windowStyle.contains(.nonactivatingPanel))
        XCTAssertFalse(MacQuickTranslationPanel.windowStyle.contains(.titled))
        let suite = "kat.quick.native-resize." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = MacQuickWindowPreferences(defaults:defaults)
        let store = MacQuickPanelPosition(defaults:defaults)
        let before = NSRect(x:100,y:100,width:420,height:260)
        let initial = NSPoint(x:before.minX,y:before.maxY)
        let allEdgesAndCorners = [
            NSRect(x:80,y:100,width:440,height:280), // upper left
            NSRect(x:100,y:100,width:440,height:280), // upper right
            NSRect(x:80,y:80,width:440,height:280), // lower left
            NSRect(x:100,y:80,width:440,height:280), // lower right
            NSRect(x:100,y:100,width:420,height:280), // top
            NSRect(x:100,y:80,width:420,height:280), // bottom
            NSRect(x:80,y:100,width:440,height:260), // left
            NSRect(x:100,y:100,width:440,height:260) // right
        ]
        for frame in allEdgesAndCorners {
            store.save(initial);prefs.saveSize(before.size,manual:true)
            let expected = NSPoint(x:frame.minX,y:frame.maxY)
            XCTAssertEqual(prefs.commitLiveResize(before:before,after:frame,manual:true,displayChanged:false),expected)
            XCTAssertEqual(prefs.size(manual:true),frame.size)
            XCTAssertEqual(store.read(),expected)
        }
        store.save(initial);prefs.saveSize(before.size,manual:true)
        XCTAssertNil(prefs.commitLiveResize(before:before,after:allEdgesAndCorners[0],manual:true,displayChanged:true))
        XCTAssertEqual(prefs.size(manual:true),before.size)
        XCTAssertEqual(store.read(),initial)
        XCTAssertNil(prefs.commitLiveResize(before:before,after:before,manual:true,displayChanged:false))
        XCTAssertNil(prefs.size(manual:false))
    }

    func testOpenQuickPanelReflowsUsingLiveDisplaySnapshotWithoutSavingClamp() throws {
        let suite = "kat.quick.display-change." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let prefs = MacQuickWindowPreferences(defaults:defaults)
        let store = MacQuickPanelPosition(defaults:defaults)
        let point = NSPoint(x:-1100,y:800), size = NSSize(width:680,height:400)
        let left = NSRect(x:-1500,y:0,width:1500,height:900)
        let right = NSRect(x:0,y:0,width:500,height:300)
        store.save(point);prefs.saveSize(size,manual:true)
        XCTAssertEqual(MacQuickPanelPosition.visibleArea(topLeft:point,pointer:.zero,screens:[right,left]),left)
        let disconnected = try XCTUnwrap(MacQuickPanelPosition.visibleArea(topLeft:point,pointer:.zero,screens:[right]))
        let bounded = MacQuickPanelPosition.frame(topLeft:point,visible:disconnected,size:size)
        XCTAssertTrue(right.contains(bounded))
        XCTAssertEqual(store.read(),point)
        XCTAssertEqual(prefs.size(manual:true),size)
        let returned = try XCTUnwrap(MacQuickPanelPosition.visibleArea(topLeft:point,pointer:.zero,screens:[right,left]))
        let restored = MacQuickPanelPosition.frame(topLeft:point,visible:returned,size:size)
        XCTAssertEqual(restored.size,size)
        XCTAssertEqual(restored.minX,point.x)
        XCTAssertEqual(restored.maxY,point.y)
        XCTAssertNil(MacQuickPanelPosition.visibleArea(topLeft:point,pointer:.zero,screens:[]))
    }

    func testQuickResultFitsShortTextAndBoundsLongText() {
        let short = MacQuickTranslationPanel.contentHeight(manual: false, draft: "", result: "Hello.", choices: 0, width: 420)
        let long = MacQuickTranslationPanel.contentHeight(manual: false, draft: "", result: String(repeating: "A long sentence. ", count: 300), choices: 0, width: 420)
        let manual = MacQuickTranslationPanel.contentHeight(manual: true, draft: "", result: "", choices: 0, width: 420)
        XCTAssertLessThanOrEqual(short, 160)
        XCTAssertGreaterThan(long, short)
        XCTAssertLessThanOrEqual(long, 340)
        XCTAssertGreaterThanOrEqual(manual, 216)
        XCTAssertLessThanOrEqual(manual, 240)
    }

    func testQuickResultPlacementWithinVisibleScreen() {
        let area = NSRect(x: -1600, y: 80, width: 1600, height: 900)
        for corner in [NSPoint(x: area.minX, y: area.minY), NSPoint(x: area.maxX, y: area.minY),
                       NSPoint(x: area.minX, y: area.maxY), NSPoint(x: area.maxX, y: area.maxY)] {
            let frame = MacQuickTranslationPanel.placement(pointer: corner, visible: area, size: NSSize(width: 420, height: 240))
            XCTAssertTrue(area.contains(frame))
        }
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
        let snapshot = try XCTUnwrap(picture.cgImage(forProposedRect: nil, context: nil, hints: nil))
        // Capture may finish before the main window is recreated.
        model.requestScreenImage(snapshot)
        XCTAssertTrue(model.importingScreenImage)
        let window = NSWindow(contentRect: NSRect(x: 50, y: 50, width: 1000, height: 820), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ConversationView(model: model))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        for _ in 0..<2400 where !model.camera.translation.complete { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(model.usingCamera)
        XCTAssertEqual(model.camera.screenPresentation, .overlay)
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
        model.camera.screenPresentation = .compare
        // A second capture while Image is already selected must still import.
        model.requestScreenImage(snapshot)
        for _ in 0..<2400 where model.importingScreenImage || model.camera.recognizing || model.camera.translation.working { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(model.screenImageRequestID, 2)
        XCTAssertEqual(model.camera.screenPresentation, .overlay)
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
    func testSelectedQuickTranslationAfterCompletedScreenCaptureKeepsImageAndReloadsNextScene() async throws {
        let session = ConversationPipeline(asr: IntegrationASR(), translator: IntegrationMT(), speech: IntegrationSpeech(), player: IntegrationPlayer())
        let model = AppModel(session: session)
        try XCTSkipIf(model.chatAccount.router.enabled, "Requires offline test defaults")
        let oldLanguages = model.languages
        let suite = "kat.quick.image-handoff." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName:suite))
        defer {
            model.integration.cancel()
            model.languages = oldLanguages
            defaults.removePersistentDomain(forName:suite)
        }
        model.languages = LanguageSelection(sourceID:"en",targetID:"ru",automaticRequested:false)
        await model.packages.restore()
        try XCTSkipUnless(model.pairTranslationReady, "Requires a local translation test package")
        model.camera = CameraModel(packages:model.packages, backend:IntegrationMT(), beforePreparing: { [weak model] in
            await model?.unload()
        })
        model.integration = MacIntegration(model:model,quickPreferences:MacQuickWindowPreferences(defaults:defaults))
        var copied:[String] = []
        model.integration.quickCopy = { copied.append($0); return true }
        func picture(_ text:String) throws -> CGImage {
            let image = NSImage(size:NSSize(width:900,height:250),flipped:false) { rect in
                NSColor.white.setFill();rect.fill()
                (text as NSString).draw(at:NSPoint(x:28,y:108),withAttributes:[.font:NSFont.systemFont(ofSize:40),.foregroundColor:NSColor.black])
                return true
            }
            return try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
        model.requestScreenImage(try picture("The library opens at nine."))
        model.activateRequestedScreenImage()
        for _ in 0..<2400 where model.importingScreenImage || model.camera.recognizing || model.camera.translation.working || !model.camera.translation.complete {
            try await Task.sleep(for:.milliseconds(25))
        }
        XCTAssertTrue(model.usingCamera)
        XCTAssertTrue(model.camera.translation.complete,model.camera.error ?? "Image incomplete")
        XCTAssertTrue(model.camera.translation.ready)
        let imageBefore = try XCTUnwrap(model.camera.image)
        let blocksBefore = model.camera.translation.translated.map(\.translation)
        model.camera.editedTranslation = "Synthetic edited image text"
        let languagesBefore = model.languages
        XCTAssertFalse(model.externalOperation)
        model.integration.acceptSelection("The nearest station is here.")
        for _ in 0..<1000 where model.integration.quickWorking || model.externalOperation { try await Task.sleep(for:.milliseconds(10)) }
        let quick = try XCTUnwrap(model.integration.quickResult)
        XCTAssertNil(quick.error)
        XCTAssertTrue(session.quickFields.isCompletedTranslation)
        XCTAssertEqual(copied,[session.quickFields.translatedText])
        XCTAssertTrue(model.usingCamera)
        XCTAssertFalse(model.camera.translation.ready,"Idle image model must yield for the quick result")
        XCTAssertTrue(model.camera.translation.complete)
        XCTAssertTrue(model.camera.image === imageBefore)
        XCTAssertEqual(model.camera.translation.translated.map(\.translation),blocksBefore)
        XCTAssertEqual(model.camera.editedTranslation,"Synthetic edited image text")
        XCTAssertEqual(model.languages,languagesBefore)
        XCTAssertFalse(model.externalOperation)
        model.integration.dismissQuickResult()
        model.requestScreenImage(try picture("The museum is open."))
        model.activateRequestedScreenImage()
        for _ in 0..<2400 where model.importingScreenImage || model.camera.recognizing || model.camera.translation.working || !model.camera.translation.complete {
            try await Task.sleep(for:.milliseconds(25))
        }
        XCTAssertTrue(model.usingCamera)
        XCTAssertTrue(model.camera.translation.complete,model.camera.error ?? "Second image incomplete")
        XCTAssertTrue(model.camera.translation.ready)
        XCTAssertTrue(model.camera.translation.translated.map(\.original).joined().lowercased().contains("museum"))
        XCTAssertEqual(copied.count,1)
        await model.closeCamera()
        await session.unload()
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

    func testHistorySearchMatchesFullTextAndKeepsOriginals() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("HistorySearch-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TranslationHistory(root: root)
        let short = String(repeating: "猫", count: 70) + " Café"
        let long = String(repeating: "👩🏾‍💻 ", count: 500) + "Café Москва" + String(repeating: "猫", count: 300)
        _ = try await store.save(original: short, translation: "Строка", source: .english, target: .russian)
        _ = try await store.save(original: "Document", translation: long, source: .english, target: .russian)
        let entries = try await store.list()
        let first = try XCTUnwrap(entries.first { $0.text?.original == short })
        let second = try XCTUnwrap(entries.first { $0.text?.translation == long })
        let audio = HistoryEntry(id: UUID(), createdAt: Date(), source: .english, text: second.text,
                                 hasAudio: true, kind: .originalRecording)
        let noText = HistoryEntry(id: UUID(), createdAt: Date(), source: .english, text: nil, hasAudio: true)
        let rows = [second, audio, first, noText]
        let result = try await HistorySearch(query: "  cAFE\n", entries: rows).find()
        XCTAssertEqual(result.request, HistorySearch(query: "cAFE", entries: rows))
        XCTAssertNotEqual(result.request, HistorySearch(query: "new", entries: rows))
        XCTAssertNotEqual(result.request, HistorySearch(query: "cAFE", entries: [first]))
        XCTAssertEqual(result.visible.map(\.id), [second.id, first.id])
        XCTAssertEqual(result.matches[first.id]?.original, short)
        XCTAssertNil(result.matches[first.id]?.translation)
        let snippet = try XCTUnwrap(result.matches[second.id]?.translation)
        XCTAssertTrue(snippet.contains("Café Москва"))
        XCTAssertTrue(snippet.hasPrefix("…") && snippet.hasSuffix("…"))
        XCTAssertLessThanOrEqual(snippet.count, HistoryPreview.limit + 2)
        XCTAssertEqual(result.visible.first?.text?.translation, long)
        let hidden = try await HistorySearch(query: "МОСКВА", entries: [audio, noText]).find()
        XCTAssertTrue(hidden.visible.isEmpty)
        let original = try await HistorySearch(query: "doc", entries: [audio, noText]).find()
        XCTAssertEqual(original.visible.map(\.id), [audio.id])
        XCTAssertTrue(HistorySearch(query: "  \n", entries: rows).entries.isEmpty)
    }

    func testHistoryPreviewCollapsesWhitespaceAtUnicodeBoundary() {
        let prefix = String(repeating: "👩🏾‍💻", count: HistoryPreview.limit - 1)
        XCTAssertEqual(HistoryPreview.text(prefix + " \r\n\t末尾"), prefix + " …")
        XCTAssertEqual(HistoryPreview.text(prefix + "猫\n\n\n"), prefix + "猫")
        XCTAssertEqual(HistoryPreview.text(" A\r\n\r\n\tB\n C "), "A B C")
        XCTAssertFalse(HistoryPreview.isLong("A\r\nB\r\nC"))
    }

    func testHistoryImagePreviewReadsSizedFileAndRejectsInvalidData() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 40,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
        let image = try XCTUnwrap(historyImagePreview(at: url, maxPixelSize: 20))
        XCTAssertEqual(image.width, 20)
        XCTAssertEqual(image.height, 10)
        try Data("invalid".utf8).write(to: url, options: .atomic)
        XCTAssertNil(historyImagePreview(at: url, maxPixelSize: 20))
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

@MainActor private final class QuickSegmentCapture: MacQuickAudioCapture {
    private let audio = CapturedAudio(samples: Array(repeating: 0.125, count: 24 * 16_000))
    var isRecording = false
    var elapsedPublisher: AnyPublisher<Double, Never> { Just(0.0).eraseToAnyPublisher() }
    var onLimit: (() -> Void)?
    var onInterruption: ((String) -> Void)?
    var onBoundary: ((Int, Bool) -> Void)?
    var finalSpeechEnd: Int { audio.samples.count }
    var previewSnapshot: RecordingPreviewCoordinator.Snapshot? {
        { [audio] range in CapturedAudio(samples: Array(audio.samples[range])) }
    }
    func start(silenceSeconds: Double, limitMinutes: Double) async throws { isRecording = true }
    func stop() async throws -> CapturedAudio { isRecording = false; return audio }
    func cancel() { isRecording = false }
}

private actor QuickSegmentASR: ASRBackend {
    func load(modelURL: URL) async throws {}
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        ASRResult(text: audio.durationSeconds < 12 ? "Tail." : "Opening.", language: .english, processingSeconds: 0)
    }
    nonisolated func cancel() {}
    func unload() async {}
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
