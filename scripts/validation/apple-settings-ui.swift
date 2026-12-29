import XCTest
#if os(macOS)
import AppKit
#endif

/// Add to an external UI-test runner targeting an already installed development app.
/// Activates Kat without changing launch defaults; never downloads, removes or selects a model.
final class SettingsNavigationUITests: XCTestCase {
    #if os(iOS) && targetEnvironment(simulator) && KAT_SETTINGS_AX
    @MainActor private func launchLanguageFixture(_ language: String = "en", activeOptions: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        app.launchArguments = ["-appInterfaceLanguage", language, "-AppleLanguages", "(" + language + ")",
            "-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-translationSource", "ru", "-translationTarget", "en", "-automaticLanguage", "NO",
            "-automaticSpeechText", activeOptions ? "YES" : "NO", "-automaticSpeechVoice", "NO", "-chatGPTTranslationMode", "offline"]
        if activeOptions { app.launchArguments += ["-twoWayTranslation", "YES"] }
        app.launch()
        let open = app.buttons["settings.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
        expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: open)
        waitForExpectations(timeout: 20)
        return app
    }

    @MainActor func testQuickSetupKeepsDownloadsInScrollView() {
        for language in ["en", "ru"] {
            let app = launchLanguageFixture(language)
            defer { app.terminate() }
            app.buttons["settings.open"].tap()
            let setup = app.buttons["settings.setup"]
            XCTAssertTrue(setup.waitForExistence(timeout: 10))
            setup.tap()
            let form = app.scrollViews.containing(.textField, identifier: "setup.search.targets").firstMatch
            XCTAssertTrue(form.waitForExistence(timeout: 90))
            let toggle = form.switches["setup.automaticRequiredWiFi"].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 30))
            let bar = app.otherElements["setup.bar"].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 10))
            // Accessibility sizes intentionally keep the actions in the scroll view.
            let fixed = !form.descendants(matching: .any)["setup.bar"].exists
            if fixed { XCTAssertLessThanOrEqual(form.frame.maxY, bar.frame.minY + 1) }
            for _ in 0..<6 where !toggle.isHittable {
                // Drag the margin to avoid scrolling either nested language list.
                let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.86))
                let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.23))
                start.press(forDuration: 0.15, thenDragTo: end)
            }
            XCTAssertTrue(toggle.isHittable)
            XCTAssertLessThanOrEqual(toggle.frame.maxY, bar.frame.minY + 1)
            let original = toggle.value as? String
            toggle.tap()
            XCTAssertNotEqual(toggle.value as? String, original)
            toggle.tap()
            XCTAssertEqual(toggle.value as? String, original)
        }
    }

    @MainActor private func stopSearching(_ app: XCUIApplication, query: String = "German") {
        let labels = ["Close", "Cancel", "Cancel Search", "Закрыть", "Отмена", "Отменить", "Cancelar", "Cerrar", "İptal", "Kapat"]
        let cancel = app.navigationBars.buttons.matching(
            NSPredicate(format: "label IN %@ AND identifier != %@ AND identifier != %@", labels, "language.close", "sheet.done")).firstMatch
        // On iPad the navigation bar stays visible and the field offers Clear instead.
        if cancel.exists && cancel.isHittable {
            cancel.tap()
        } else {
            let search = app.searchFields.firstMatch
            let clear = search.buttons.matching(NSPredicate(format: "label IN %@", ["Clear text", "Clear Text", "Очистить текст", "Очистить", "Borrar texto", "Borrar", "Metni sil", "Temizle"])).firstMatch
            let button = clear.exists ? clear : search.buttons.firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            // A single visible button within the populated field is the clear control.
            if !clear.exists { XCTAssertEqual(search.buttons.count, 1) }
            XCTAssertTrue(button.isHittable)
            button.tap()
        }
        XCTAssertNotEqual(app.searchFields.firstMatch.value as? String, query)
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 {
            if element.exists && element.isHittable && element.frame.midY < app.frame.height * 0.86 { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.68))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.42))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor private func revealAdditional(_ element: XCUIElement, in app: XCUIApplication) {
        let scroll = app.scrollViews.containing(.button, identifier: "translation.additional").firstMatch
        for attempt in 0..<5 {
            if element.isHittable { return }
            if attempt == 0 {
                capture(app, "additional-before-scroll")
                print("Additional frame=\(element.frame), scroll=\(scroll.exists ? scroll.frame : .zero)")
            }
            guard scroll.exists, scroll.frame.height > 44 else { break }
            let above = element.frame.midY < scroll.frame.midY
            let from = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.25 : 0.80))
            let to = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: above ? 0.80 : 0.25))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        capture(app, "additional-after-scroll")
        print("Additional final frame=\(element.frame), scroll=\(scroll.exists ? scroll.frame : .zero)")
        XCTAssertTrue(element.isHittable)
    }

    @MainActor func testAdditionalTranslationOptionsCollapseWithoutChangingSelection() {
        let app = launchLanguageFixture(activeOptions: true)
        defer { app.terminate() }
        app.segmentedControls.buttons["Text"].tap()
        let additional = app.buttons["translation.additional"]
        let twoWay = app.switches["language.twoWay"]
        let automaticSpeech = app.switches["language.automaticSpeech"]
        XCTAssertTrue(additional.waitForExistence(timeout: 10))
        revealAdditional(additional, in: app)
        XCTAssertFalse(twoWay.exists)
        XCTAssertFalse(automaticSpeech.exists)
        XCTAssertFalse(app.buttons["translation.tone"].exists)
        XCTAssertTrue((additional.value as? String ?? "").contains("Two-way translation"))
        additional.tap()
        XCTAssertTrue(twoWay.waitForExistence(timeout: 10))
        let original = twoWay.value as? String
        let speech = automaticSpeech.exists ? automaticSpeech.value as? String : nil
        revealAdditional(additional, in: app)
        additional.tap()
        XCTAssertFalse(twoWay.exists)
        XCTAssertFalse(automaticSpeech.exists)
        additional.tap()
        XCTAssertTrue(twoWay.waitForExistence(timeout: 10))
        XCTAssertEqual(twoWay.value as? String, original)
        if let speech { XCTAssertEqual(automaticSpeech.value as? String, speech) }
    }

    @MainActor func testLargeLanguageSearchAndReturn() {
        let app = launchLanguageFixture()
        defer { app.terminate() }
        let source = app.buttons["language.source"]
        let target = app.buttons["language.target"]
        XCTAssertTrue(source.isHittable)
        XCTAssertTrue(target.isHittable)
        let original = source.value as? String
        let translated = target.value as? String
        capture(app, "31-language-pair")
        target.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("German")
        let match = app.buttons["language.option.de"]
        capture(app, "32-target-search")
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertTrue(match.isHittable)
        stopSearching(app)
        XCTAssertTrue(app.buttons["language.close"].isHittable)
        app.buttons["language.close"].tap()
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertEqual(source.value as? String, original)
        XCTAssertEqual(target.value as? String, translated)
        source.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("German")
        XCTAssertTrue(match.waitForExistence(timeout: 5))
        XCTAssertTrue(match.isHittable)
        capture(app, "33-source-search")
        match.tap()
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertEqual(source.value as? String, "de")
        XCTAssertEqual(target.value as? String, translated)
        capture(app, "34-selected-source")
    }

    @MainActor func testLargeVoiceSearchAndDownloads() {
        let app = launchLanguageFixture()
        defer { app.terminate() }
        let target = app.buttons["language.target"].value as? String
        app.buttons["settings.open"].tap()
        let models = app.buttons["settings.category.models"]
        XCTAssertTrue(models.waitForExistence(timeout: 10))
        models.tap()
        let voices = app.buttons["settings.category.voices"]
        reveal(voices, in: app)
        voices.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("German")
        let german = app.buttons["voices.language.de"]
        capture(app, "35-voice-search")
        XCTAssertTrue(german.waitForExistence(timeout: 5))
        XCTAssertTrue(german.isHittable)
        stopSearching(app)
        let back = app.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.isHittable)
        back.tap()
        let downloads = app.buttons["settings.category.downloads"]
        XCTAssertTrue(voices.waitForExistence(timeout: 10))
        reveal(downloads, in: app)
        downloads.tap()
        let cellular = app.switches["models.allowCellular"].firstMatch
        reveal(cellular, in: app)
        XCTAssertEqual(cellular.value as? String, "0")
        capture(app, "36-download-settings")
        back.tap()
        XCTAssertTrue(voices.waitForExistence(timeout: 10))
        back.tap()
        XCTAssertTrue(models.waitForExistence(timeout: 10))
        app.buttons["sheet.done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["language.target"].value as? String, target)
    }

    @MainActor private func localizedPicker(_ locale: String, germanQuery: String) throws {
        let app = launchLanguageFixture(locale)
        defer { app.terminate() }
        let source = app.buttons["language.source"], target = app.buttons["language.target"]
        let original = source.value as? String, destination = target.value as? String
        XCTAssertTrue(source.isHittable)
        XCTAssertTrue(target.isHittable)
        func audit(_ position: String) throws {
            capture(app, locale + "-" + position)
            continueAfterFailure = true
            defer { continueAfterFailure = false }
            try app.performAccessibilityAudit(for: .textClipped) { issue in
                if let e = issue.element { print("PICKER_ISSUE", locale, position, e.identifier, e.frame, e.label) }
                else { print("PICKER_ISSUE", locale, position, "no-element") }
                return false
            }
        }
        func search(_ query: String) {
            let field = app.searchFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            field.tap(); field.typeText(query)
        }
        target.tap()
        try audit("target-overview")
        let longQuery = "South Azerbaijani"
        search(longQuery)
        let longLanguage = app.buttons["language.option.azb"]
        XCTAssertTrue(longLanguage.waitForExistence(timeout: 5))
        XCTAssertTrue(longLanguage.isHittable)
        let longTitle = locale == "ru" ? "Азербайджанский (южный)" : Locale(identifier: locale).localizedString(forLanguageCode: "azb") ?? longQuery
        XCTAssertTrue(longLanguage.label.contains(longTitle), longLanguage.label)
        let favorite = app.buttons["language.favorite.azb"]
        let voice = app.buttons["language.voice.azb"]
        XCTAssertTrue(favorite.exists)
        XCTAssertTrue(voice.exists)
        XCTAssertGreaterThanOrEqual(favorite.frame.width, 44)
        XCTAssertGreaterThanOrEqual(voice.frame.width, 44)
        try audit("target-long-search")
        stopSearching(app, query: longQuery)
        app.buttons["language.close"].tap()
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertEqual(source.value as? String, original)
        XCTAssertEqual(target.value as? String, destination)
        source.tap()
        search(germanQuery)
        let german = app.buttons["language.option.de"]
        XCTAssertTrue(german.waitForExistence(timeout: 5))
        XCTAssertTrue(german.isHittable)
        try audit("source-search")
        german.tap()
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertEqual(source.value as? String, "de")
        XCTAssertEqual(target.value as? String, destination)
        app.buttons["settings.open"].tap()
        let models = app.buttons["settings.category.models"]
        XCTAssertTrue(models.waitForExistence(timeout: 10)); models.tap()
        let voices = app.buttons["settings.category.voices"]
        reveal(voices, in: app); voices.tap()
        try audit("voice-overview")
        search(longQuery)
        let longVoice = app.buttons["voices.language.azb"]
        XCTAssertTrue(longVoice.waitForExistence(timeout: 5))
        XCTAssertTrue(longVoice.isHittable)
        XCTAssertTrue(longVoice.label.contains(longTitle), longVoice.label)
        try audit("voice-long-search")
        stopSearching(app, query: longQuery)
        let back = app.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.isHittable); back.tap()
        XCTAssertTrue(voices.waitForExistence(timeout: 10)); back.tap()
        XCTAssertTrue(models.waitForExistence(timeout: 10))
        app.buttons["sheet.done"].firstMatch.tap()
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        XCTAssertEqual(target.value as? String, destination)
        XCTAssertEqual(source.value as? String, "de")
    }

    @MainActor func testLargeLocalizedPickerRU() throws { try localizedPicker("ru", germanQuery: "Deutsch") }
    @MainActor func testLargeLocalizedPickerES() throws { try localizedPicker("es", germanQuery: "aleman") }
    @MainActor func testLargeLocalizedPickerTR() throws { try localizedPicker("tr", germanQuery: "Almanca") }

    @MainActor func testStandardModeButtons() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-appInterfaceLanguage", "ru", "-AppleLanguages", "(ru)", "-chatGPTTranslationMode", "offline",
            "-automaticSpeechVoice", "NO", "-automaticSpeechText", "NO", "-showTechnicalInfo", "NO"]
        app.launch()
        defer { app.terminate() }
        let offline = app.buttons["translation.access.offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
        expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: offline)
        waitForExpectations(timeout: 30)
        for mode in ["offline", "automatic", "online"] {
            let item = app.buttons["translation.access." + mode]
            XCTAssertTrue(item.isHittable)
            XCTAssertEqual(item.isSelected, mode == "offline")
        }
        XCTAssertFalse(app.buttons["translation.access.menu"].exists)
        capture(app, "30-regular-modes")
    }

    @MainActor func testLargeModeMenuAndCancel() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        let examples = [
            ("tr", "Çeviri modu", "Çevrimdışı", "Otomatik", "Çevrimiçi", "İptal"),
            ("es", "Modo de traducción", "Sin conexión", "Auto", "En línea", "Cancelar")
        ]
        for (i, example) in examples.enumerated() {
            let (language, mode, offline, auto, online, cancel) = example
            app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
                "-appInterfaceLanguage", language, "-AppleLanguages", "(" + language + ")",
                "-chatGPTTranslationMode", "offline", "-chatGPTContentApproved", "NO",
                "-chatGPTMicrophoneTranscriptApproved", "NO", "-automaticSpeechVoice", "NO",
                "-automaticSpeechText", "NO", "-showTechnicalInfo", "NO"]
            app.launch()
            let menu = app.buttons["translation.access.menu"]
            XCTAssertTrue(menu.waitForExistence(timeout: 30))
            expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: menu)
            waitForExpectations(timeout: 30)
            XCTAssertEqual(menu.label, mode)
            XCTAssertEqual(menu.value as? String, offline)
            XCTAssertGreaterThanOrEqual(menu.frame.height, 44)
            capture(app, "2" + String(3*i) + "-mode-" + language)
            menu.tap()
            let automatic = app.buttons[auto].firstMatch
            let network = app.buttons[online].firstMatch
            XCTAssertTrue(automatic.waitForExistence(timeout: 5))
            XCTAssertTrue(network.isHittable)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            capture(app, "2" + String(3*i+1) + "-options-" + language)
            (i == 0 ? network : automatic).tap()
            let alert = app.alerts.firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 8))
            capture(app, "2" + String(3*i+2) + "-consent-" + language)
            let decline = alert.buttons[cancel]
            XCTAssertTrue(decline.isHittable)
            decline.tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
            XCTAssertTrue(menu.isHittable)
            XCTAssertEqual(menu.value as? String, offline)
            XCTAssertFalse(app.buttons["translation.access.connect"].exists)
            app.terminate()
        }
    }

    /// Opt-in because the standard runner counts its three navigation tests.
    @MainActor func testLargeLocalizedOCR() throws {
        try checkOCRSettings(auditing: false)
    }

    @MainActor func testLargeLocalizedOCRTextClipping() throws {
        try checkOCRSettings(auditing: true)
    }

    @MainActor private func checkOCRSettings(auditing: Bool) throws {
        for (locale, title, toggle, action) in [
            ("es", "Reconocimiento de texto", "Usar OCR de código abierto", "Descargar"),
            ("ru", "Распознавание текста", "Включить открытый OCR", "Скачать"),
            ("tr", "Metin tanıma", "Açık kaynaklı OCR kullan", "İndir"),
            ("en", "Text recognition", "Use open-source OCR", "Download")
        ] {
            let app = launchLanguageFixture(locale)
            func measure(_ position: String, _ role: String, _ frame: CGRect) {
                guard auditing else { return }
                print("OCR_GEOMETRY", locale, position, role, frame.minX, frame.minY, frame.width, frame.height)
            }
            func audit(_ position: String) throws {
                guard auditing else { return }
                // Capture all reports across the four locales. No exclusions.
                continueAfterFailure = true
                defer { continueAfterFailure = false }
                try app.performAccessibilityAudit(for: .textClipped) { issue in
                    if let element = issue.element {
                        let frame = element.frame
                        print("OCR_ISSUE", locale, position, element.elementType.rawValue,
                              frame.minX, frame.minY, frame.width, frame.height,
                              element.identifier.isEmpty ? "no-identifier" : element.identifier, element.label)
                    } else {
                        print("OCR_ISSUE", locale, position, "no-element")
                    }
                    return false
                }
            }
            defer { app.terminate() }
            let source = try XCTUnwrap(app.buttons["language.source"].value as? String)
            let target = try XCTUnwrap(app.buttons["language.target"].value as? String)
            app.buttons["settings.open"].tap()
            let models = app.buttons["settings.category.models"]
            XCTAssertTrue(models.waitForExistence(timeout: 10))
            models.tap()
            let ocr = app.buttons["settings.category.ocr"]
            XCTAssertTrue(ocr.waitForExistence(timeout: 10))
            XCTAssertEqual(ocr.label, title)
            ocr.tap()
            let option = app.switches["settings.ocr.openSource"].firstMatch
            XCTAssertTrue(option.waitForExistence(timeout: 10))
            capture(app, "41-ocr-" + locale)
            XCTAssertTrue(app.navigationBars[title].exists)
            XCTAssertEqual(option.label, toggle)
            XCTAssertEqual(option.value as? String, "0")
            let explanation = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Apple Vision'")).firstMatch
            if auditing {
                XCTAssertTrue(explanation.waitForExistence(timeout: 5))
                let list = app.collectionViews.containing(.switch, identifier: "settings.ocr.openSource").firstMatch
                let area = list.frame.intersection(app.frame)
                let bar = app.navigationBars[title].frame
                let top = max(area.minY, bar.maxY)
                let visible = CGRect(x: area.minX, y: top, width: area.width, height: area.maxY - top)
                measure("top", "viewport", visible)
                measure("top", "navigation", bar)
                measure("top", "toggle", option.frame)
                measure("top", "explanation", explanation.frame)
                try audit("top")
                try inspectOCRExplanation(in: app, locale: locale, element: explanation, visible: visible,
                                          measure: measure, audit: audit)
            }
            for code in ["eslav", "english"] {
                let identifier = "model.download.ppocr-v5-" + code
                let button = app.buttons[identifier]
                let list = app.collectionViews.containing(.button, identifier: identifier).firstMatch
                // iPad can report a hittable button below the sheet's visible edge.
                func visibility() -> (tappable: Bool, whole: Bool) {
                    guard button.exists && button.isHittable && list.exists else { return (false, false) }
                    let row = button.frame
                    let hit = CGRect(x: row.midX - 22, y: row.midY - 22, width: 44, height: 44)
                    let bounds = list.frame.intersection(app.frame)
                    let top = app.navigationBars[title].frame.maxY
                    let tappable = row.contains(hit) && bounds.contains(hit) && hit.minY >= top
                    return (tappable, tappable && bounds.contains(row) && row.minY >= top)
                }
                for step in 0..<5 {
                    let state = visibility()
                    if state.whole { break }
                    if auditing && state.tappable {
                        // Retain the edge observation before revealing the remainder of the row.
                        let position = code + "-edge" + String(step)
                        measure(position, "button", button.frame)
                        capture(app, "44-ocr-" + position + "-" + locale)
                        try audit(position)
                    }
                    app.swipeUp(velocity: .slow)
                }
                capture(app, "42-ocr-" + code + "-" + locale)
                XCTAssertEqual(button.label, action)
                XCTAssertTrue(button.isEnabled && visibility().whole, identifier + " needs a visible row and tap target")
                measure(code, "button", button.frame)
                try audit(code)
            }
            let back = app.buttons["BackButton"].firstMatch
            XCTAssertTrue(back.isHittable)
            back.tap()
            XCTAssertTrue(ocr.waitForExistence(timeout: 10))
            back.tap()
            XCTAssertTrue(models.waitForExistence(timeout: 10))
            app.buttons["sheet.done"].firstMatch.tap()
            XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 10))
            XCTAssertEqual(app.buttons["language.source"].value as? String, source)
            XCTAssertEqual(app.buttons["language.target"].value as? String, target)
        }
    }

    /// Distinguish an offscreen part of a scrollable paragraph from permanently hidden lines.
    /// Keep the native clipping audit active both before and after moving the paragraph.
    @MainActor private func inspectOCRExplanation(in app: XCUIApplication, locale: String, element: XCUIElement,
                                                  visible: CGRect, measure: (String, String, CGRect) -> Void,
                                                  audit: (String) throws -> Void) throws {
        let start = element.frame
        let text = element.label
        XCTAssertTrue(visible.width >= start.width && visible.height > 100)
        let inset = visible.insetBy(dx: 0, dy: 8)
        let fits = start.height <= inset.height
        var covered: CGFloat = 0
        var fullyVisible = false
        for step in 0..<5 {
            let frame = element.frame
            XCTAssertEqual(element.label, text)
            XCTAssertEqual(frame.height, start.height, accuracy: 1)
            let shown = frame.intersection(inset)
            XCTAssertFalse(shown.isNull)
            XCTAssertEqual(shown.width, frame.width, accuracy: 1)
            let lower = shown.minY - frame.minY
            let upper = shown.maxY - frame.minY
            XCTAssertLessThanOrEqual(lower, covered + 1, "Gap between visible portions of OCR explanation")
            covered = max(covered, upper)
            fullyVisible = lower <= 1 && upper >= frame.height - 1
            if step > 0 {
                let position = "body\(step)"
                measure(position, "explanation", frame)
                capture(app, "43-ocr-" + position + "-" + locale)
                try audit(position)
            }
            if covered >= start.height - 1 && (!fits || fullyVisible) { break }
            let delta = fits ? frame.midY - inset.midY : frame.maxY - inset.maxY + 16
            let distance = min(inset.height * 0.62, max(35, delta))
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: inset.midX, dy: inset.maxY - 30))
            from.press(forDuration: 0.12, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -distance)),
                       withVelocity: .slow, thenHoldForDuration: 0.25)
        }
        XCTAssertGreaterThanOrEqual(covered, start.height - 1)
        if fits { XCTAssertTrue(fullyVisible) }
        print("OCR_COVERAGE", locale, covered, start.height, fullyVisible ? "whole" : "overlap")
        // Start the two package checks from the same position as normal navigation.
        for _ in 0..<3 {
            if element.exists && abs(element.frame.minY - start.minY) <= 1 { break }
            app.swipeDown(velocity: .fast)
        }
        XCTAssertEqual(element.frame.minY, start.minY, accuracy: 1)
    }

    @MainActor func testLargeLocalizedSettings() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        let examples = [
            ("ru", "Готово", "Модели и голоса", "Выбрать снимок без быстрой команды", "Распознавание текста"),
            ("en", "Done", "Models and voices", "Choose a screenshot without a shortcut", "Text recognition"),
            ("es", "Hecho", "Modelos y voces", "Elegir una captura sin un atajo", "Reconocimiento de texto"),
            ("tr", "Tamamlandı", "Modeller ve sesler", "Kestirme olmadan ekran görüntüsü seç", "Metin tanıma")
        ]
        for (i, example) in examples.enumerated().reversed() {
            let (language, doneTitle, modelsTitle, pickerTitle, ocrTitle) = example
            app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
                "-appInterfaceLanguage", language, "-AppleLanguages", "(" + language + ")",
                "-automaticSpeechVoice", "NO", "-automaticSpeechText", "NO", "-showTechnicalInfo", "NO"]
            app.launch()
            let open = app.buttons["settings.open"]
            XCTAssertTrue(open.waitForExistence(timeout: 30))
            let ready = NSPredicate(format: "enabled == true AND hittable == true")
            expectation(for: ready, evaluatedWith: open)
            waitForExpectations(timeout: 30)
            open.tap()
            let models = app.buttons["settings.category.models"]
            let picker = app.buttons["shortcut.pickScreenshot"]
            XCTAssertTrue(models.waitForExistence(timeout: 10))
            XCTAssertEqual(models.label, modelsTitle)
            XCTAssertTrue(app.buttons["sheet.done"].firstMatch.isHittable)
            XCTAssertEqual(app.buttons["sheet.done"].firstMatch.label, doneTitle)
            XCTAssertGreaterThan(models.frame.height, 64)
            XCTAssertTrue(app.buttons["settings.setup"].isHittable)
            capture(app, "0" + String(2*i+1) + "-settings-" + language)
            try app.performAccessibilityAudit(for: .textClipped)
            models.tap()
            let ocr = app.buttons["settings.category.ocr"]
            XCTAssertTrue(ocr.waitForExistence(timeout: 10))
            XCTAssertEqual(ocr.label, ocrTitle)
            XCTAssertTrue(ocr.isHittable)
            XCTAssertTrue(app.buttons["sheet.done"].firstMatch.isHittable)
            capture(app, "0" + String(2*i+2) + "-models-" + language)
            try app.performAccessibilityAudit(for: .textClipped)
            XCTAssertTrue(app.navigationBars[modelsTitle].exists)
            let back = app.buttons["BackButton"].firstMatch
            XCTAssertTrue(back.isHittable)
            back.tap()
            XCTAssertTrue(models.waitForExistence(timeout: 10))
            var sawInstall = false
            for _ in 0..<5 {
                sawInstall = sawInstall || app.buttons["shortcut.Kat-preview"].exists
                if picker.exists && picker.isHittable && picker.frame.midY < app.frame.height * 0.74 { break }
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.68))
                let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.48, dy: 0.42))
                from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.15)
            }
            XCTAssertTrue(sawInstall)
            XCTAssertTrue(picker.isHittable)
            XCTAssertEqual(picker.label, pickerTitle)
            capture(app, "1" + String(i) + "-picker-" + language)
            app.buttons["sheet.done"].firstMatch.tap()
            XCTAssertTrue(models.waitForNonExistence(timeout: 5))
            XCTAssertTrue(open.isHittable)
            app.terminate()
        }
    }
    #endif

    @MainActor func testCategoriesAndVoices() throws {
        #if os(macOS)
        let app = XCUIApplication(bundleIdentifier: "org.openoffline.translator.mac")
        #else
        let app = XCUIApplication(bundleIdentifier: "app.kattranslator")
        #endif
        continueAfterFailure = false
        #if targetEnvironment(simulator)
        // Dedicated UI fixture only; physical-device checks preserve launch defaults.
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
                               "-appInterfaceLanguage", "en", "-showTechnicalInfo", "NO"]
        app.launch()
        #else
        app.activate()
        #endif
        let close = element("settings.close", in: app)
        let done = element("sheet.done", in: app)
        if close.exists { click(close) }
        else if done.exists { click(done) }
        let open = element("settings.open", in: app)
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        let ready = expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: open)
        wait(for: [ready], timeout: 60)
        click(open)
        assertPresent("settings.category.models", in: app)
        capture(app, "settings-root")
        tap("settings.setup", in: app)
        assertPresent("setup.recognition", in: app)
        #if os(macOS)
        tap("setup.close", in: app)
        #else
        tap("sheet.done", in: app)
        #endif
        assertPresent("settings.category.models", in: app)

        let categories = [
            ("recording", "settings.recordingMode"),
            ("interface", "settings.interfaceLanguage"),
            ("memory", "settings.automaticModelLoad"),
            ("history", "history.recordText"),
            ("experimental", "settings.recordingPreprocessing"),
            ("about", "settings.copyVersion")
        ]
        for (page, control) in categories {
            tap("settings.category." + page, in: app)
            assertPresent(control, in: app)
            back(in: app)
            assertPresent("settings.category.models", in: app)
        }
        #if os(macOS)
        tap("settings.category.shortcuts", in: app)
        capture(app, "settings-shortcuts")
        back(in: app)
        #endif
        tap("settings.category.models", in: app)
        capture(app, "settings-models")
        for (page, control) in [("translationModels", "model.select.auto"),
                                ("recognitionModels", "settings.recognition.automatic"),
                                ("downloads", "models.allowCellular")] {
            tap("settings.category." + page, in: app)
            assertPresent(control, in: app)
            capture(app, "settings-" + page)
            back(in: app)
            assertPresent("settings.category.voices", in: app)
        }
        tap("settings.category.ocr", in: app)
        #if os(iOS)
        assertPresent("settings.ocr.openSource", in: app)
        #else
        XCTAssertTrue(app.staticTexts["Apple Vision"].waitForExistence(timeout: 5))
        #endif
        back(in: app)
        tap("settings.category.voices", in: app)
        assertPresent("voices.coverage", in: app)
        #if os(macOS)
        let search = app.textFields["voices.search"]
        #else
        let search = app.searchFields.firstMatch
        #endif
        if !search.isHittable {
            #if os(iOS)
            app.swipeDown()
            #endif
        }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        click(search)
        #if os(macOS)
        let board = NSPasteboard.general
        let saved = board.pasteboardItems?.map { item in item.types.compactMap { type in item.data(forType: type).map { (type, $0) } } } ?? []
        defer {
            board.clearContents()
            let items = saved.map { pairs -> NSPasteboardItem in
                let item = NSPasteboardItem(); for (type, data) in pairs { item.setData(data, forType: type) }; return item
            }
            board.writeObjects(items)
        }
        board.clearContents(); board.setString("Russian", forType: .string)
        search.typeKey("v", modifierFlags: .command)
        #else
        search.typeText("Russian\n")
        #endif
        print("SETTINGS_SEARCH " + String(describing: search.value))
        tap("voices.language.ru", in: app)
        capture(app, "settings-russian-voices")
        back(in: app)
        assertPresent("voices.language.ru", in: app)
        #if os(macOS)
        tap("settings.close", in: app)
        #else
        let cancelSearch = app.navigationBars.buttons.matching(NSPredicate(format: "label IN %@", ["Отмена", "Cancel", "Close", "Закрыть"])).firstMatch
        if cancelSearch.exists { click(cancelSearch) }
        tap("sheet.done", in: app)
        #endif
        assertPresent("settings.open", in: app)
    }

    private func element(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func assertPresent(_ id: String, in app: XCUIApplication) {
        #if os(iOS)
        // Scroll only in an already presented category list. A downward
        // gesture during presentation can dismiss the whole sheet.
        if id == "settings.category.models", !element(id, in: app).exists,
           element("settings.category.history", in: app).exists {
            app.collectionViews.firstMatch.swipeDown()
        }
        #endif
        XCTAssertTrue(element(id, in: app).waitForExistence(timeout: 10), "Missing " + id)
    }
    private func tap(_ id: String, in app: XCUIApplication) {
        let item = element(id, in: app)
        #if os(iOS)
        // List creates offscreen rows lazily. The shortcut section can push
        // History and About outside the initial accessibility tree.
        if id.hasPrefix("settings.category."), !item.waitForExistence(timeout: 2) {
            for _ in 0..<3 where !item.exists {
                let list = app.collectionViews.firstMatch
                if list.exists { list.swipeUp(velocity: .slow) }
                else { app.swipeUp(velocity: .slow) }
            }
        }
        #endif
        XCTAssertTrue(item.waitForExistence(timeout: 10), "Missing " + id)
        #if os(iOS)
        for _ in 0..<3 where !item.isHittable { app.swipeUp() }
        #endif
        XCTAssertTrue(item.isHittable, "Not visible " + id)
        #if os(iOS)
        if id == "settings.setup" || id.hasPrefix("settings.category.") || id.hasPrefix("voices.language.") {
            // Exercise the empty trailing portion, not just the title/icon.
            item.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).tap()
            return
        }
        #endif
        click(item)
    }
    private func click(_ item: XCUIElement) {
        #if os(macOS)
        item.click()
        #else
        let banner = XCUIApplication(bundleIdentifier: "com.apple.springboard").descendants(matching: .any).matching(identifier: "NotificationShortLookView").firstMatch
        if banner.exists { banner.swipeUp() }
        item.tap()
        #endif
    }
    private func back(in app: XCUIApplication) {
        #if os(macOS)
        let button = app.buttons.matching(NSPredicate(format: "label IN %@", ["Назад", "Back"])).firstMatch
        #else
        // Newer iOS layouts can put the native back button in a side toolbar.
        let button = app.buttons.matching(identifier: "BackButton").firstMatch
        #endif
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        click(button)
    }
    private func capture(_ app: XCUIApplication, _ name: String) {
        #if os(macOS)
        // XCTest screenshots may fail when the app is on a secondary display.
        guard ProcessInfo.processInfo.environment["KAT_CAPTURE_SETTINGS"] == "1" else {
            print("SETTINGS_PAGE " + name + "\n" + app.debugDescription); return
        }
        #endif
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
}
