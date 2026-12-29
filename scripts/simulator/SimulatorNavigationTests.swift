import XCTest

/// Navigation only: no model downloads, recording or inference benchmarks.
final class SimulatorNavigationTests: XCTestCase {
    @MainActor func testMainModesAndLanguageMenus() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("This fixture is restricted to the dedicated iOS Simulator")
        #else
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
                               "-appInterfaceLanguage", "en", "-showTechnicalInfo", "NO"]
        app.launch()
        let settings = app.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        let modes = app.segmentedControls.firstMatch
        XCTAssertTrue(modes.waitForExistence(timeout: 10))
        selectMode(1, in: app)
        XCTAssertTrue(textAction(in: app).waitForExistence(timeout: 10))

        for id in ["language.source", "language.target"] {
            app.buttons[id].tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10))
            search.tap(); search.typeText("German")
            XCTAssertTrue(app.buttons["language.option.de"].waitForExistence(timeout: 10))
            let closeSearch = app.navigationBars.buttons.matching(NSPredicate(format: "label IN %@", ["Close", "Cancel"])).firstMatch
            if closeSearch.exists { closeSearch.tap() }
            app.buttons["language.close"].tap()
        }

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        enterDraft("Hello from Kat Simulator.", in: editor)
        let hideKeyboard = app.buttons.matching(NSPredicate(format: "label IN %@", ["Hide keyboard", "Скрыть клавиатуру"]))
            .allElementsBoundByIndex.first(where: { $0.isHittable })
        hideKeyboard?.tap()
        selectMode(0, in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        selectMode(1, in: app)
        XCTAssertEqual(editor.value as? String, "Hello from Kat Simulator.")
        attach(app, "text-mode")

        app.buttons["toolbar.history"].tap()
        XCTAssertTrue(app.buttons["sheet.done"].waitForExistence(timeout: 10))
        attach(app, "history-empty")
        app.buttons["sheet.done"].tap()

        selectMode(2, in: app)
        let closeCamera = app.buttons["camera.close"]
        XCTAssertTrue(closeCamera.waitForExistence(timeout: 15))
        attach(app, "camera-simulator")
        closeCamera.tap()
        XCTAssertTrue(textAction(in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, "Hello from Kat Simulator.")

        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(textAction(in: app).waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, "Hello from Kat Simulator.")
        app.buttons["text.clear.source"].tap()
        selectMode(0, in: app)
        attach(app, "voice-mode")
        #endif
    }

    @MainActor func testRotationRetainsTextAndReachableControls() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Simulator layout fixture only")
        #else
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
                               "-appInterfaceLanguage", "ru", "-showTechnicalInfo", "NO"]
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        XCTAssertTrue(app.buttons["settings.open"].waitForExistence(timeout: 30))
        selectMode(1, in: app)
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        enterDraft("A sentence retained when the window changes size.", in: editor)
        let hideKeyboard = app.buttons.matching(NSPredicate(format: "label IN %@", ["Hide keyboard", "Скрыть клавиатуру"]))
            .allElementsBoundByIndex.first(where: { $0.isHittable })
        hideKeyboard?.tap()
        selectMode(0, in: app)
        selectMode(1, in: app)
        for orientation: UIDeviceOrientation in [.landscapeLeft, .landscapeRight, .portrait] {
            XCUIDevice.shared.orientation = orientation
            // A resizable/dual-display scene may retain its proportions on rotation.
            // Assert the actual content geometry, not the physical display's aspect ratio.
            print("KAT_LAYOUT requested=\(orientation.rawValue) window=\(app.windows.firstMatch.frame)")
            XCTAssertEqual(editor.value as? String, "A sentence retained when the window changes size.")
            let source = app.descendants(matching: .any).matching(identifier: "text.source.panel").firstMatch
            let target = app.descendants(matching: .any).matching(identifier: "text.target.panel").firstMatch
            XCTAssertTrue(source.exists && target.exists)
            let panels = app.descendants(matching: .any).matching(identifier: "text.panels").firstMatch
            // The accessibility tree can still be applying the 180° transform.
            let settled = expectation(for: NSPredicate { _, _ in
                let a = source.frame, b = target.frame
                return panels.frame.width >= 840
                    ? b.minX > a.minX + a.width * 0.8 && abs(b.minY - a.minY) <= 2
                    : b.minY > a.minY
            }, evaluatedWith: panels)
            wait(for: [settled], timeout: 8)
            let expectedColumns = panels.frame.width >= 840
            if expectedColumns {
                XCTAssertGreaterThan(target.frame.minX, source.frame.minX + source.frame.width * 0.8)
                XCTAssertEqual(target.frame.minY, source.frame.minY, accuracy: 2)
            } else {
                XCTAssertGreaterThan(target.frame.minY, source.frame.minY)
            }
            XCTAssertTrue(textAction(in: app).isHittable)
            XCTAssertTrue(app.buttons["settings.open"].isHittable)
            app.buttons["settings.open"].tap()
            XCTAssertTrue(app.buttons["settings.category.models"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["settings.category.models"].isHittable)
            attach(app, "settings-rotation-\(orientation.rawValue)")
            app.buttons["sheet.done"].tap()
            let language = app.buttons["language.target"]
            for _ in 0..<3 where !language.isHittable { app.scrollViews.firstMatch.swipeDown() }
            XCTAssertTrue(language.isHittable)
            language.tap()
            XCTAssertTrue(app.buttons["language.close"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.searchFields.firstMatch.isHittable)
            attach(app, "languages-rotation-\(orientation.rawValue)")
            app.buttons["language.close"].tap()
            attach(app, "text-rotation-\(orientation.rawValue)")
        }
        app.buttons["text.clear.source"].tap()
        #endif
    }

    // A clean offline install offers the model for download in this slot.
    // These navigation tests must never start a download or a translation.
    @MainActor private func textAction(in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["text.translate", "download.translation"])).firstMatch
    }

    @MainActor func testAutomaticDraftAndOptionalVoices() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("Simulator only")
        #else
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-automaticLanguage", "YES", "-translationTarget", "ru", "-translationSource", "en",
            "-twoWayTranslation", "NO", "-automaticSpeechText", "NO", "-chatGPTTranslationMode", "offline",
            "-appInterfaceLanguage", "en", "-showTechnicalInfo", "NO"]
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(app.buttons["settings.open"].waitForExistence(timeout: 30))
        selectMode(1, in: app)
        let editor = app.textViews.firstMatch
        let language = app.buttons["language.source"]
        let optionalVoice = app.buttons["download.voice"]
        let options = app.buttons["translation.additional"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        XCTAssertEqual(language.value as? String, "auto")
        XCTAssertFalse(optionalVoice.exists)
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        if options.exists {
            options.tap()
            if !app.switches["language.automaticSpeech"].exists {
                XCTAssertTrue(optionalVoice.waitForExistence(timeout: 5))
                XCTAssertTrue(optionalVoice.isEnabled)
            }
            options.tap()
            XCTAssertFalse(optionalVoice.exists)
        }
        enterDraft("Hello", in: editor)
        if app.buttons["Hide keyboard"].exists, app.buttons["Hide keyboard"].isHittable { app.buttons["Hide keyboard"].tap() }
        XCTAssertEqual(editor.value as? String, "Hello")
        attach(app, "automatic-english-draft")
        let english = expectation(for: NSPredicate(format: "value == 'auto:en'"), evaluatedWith: language)
        wait(for: [english], timeout: 10)
        XCTAssertEqual(app.staticTexts["text.source.language"].label, "English")
        XCTAssertEqual(app.buttons["language.target"].value as? String, "ru")
        app.buttons["text.clear.source"].tap()
        enterDraft("gift", in: editor)
        // A second visit must retain the ambiguous draft without a stale English flag.
        if app.buttons["Hide keyboard"].exists, app.buttons["Hide keyboard"].isHittable { app.buttons["Hide keyboard"].tap() }
        selectMode(0, in: app)
        selectMode(1, in: app)
        XCTAssertEqual(editor.value as? String, "gift")
        XCTAssertEqual(language.value as? String, "auto")
        XCTAssertEqual(app.staticTexts["text.source.language"].label, "Auto")
        attach(app, "automatic-ambiguous-draft")
        app.buttons["text.clear.source"].tap()

        // The stored manual source is English. The visible source is French.
        enterDraft("Bonjour", in: editor)
        if app.buttons["Hide keyboard"].exists, app.buttons["Hide keyboard"].isHittable { app.buttons["Hide keyboard"].tap() }
        let french = expectation(for: NSPredicate(format: "value == 'auto:fr'"), evaluatedWith: language)
        wait(for: [french], timeout: 10)
        app.buttons["Swap languages"].tap()
        XCTAssertEqual(language.value as? String, "ru")
        XCTAssertEqual(app.buttons["language.target"].value as? String, "fr")
        XCTAssertEqual(editor.value as? String, "Bonjour")
        app.buttons["text.clear.source"].tap()
        #endif
    }

    @MainActor private func enterDraft(_ text: String, in editor: XCUIElement) {
        // A single uninterrupted batch caught a dropped second character
        // while the editor and draft-language controls were redrawing.
        editor.tap()
        editor.typeText(text)
        XCTAssertEqual(editor.value as? String, text)
    }

    @MainActor private func selectMode(_ index: Int, in app: XCUIApplication) {
        let button = app.segmentedControls.firstMatch.buttons.element(boundBy: index)
        let ready = expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: button)
        wait(for: [ready], timeout: 20)
        button.tap()
        let selected = expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: button)
        wait(for: [selected], timeout: 10)
    }

    @MainActor private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
