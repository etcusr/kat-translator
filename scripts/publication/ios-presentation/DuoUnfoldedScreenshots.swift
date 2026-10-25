import XCTest

/// The owner opens Duo in Device Hub first. Do not change its hinge or orientation here.
final class DuoUnfoldedScreenshots: XCTestCase {
    @MainActor func testRussianInnerDisplay() {
        #if targetEnvironment(simulator)
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        app.launchEnvironment["KAT_PUBLICATION_FIXTURE"] = "1"
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-appInterfaceLanguage", "ru", "-selectedTranslationModel", "index-translate-2b-q4km",
            "-automaticLanguage", "NO", "-translationAuto", "NO", "-translationSource", "en", "-translationTarget", "ru",
            "-automaticSpeechVoice", "NO", "-showTechnicalInfo", "NO"]
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["voice.translation.text"].waitForExistence(timeout: 60))
        XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Open Duo to its inner display in Device Hub")
        print("INNER_APP_FRAME \(app.frame)")
        if !app.staticTexts["voice.original.text"].exists { app.buttons["voice.original.disclosure"].tap() }
        shot("00-voice-fresh")
        // Bring the reading viewport to its top for the publication capture.
        app.scrollViews["voice.reading"].swipeDown()
        shot("01-voice")
        let text=app.segmentedControls.firstMatch.buttons.element(boundBy: 1)
        text.tap()
        expectation(for: NSPredicate(format: "selected == true"), evaluatedWith: text)
        waitForExpectations(timeout: 15)
        XCTAssertEqual(app.staticTexts["text.translation.text"].label, "Добрый день! Я хотел бы забронировать номер на двоих. Завтрак включён?")
        shot("02-text")
        app.buttons["settings.open"].tap()
        XCTAssertTrue(app.buttons["settings.category.models"].waitForExistence(timeout: 10))
        shot("04-settings")
        #endif
    }
    @MainActor private func shot(_ name: String) {
        for (index, screen) in XCUIScreen.screens.enumerated() {
            let attachment=XCTAttachment(screenshot: screen.screenshot())
            attachment.name="publication-duo-inner-ru-\(name)-screen\(index)"
            attachment.lifetime = .keepAlways; add(attachment)
        }
        print("INNER_SCENE \(name)")
    }
}
