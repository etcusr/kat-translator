import XCTest

/// Uses the isolated presentation build; no model inference or device data changes.
final class VoiceCaptionScrollTests: XCTestCase {
    @MainActor func testShortResult() { check(long: false) }
    @MainActor func testLongResult() { check(long: true) }

    @MainActor private func check(long: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        app.launchEnvironment["KAT_PUBLICATION_FIXTURE"] = "1"
        app.launchEnvironment["KAT_PUBLICATION_LONG_VOICE"] = long ? "1" : "0"
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-appInterfaceLanguage", "ru", "-selectedTranslationModel", "index-translate-2b-q4km",
            "-automaticLanguage", "NO", "-translationAuto", "NO", "-translationSource", "en", "-translationTarget", "ru",
            "-automaticSpeechVoice", "NO", "-showTechnicalInfo", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["voice.translation.text"].waitForExistence(timeout: 30))
        let source = app.buttons["language.source"], target = app.buttons["language.target"]
        let reading = app.scrollViews["voice.reading"]
        let initialHeight = source.frame.height
        shot(long, "automatic")
        reading.swipeDown()
        XCTAssertTrue(source.isHittable)
        XCTAssertEqual(source.value as? String, "en")
        XCTAssertEqual(target.value as? String, "ru")
        XCTAssertEqual(source.frame.height, initialHeight, accuracy: 1, "Caption visibility must not resize the language card")
        shot(long, "top")
        let start = reading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -35)))
        shot(long, "manual")
        reading.swipeDown()
        XCTAssertEqual(source.frame.height, initialHeight, accuracy: 1)
        shot(long, "returned")
        app.segmentedControls.firstMatch.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["text.translation.text"].waitForExistence(timeout: 10))
        XCTAssertEqual(source.value as? String, "en")
        shot(long, "text")
    }
    @MainActor private func shot(_ long: Bool, _ state: String) {
        for (index, screen) in XCUIScreen.screens.enumerated() {
            let image = XCTAttachment(screenshot: screen.screenshot())
            image.name = "voice-captions-\(long ? "long" : "short")-\(state)-screen\(index)"
            image.lifetime = .keepAlways; add(image)
        }
    }
}
