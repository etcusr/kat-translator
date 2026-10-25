import XCTest

/// Real screens with prepared text in an isolated simulator-only build; not inference evidence.
final class TabletScreenshots: XCTestCase {
    @MainActor func testEnglish() { capture("en") }
    @MainActor func testRussian() { capture("ru") }
    @MainActor func testSpanish() { capture("es") }
    @MainActor func testTurkish() { capture("tr") }

    @MainActor private func capture(_ language: String) {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        app.launchEnvironment["KAT_PUBLICATION_FIXTURE"] = "1"
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-appInterfaceLanguage", language, "-selectedTranslationModel", "index-translate-2b-q4km",
            "-automaticLanguage", "NO", "-translationAuto", "NO", "-translationSource", "en", "-translationTarget", "ru",
            "-automaticSpeechVoice", "NO", "-automaticSpeechText", "NO", "-showTechnicalInfo", "NO",
            "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["voice.translation.text"].waitForExistence(timeout: 60))
        if !app.staticTexts["voice.original.text"].exists { app.buttons["voice.original.disclosure"].tap() }
        XCTAssertTrue(app.staticTexts["voice.original.text"].waitForExistence(timeout: 10))
        shot(language, "01-voice")
        let text = app.segmentedControls.firstMatch.buttons.element(boundBy: 1)
        wait(text, "hittable == true AND enabled == true")
        text.tap(); wait(text, "selected == true")
        XCTAssertEqual(app.staticTexts["text.translation.text"].label, "Добрый день! Я хотел бы забронировать номер на двоих. Завтрак включён?")
        shot(language, "02-text")
        app.buttons["language.target"].tap()
        XCTAssertTrue(app.buttons["language.close"].waitForExistence(timeout: 10))
        shot(language, "03-languages")
        app.buttons["language.close"].tap()
        app.buttons["settings.open"].tap()
        XCTAssertTrue(app.buttons["settings.category.models"].waitForExistence(timeout: 10))
        shot(language, "04-settings")
        app.buttons["settings.category.models"].tap()
        XCTAssertTrue(app.buttons["settings.category.voices"].waitForExistence(timeout: 10))
        shot(language, "05-models-and-voices")
        app.buttons["settings.category.voices"].tap()
        XCTAssertTrue(app.otherElements["voices.coverage"].exists || app.staticTexts["voices.coverage"].waitForExistence(timeout: 10))
        shot(language, "06-voices")
        app.buttons["BackButton"].firstMatch.tap()
        app.buttons["BackButton"].firstMatch.tap()
        app.buttons["settings.setup"].tap()
        XCTAssertTrue(app.switches["setup.recognition"].waitForExistence(timeout: 10))
        shot(language, "07-quick-setup")
        #endif
    }
    @MainActor private func wait(_ element: XCUIElement, _ predicate: String) {
        expectation(for: NSPredicate(format: predicate), evaluatedWith: element)
        waitForExpectations(timeout: 15)
    }
    @MainActor private func shot(_ language: String, _ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "publication-tablet-\(language)-\(name)"; shot.lifetime = .keepAlways; add(shot)
    }
}
