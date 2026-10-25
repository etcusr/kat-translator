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
        XCTAssertTrue(app.buttons["text.translate"].waitForExistence(timeout: 10))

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
        editor.tap(); editor.typeText("Hello from Kat Simulator.")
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
        XCTAssertTrue(app.buttons["text.translate"].waitForExistence(timeout: 10))
        XCTAssertEqual(editor.value as? String, "Hello from Kat Simulator.")

        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["text.translate"].waitForExistence(timeout: 10))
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
        editor.tap(); editor.typeText("A sentence retained when the window changes size.")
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
            let expectedColumns = panels.frame.width >= 840
            if expectedColumns {
                XCTAssertGreaterThan(target.frame.minX, source.frame.minX + source.frame.width * 0.8)
                XCTAssertEqual(target.frame.minY, source.frame.minY, accuracy: 2)
            } else {
                XCTAssertGreaterThan(target.frame.minY, source.frame.minY)
            }
            XCTAssertTrue(app.buttons["text.translate"].isHittable)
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
