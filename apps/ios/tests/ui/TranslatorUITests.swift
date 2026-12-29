import XCTest

final class TranslatorUITests: XCTestCase {
    #if targetEnvironment(simulator)
    @MainActor private func previewEvidence(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor private func openPreviewCard(kat: XCUIApplication, shortcuts: XCUIApplication) {
        continueAfterFailure = false
        shortcuts.launch()
        XCTAssertTrue(shortcuts.wait(for: .runningForeground, timeout: 15))
        previewEvidence("00-before-welcome")
        // Only dismiss the English first-launch information page. A Continue
        // button alone could belong to a permission or account prompt.
        let welcome = shortcuts.staticTexts.matching(NSPredicate(
            format: "label IN %@", ["What’s New in Shortcuts", "What's New in Shortcuts"])).firstMatch
        if welcome.waitForExistence(timeout: 8) {
            let next = shortcuts.buttons.matching(NSPredicate(format: "label == %@", "Continue"))
            guard next.count == 1, next.element.isEnabled, next.element.isHittable,
                  shortcuts.state == .runningForeground, !shortcuts.alerts.firstMatch.exists,
                  welcome.exists else {
                return XCTFail("Unexpected Shortcuts welcome screen")
            }
            next.element.tap()
            XCTAssertTrue(welcome.waitForNonExistence(timeout: 10))
        }
        previewEvidence("01-library-before-import")
        XCTAssertFalse(shortcuts.alerts.firstMatch.exists)
        XCTAssertFalse(shortcuts.buttons["Add Shortcut"].firstMatch.exists)
        XCTAssertFalse(shortcuts.descendants(matching: .any)["Kat-preview"].firstMatch.exists)
        kat.launchArguments += ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", "ru",
                                "-automaticModelLoad", "NO", "-showTechnicalInfo", "NO"]
        kat.launch()
        let settings = kat.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        XCTAssertTrue(kat.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: settings)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        settings.tap()
        XCTAssertTrue(kat.buttons["settings.setup"].waitForExistence(timeout: 10))
        let screen = kat.buttons["settings.screenTranslation"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10))
        screen.tap()
        let add = kat.buttons["shortcut.Kat-preview"]
        XCTAssertTrue(add.waitForExistence(timeout: 4))
        XCTAssertTrue(add.isHittable)
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertTrue(kat.staticTexts["shortcut.assignment"].exists)
            XCTAssertTrue(kat.descendants(matching: .any)["shortcut.edit.Kat-preview"].firstMatch.exists)
        }
        add.tap()
        guard shortcuts.wait(for: .runningForeground, timeout: 30) else {
            return XCTFail("Shortcuts did not open")
        }
        let importButton = shortcuts.buttons["Add Shortcut"].firstMatch
        let cancel = shortcuts.buttons["Cancel"].firstMatch
        guard importButton.waitForExistence(timeout: 20),
              shortcuts.staticTexts["Kat-preview"].firstMatch.exists,
              shortcuts.state == .runningForeground, !shortcuts.alerts.firstMatch.exists,
              cancel.isHittable else {
            return XCTFail("Expected the Kat-preview import card")
        }
        previewEvidence("02-import-card")
    }

    /// Card-only smoke test. The workflow must be absent on the disposable simulator.
    @MainActor func testKatPreviewImportFromSettings() throws {
        guard ProcessInfo.processInfo.environment["KAT_SHORTCUTS_UI"] == "1" else {
            throw XCTSkip("Requires a clean English-language simulator with Shortcuts")
        }
        let kat = XCUIApplication()
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        openPreviewCard(kat: kat, shortcuts: shortcuts)
        let add = kat.buttons["shortcut.Kat-preview"]
        let cancel = shortcuts.buttons["Cancel"].firstMatch
        cancel.tap()
        kat.activate()
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        XCTAssertTrue(add.isEnabled)
        let back = kat.navigationBars.buttons["BackButton"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        kat.buttons["settings.iosShortcuts"].tap()
        XCTAssertTrue(kat.buttons["shortcut.Kat-screen"].waitForExistence(timeout: 4))
        XCTAssertTrue(kat.buttons["shortcut.Kat-preview"].isHittable)
        XCTAssertTrue(kat.buttons["shortcut.Kat-voice"].exists)
        XCTAssertTrue(kat.descendants(matching: .any)["shortcut.openKatActions"].firstMatch.isHittable)
    }

    #if KAT_PREVIEW_SYSTEM_TEST && KAT_CAMERA_FIXTURE
    /// Only built for the disposable English simulator. No permission or account taps.
    @MainActor func testKatPreviewSystem() throws {
        let kat = XCUIApplication()
        kat.launchEnvironment["KAT_CAMERA_CASE"] = "preview"
        kat.launchArguments = ["-translationSource", "en", "-translationTarget", "ru",
            "-automaticLanguage", "NO", "-selectedTranslationModel", "voxnexus-mt-06b-q4-0",
            "-automaticSpeechVoice", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        openPreviewCard(kat: kat, shortcuts: shortcuts)
        let install = shortcuts.buttons["Add Shortcut"].firstMatch
        guard shortcuts.state == .runningForeground, !shortcuts.alerts.firstMatch.exists,
              shortcuts.staticTexts["Kat-preview"].firstMatch.exists, install.isHittable else {
            return XCTFail("Unexpected import screen")
        }
        install.tap()
        XCTAssertTrue(install.waitForNonExistence(timeout: 15))
        previewEvidence("03-after-import")
        // iOS 27 can show the editor immediately after import. Confirm persistence
        // from the library on a new launch instead of looking for a tile in the editor.
        shortcuts.terminate()
        verifySavedPreview(shortcuts)
    }

    @MainActor private func verifySavedPreview(_ shortcuts: XCUIApplication) {
        shortcuts.launch()
        let tile = shortcuts.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@", "Kat-preview")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 20))
        XCTAssertFalse(shortcuts.buttons["Add Shortcut"].firstMatch.exists)
        previewEvidence("04-saved-after-relaunch")
    }

    #endif
    #endif

    /// Opt-in upgrade acceptance. Uses existing user-selected files; never plays sound.
    @MainActor func testNativeQ8UpgradeAndDiagnosticFiles() throws {
        guard ProcessInfo.processInfo.environment["KAT_Q8_UPGRADE"] == "1" else {
            throw XCTSkip("Requires the prepared physical-device file fixtures and authorized Q8 download")
        }
        continueAfterFailure = false
        let expectedData = try XCTUnwrap(ProcessInfo.processInfo.environment["KAT_Q8_EXPECTED"]?.data(using: .utf8))
        let expected = try JSONDecoder().decode([[String: String]].self, from: expectedData)
        XCTAssertEqual(expected.count, 4)
        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "ru", "-automaticModelLoad", "NO",
            "-automaticSpeechVoice", "NO", "-showTechnicalInfo", "YES", "-whisperDateTimeRepair", "NO",
            "-recognitionPreference", "whisper", "-translationSource", "ru", "-translationTarget", "en",
            "-automaticLanguage", "NO"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["Модели"].waitForExistence(timeout: 180))
        app.buttons["Модели"].tap()
        let setup = app.buttons["models.languageSetup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 60)); setup.tap()
        let q8 = app.staticTexts["setup.asr.whisper-large-v3-turbo-q8_0"]
        for _ in 0..<8 where !q8.isHittable { app.swipeUp() }
        XCTAssertTrue(q8.exists); XCTAssertTrue(q8.label.contains("Q8"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "874,2")).firstMatch.exists)
        let setupShot = XCTAttachment(screenshot: app.screenshot())
        setupShot.name = "q8-recommended-download"; setupShot.lifetime = .keepAlways; add(setupShot)
        app.buttons["Позже"].tap()
        let installed = app.descendants(matching: .any).matching(identifier: "model.installed.whisper-large-v3-turbo-q8_0").firstMatch
        let download = app.buttons["model.download.whisper-large-v3-turbo-q8_0"]
        for _ in 0..<14 {
            if installed.isHittable || download.isHittable { break }
            app.swipeUp()
        }
        if !installed.exists {
            XCTAssertTrue(download.waitForExistence(timeout: 60)); download.tap()
            print("KAT_Q8_DOWNLOAD_STARTED")
            XCTAssertTrue(installed.waitForExistence(timeout: 900), app.debugDescription)
        }
        print("KAT_Q8_VERIFIED")
        app.buttons["Готово"].tap()
        XCTAssertFalse(app.buttons["voice.prepare"].exists)
        let importer = app.buttons["voice.import"]
        XCTAssertTrue(importer.waitForExistence(timeout: 240), app.debugDescription)
        for (index, name) in ["01-date", "02-time-first", "03-date-first", "04-long"].enumerated() {
            XCTAssertFalse(app.buttons["voice.prepare"].exists)
            XCTAssertTrue(importer.waitForExistence(timeout: 240))
            importer.tap()
            let file = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
            if !file.waitForExistence(timeout: 3) {
                let browse = app.buttons.matching(NSPredicate(format: "label IN %@", ["Browse", "Обзор"])).firstMatch
                XCTAssertTrue(browse.waitForExistence(timeout: 10), app.debugDescription)
                browse.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                let lab = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", "Kat Voice Lab")).firstMatch
                if !lab.waitForExistence(timeout: 2) {
                    let local = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "On My iPhone", "На iPhone")).firstMatch
                    XCTAssertTrue(local.waitForExistence(timeout: 10), app.debugDescription)
                    local.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                }
                for label in ["Kat Voice Lab", "AudioTests"] {
                    let item = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
                    XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
                    item.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                }
            }
            XCTAssertTrue(file.waitForExistence(timeout: 20), app.debugDescription)
            file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                importer.exists && importer.isEnabled
                    && app.staticTexts["voice.translation.text"].exists
                    && app.staticTexts["voice.translation.text"].label == expected[index]["translation"]
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 240), .completed, app.debugDescription)
            XCTAssertEqual(app.staticTexts["voice.original.text"].label, expected[index]["source"])
            XCTAssertFalse(app.buttons["voice.playback.pauseResume"].exists)
            XCTAssertFalse(app.buttons["voice.translation.shareAudio"].isEnabled)
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "q8-file-\(index)"
            shot.lifetime = .keepAlways; add(shot)
            print("KAT_Q8_FILE_OK_\(index)")
        }
        // Verify the production switch hides the diagnostic file action.
        app.terminate()
        for key in ["-showTechnicalInfo", "-automaticModelLoad"] {
            let index = try XCTUnwrap(app.launchArguments.firstIndex(of: key))
            app.launchArguments[index + 1] = key == "-showTechnicalInfo" ? "NO" : "YES"
        }
        let repairIndex = try XCTUnwrap(app.launchArguments.firstIndex(of: "-whisperDateTimeRepair"))
        app.launchArguments.removeSubrange(repairIndex...(repairIndex + 1))
        let recognitionIndex = try XCTUnwrap(app.launchArguments.firstIndex(of: "-recognitionPreference"))
        app.launchArguments[recognitionIndex + 1] = "automatic"
        app.launch()
        XCTAssertTrue(app.buttons["voice.record"].waitForExistence(timeout: 240))
        XCTAssertFalse(app.buttons["voice.import"].exists)
        print("KAT_Q8_DIAGNOSTIC_GATE_OK")
        // This prepared device has no saved date-repair or silence override.
        app.buttons["Настройки"].tap()
        XCTAssertTrue(app.staticTexts["Остановка после тишины, 3 с"].waitForExistence(timeout: 10))
        let repair = app.switches["settings.whisperDateTimeRepair"]
        for _ in 0..<10 where !repair.isHittable { app.swipeUp() }
        XCTAssertTrue(repair.exists)
        XCTAssertEqual(repair.value as? String, "1")
        print("KAT_IOS_RECORDING_DEFAULTS_OK")
    }
    /// Acoustic end-to-end check: a host speaker supplies the phrase after CAPTURE_READY.
    /// No imported audio or typed source text. Caller snapshots/restores preferences.
    @MainActor func testLiveVoiceCycleWithIndex() throws {
        guard ProcessInfo.processInfo.environment["KAT_IOS_VOICE_CYCLE"] == "1" else {
            throw XCTSkip("Opt-in acoustic voice cycle; requires an external speech source")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        // UserDefaults launch arguments are strings; object(as? Bool) readers do not
        // honor "NO". Use typed Settings controls and restore their actual saved values.
        func historyRecording(text: Bool?, audio: Bool?) -> (Bool, Bool) {
            let settings = app.buttons["Настройки"]
            XCTAssertTrue(settings.waitForExistence(timeout: 180))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: settings)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 180), .completed)
            settings.tap()
            var previous: [Bool] = []
            for (identifier, desired) in [("history.recordText", text), ("history.recordAudio", audio)] {
                let control = app.switches[identifier]
                for _ in 0..<10 where !control.isHittable { app.swipeUp() }
                XCTAssertTrue(control.isHittable)
                let value = control.value as? String == "1"
                previous.append(value)
                if let desired, desired != value {
                    control.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
                    let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", desired ? "1" : "0"), object: control)
                    XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
                }
            }
            app.buttons["Готово"].tap()
            return (previous[0], previous[1])
        }
        app.launch()
        let savedHistory = historyRecording(text: false, audio: false)
        app.terminate()
        defer {
            app.terminate(); app.launchArguments = []; app.launchEnvironment = [:]; app.launch()
            _ = historyRecording(text: savedHistory.0, audio: savedHistory.1)
            app.terminate()
        }
        print("KAT_E2E_PHYSICAL_MEMORY_BYTES=\(ProcessInfo.processInfo.physicalMemory)")
        app.launchEnvironment = ["OT_MT_MEMORY_TRACE": "1", "OT_TTS_MEMORY_TRACE": "1"]
        for recognizer in ["automatic", "whisper"] {
            app.launchArguments = ["-appInterfaceLanguage", "ru", "-AppleLanguages", "(ru)",
                "-automaticModelLoad", "YES", "-memorySaving", "NO",
                "-selectedTranslationModel", "index-translate-9b-q4km",
                "-translationSource", "ru", "-translationTarget", "en", "-automaticLanguage", "NO",
                "-recordingMode", "toggle", "-recordingSilenceSeconds", "30",
                "-automaticSpeechVoice", "YES", "-recognitionPreference", recognizer]
            app.launch()
            let record = app.buttons["voice.record"]
            XCTAssertTrue(record.waitForExistence(timeout: 180))
            record.tap()
            XCTAssertTrue(app.buttons["voice.pauseResume"].waitForExistence(timeout: 20))
            print("KAT_E2E_CAPTURE_READY_\(recognizer)")
            Thread.sleep(forTimeInterval: 12)
            XCTAssertEqual(record.label, "Завершить запись")
            print("KAT_E2E_PLAYBACK_READY_\(recognizer)")
            Thread.sleep(forTimeInterval: 3) // Host starts acoustic output capture before automatic TTS.
            record.tap()
            let translated = app.staticTexts["voice.translation.text"]
            let translationReady = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                translated.exists && translated.label.lowercased().contains("station")
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [translationReady], timeout: 180), .completed)
            let original = app.staticTexts["voice.original.text"]
            if !original.exists { app.buttons["voice.original.disclosure"].tap() }
            XCTAssertTrue(original.waitForExistence(timeout: 10))
            XCTAssertTrue(original.label.lowercased().contains("вокзал"))
            print("KAT_E2E_RECOGNIZED_\(recognizer): " + original.label)
            print("KAT_E2E_TRANSLATED_\(recognizer): " + translated.label)
            let play = app.buttons["voice.playback.startStop"]
            let audio = app.buttons["voice.translation.shareAudio"]
            let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                play.exists && play.label == "Озвучить перевод" && audio.exists && audio.isEnabled
                    && !app.buttons["voice.playback.pauseResume"].exists
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 60), .completed)
            XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Не удалось завершить операцию")).firstMatch.exists)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "live-voice-cycle-\(recognizer)"; shot.lifetime = .keepAlways; add(shot)
            print("KAT_E2E_PLAYBACK_FINISHED_\(recognizer)")
            // Verify that playback releases the audio session for the next live capture.
            XCTAssertTrue(record.waitForExistence(timeout: 10), app.debugDescription)
            XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Модели выгружены")).firstMatch.exists)
            record.tap()
            XCTAssertTrue(app.buttons["voice.pauseResume"].waitForExistence(timeout: 20))
            XCTAssertEqual(record.label, "Завершить запись")
            Thread.sleep(forTimeInterval: 3)
            XCTAssertTrue(app.buttons["voice.pauseResume"].exists)
            XCTAssertEqual(record.label, "Завершить запись")
            app.terminate()
        }
    }

    /// Requires an unlocked iPhone, microphone permission and the installed Index/ASR packages.
    /// Uses live capture; discards it by terminating before transcription/history writes.
    /// Caller must snapshot/restore preferences: recognizer normalization persists launch overrides.
    @MainActor func testLiveMicrophoneWithWarmIndex() throws {
        guard ProcessInfo.processInfo.environment["KAT_IOS_LIVE_MIC"] == "1" else {
            throw XCTSkip("Opt-in physical microphone regression")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        let arguments = ["-appInterfaceLanguage", "ru", "-AppleLanguages", "(ru)",
            "-automaticModelLoad", "YES", "-memorySaving", "NO",
            "-selectedTranslationModel", "index-translate-9b-q4km",
            "-translationSource", "ru", "-translationTarget", "en", "-automaticLanguage", "NO",
            "-recordingMode", "toggle", "-recordingSilenceSeconds", "30",
            "-historyRecordText", "NO", "-historyRecordAudio", "NO", "-automaticSpeechText", "NO"]
        defer { app.terminate() }
        for (attempt, recognizer) in ["automatic", "whisper"].enumerated() {
            app.launchArguments = arguments + ["-recognitionPreference", recognizer]
            app.launch()
            let record = app.buttons["voice.record"]
            XCTAssertFalse(app.buttons["voice.prepare"].exists)
            XCTAssertTrue(record.waitForExistence(timeout: 180))
            // Exercise the Metal inference path before capture, including residency after use.
            app.segmentedControls.buttons["Текст"].tap()
            let editor = app.textViews["Текст оригинала"]
            XCTAssertTrue(editor.waitForExistence(timeout: 15))
            editor.tap(); editor.typeText("Как пройти к вокзалу?")
            if app.buttons["Скрыть клавиатуру"].exists { app.buttons["Скрыть клавиатуру"].tap() }
            app.buttons["text.translate"].tap()
            let result = app.staticTexts["text.translation.text"]
            let translated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                result.exists && result.label.lowercased().contains("station")
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [translated], timeout: 180), .completed)
            app.segmentedControls.buttons["Голос"].tap()
            XCTAssertTrue(record.waitForExistence(timeout: 30)); record.tap()
            let pause = app.buttons["voice.pauseResume"]
            XCTAssertTrue(pause.waitForExistence(timeout: 30))
            XCTAssertEqual(pause.label, "Приостановить запись")
            pause.tap(); XCTAssertEqual(pause.label, "Продолжить запись")
            pause.tap(); XCTAssertEqual(pause.label, "Приостановить запись")
            let timer = app.staticTexts["voice.recording.time"]
            let advancing = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                timer.exists && !(timer.label.hasPrefix("0:00") || timer.label.hasPrefix("0:01"))
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [advancing], timeout: 10), .completed)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "warm-index-live-microphone-\(attempt)"; shot.lifetime = .keepAlways; add(shot)
            app.terminate()
        }
    }

    /// Opt-in capture of real iPhone UI. The caller backs up and verifies the device
    /// preferences/history. Disable text history through its typed UI setting and restore it.
    @MainActor func testStoreScreenshotsRussian() throws {
        try captureStoreScreenshots(language: "ru")
    }

    @MainActor func testStoreScreenshotsAllLanguages() throws {
        for language in ["ru", "en", "es", "tr"] {
            try captureStoreScreenshots(language: language)
        }
    }

    @MainActor private func captureStoreScreenshots(language: String) throws {
        guard ProcessInfo.processInfo.environment["KAT_IOS_STORE_SHOTS"] == "1" else {
            throw XCTSkip("Opt-in App Store screenshots")
        }
        let labels = [
            "ru": (settings: "Настройки", done: "Готово", text: "Текст", voice: "Голос", editor: "Текст оригинала", keyboard: "Скрыть клавиатуру", models: "Модели"),
            "en": (settings: "Settings", done: "Done", text: "Text", voice: "Voice", editor: "Original text", keyboard: "Hide keyboard", models: "Models"),
            "es": (settings: "Ajustes", done: "Hecho", text: "Texto", voice: "Voz", editor: "Texto original", keyboard: "Ocultar teclado", models: "Modelos"),
            "tr": (settings: "Ayarlar", done: "Tamamlandı", text: "Metin", voice: "Ses", editor: "Orijinal metin", keyboard: "Klavyeyi gizle", models: "Modeller")
        ][language]!
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", language,
            "-AppleLanguages", "(\(language))", "-automaticModelLoad", "NO",
            "-selectedTranslationModel", "index-translate-9b-q4km", "-translationSource", "ru", "-translationTarget", "en",
            "-automaticLanguage", "NO", "-automaticSpeechText", "NO", "-automaticSpeechVoice", "NO",
            "-showTechnicalInfo", "NO", "-memorySaving", "NO"]
        app.launch()
        func textHistory(_ enabled: Bool?) -> Bool {
            XCTAssertTrue(app.buttons[labels.settings].waitForExistence(timeout: 90))
            app.buttons[labels.settings].tap()
            let control = app.switches["history.recordText"]
            for _ in 0..<8 where !control.isHittable { app.swipeUp() }
            XCTAssertTrue(control.isHittable)
            let previous = control.value as? String == "1"
            if let enabled, previous != enabled {
                control.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
                let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", enabled ? "1" : "0"), object: control)
                XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
            }
            app.buttons[labels.done].tap()
            return previous
        }
        let originalHistory = textHistory(false)
        defer {
            app.terminate(); app.launch()
            _ = textHistory(originalHistory)
            app.terminate()
        }
        func shot(_ name: String) {
            Thread.sleep(forTimeInterval: 1.5)
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = "store-ios-\(language)-" + name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let textMode = app.segmentedControls.buttons[labels.text]
        XCTAssertTrue(textMode.waitForExistence(timeout: 90)); textMode.tap()
        let editor = app.textViews[labels.editor]
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        editor.tap(); editor.typeText("Подскажите, пожалуйста, как пройти к вокзалу?")
        if app.buttons[labels.keyboard].exists { app.buttons[labels.keyboard].tap() }
        let translate = app.buttons["text.translate"]
        XCTAssertTrue(translate.isEnabled); translate.tap()
        let result = app.staticTexts["text.translation.text"]
        let completed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            result.exists && result.label.lowercased().contains("station")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [completed], timeout: 180), .completed)
        shot("1-text")
        app.segmentedControls.buttons[labels.voice].tap()
        let record = app.buttons["voice.record"]
        XCTAssertFalse(app.buttons["voice.prepare"].exists)
        XCTAssertTrue(record.waitForExistence(timeout: 180))
        shot("2-voice")
        app.buttons[labels.models].firstMatch.tap()
        XCTAssertTrue(app.buttons["models.languageSetup"].waitForExistence(timeout: 15))
        shot("3-models")
        app.buttons["models.languageSetup"].tap()
        XCTAssertTrue(app.textFields["setup.search.targets"].waitForExistence(timeout: 20))
        shot("4-languages")
    }

    /// Read-only screen traversal; caller verifies persisted preferences and history.
    @MainActor func testPublicationLocalizations() throws {
        guard ProcessInfo.processInfo.environment["KAT_IOS_LOCALIZATION_CHECK"] == "1" else {
            throw XCTSkip("Opt-in device localization acceptance")
        }
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        defer { app.terminate() }
        for (language, text, voice, models, settings, done) in [
            ("es", "Texto", "Voz", "Modelos", "Ajustes", "Hecho"),
            ("tr", "Metin", "Ses", "Modeller", "Ayarlar", "Tamamlandı")
        ] {
            app.launchArguments = ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", language,
                "-AppleLanguages", "(\(language))", "-automaticModelLoad", "NO", "-showTechnicalInfo", "NO"]
            app.launch()
            func shot(_ screen: String) {
                Thread.sleep(forTimeInterval: 1.5) // Let mode/sheet transitions finish before capture.
                let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                attachment.name = "acceptance-ios-\(language)-\(screen)"
                attachment.lifetime = .keepAlways; add(attachment)
            }
            let textMode = app.segmentedControls.buttons[text]
            XCTAssertTrue(textMode.waitForExistence(timeout: 60)); textMode.tap()
            XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["text.translate"].exists)
            shot("text")
            app.segmentedControls.buttons[voice].tap()
            shot("voice")
            app.buttons[settings].tap()
            XCTAssertTrue(app.buttons[done].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons[done].isHittable)
            shot("settings")
            app.buttons[done].tap()
            app.buttons[models].firstMatch.tap()
            let setup = app.buttons["models.languageSetup"]
            XCTAssertTrue(setup.waitForExistence(timeout: 10)); shot("models")
            setup.tap()
            XCTAssertTrue(app.textFields["setup.search.targets"].waitForExistence(timeout: 15))
            shot("languages")
            app.terminate()
        }
    }

    /// Exercise the compact-device Auto policy using installed VoxNexus and Index, without
    /// changing the saved device probe: the launch-domain value hides it for this process.
    @MainActor func testAutoVoxPickerAndDetectedTextSwitchingOnPhone() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-appInterfaceLanguage", "en", "-deviceProbeResult", "",
            "-selectedTranslationModel", "voxnexus-mt-06b-q4-0", "-translationSource", "ru", "-translationTarget", "en",
            "-automaticLanguage", "YES", "-automaticSpeechText", "NO", "-memorySaving", "NO",
            "-historyRecordText", "NO", "-historyRecordAudio", "NO", "-historyRecordImages", "NO"]
        app.launch(); defer { app.terminate() }
        let textMode = app.segmentedControls.buttons["Text"]
        XCTAssertTrue(textMode.waitForExistence(timeout: 120)); textMode.tap()
        func selectedModel(_ ids: [String], enableAuto: Bool = false) {
            app.buttons["Models"].firstMatch.tap()
            XCTAssertTrue(app.buttons["model.select.auto"].waitForExistence(timeout: 15))
            // Launch arguments are strings; Auto's persisted preference is a Bool. Use
            // the real control instead of overriding that typed preference with "YES".
            if enableAuto { app.buttons["model.select.auto"].tap() }
            func selected() -> Bool { ids.contains { let item = app.buttons["model.select." + $0]; return item.exists && item.value as? String == "Selected" } }
            for _ in 0..<8 where !selected() { app.swipeUp() }
            XCTAssertTrue(selected(), app.debugDescription)
            app.buttons["sheet.done"].tap()
        }
        XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 120))
        selectedModel(["voxnexus-mt-06b-q4-0"], enableAuto: true)
        XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 30))
        app.buttons["language.target"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText("Finnish")
        let finnish = app.buttons["language.option.fi"]
        XCTAssertTrue(finnish.waitForExistence(timeout: 10)); XCTAssertTrue(finnish.isEnabled)
        let picker = XCTAttachment(screenshot: app.screenshot()); picker.name = "auto-vox-allows-finnish"; picker.lifetime = .keepAlways; add(picker)
        endLanguageSearch(app); app.buttons["language.close"].tap()
        let cases = [("Juna Berliiniin lähtee huomenna klo 07:45.", ["index-translate-9b-q4km"]),
                     ("Поезд до Москвы отправится завтра в 07:45.", ["voxnexus-mt-06b-q4-0"])]
        for (text, models) in cases {
            let editor = app.textViews["Original text"]
            XCTAssertTrue(editor.waitForExistence(timeout: 15))
            if app.buttons["text.clear.source"].exists { app.buttons["text.clear.source"].tap() }
            editor.tap(); editor.typeText(text)
            if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
            app.buttons["text.translate"].tap()
            let result = app.staticTexts["text.translation.text"]
            let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                result.exists && result.label.localizedCaseInsensitiveContains("train") && result.label.contains("7:45")
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 150), .completed, app.debugDescription)
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "auto-model-" + models[0]; shot.lifetime = .keepAlways; add(shot)
            selectedModel(models)
        }
    }
    @MainActor func testAutomaticLanguageLivesInSourceMenuInEveryMode() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO", "-appInterfaceLanguage", "en", "-selectedTranslationModel", "index-translate-9b-q4km", "-translationSource", "en", "-translationTarget", "ru", "-automaticLanguage", "NO", "-automaticSpeechVoice", "NO", "-historyRecordImages", "NO"]
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.segmentedControls.buttons["Text"].waitForExistence(timeout: 60))
        app.segmentedControls.buttons["Text"].tap()
        XCTAssertTrue(app.buttons["language.source"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.switches["language.automatic"].exists)
        app.buttons["language.source"].tap()
        let auto = app.buttons["language.option.auto"]
        XCTAssertTrue(auto.waitForExistence(timeout: 10)); XCTAssertTrue(auto.isHittable)
        XCTAssertLessThan(auto.frame.minY, app.buttons["language.legend"].frame.minY)
        let sheetShot = XCTAttachment(screenshot: app.screenshot()); sheetShot.name = "ios-auto-first-row"; sheetShot.lifetime = .keepAlways; add(sheetShot)
        auto.tap()
        XCTAssertEqual(app.buttons["language.source"].value as? String, "auto")
        app.segmentedControls.buttons["Voice"].tap()
        XCTAssertFalse(app.switches["language.automatic"].exists)
        app.buttons["language.source"].tap()
        XCTAssertTrue(auto.waitForExistence(timeout: 5))
        let search = app.searchFields.firstMatch
        search.tap(); search.typeText("English")
        app.buttons["language.option.en"].tap()
        XCTAssertEqual(app.buttons["language.source"].value as? String, "en")
        app.segmentedControls.buttons["Camera"].tap()
        XCTAssertTrue(app.buttons["camera.close"].waitForExistence(timeout: 30))
        let cameraLanguagesReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: app.buttons["language.source"])
        XCTAssertEqual(XCTWaiter.wait(for: [cameraLanguagesReady], timeout: 90), .completed)
        app.buttons["language.source"].tap()
        XCTAssertTrue(auto.waitForExistence(timeout: 10)); auto.tap()
        XCTAssertTrue((app.buttons["language.source"].value as? String ?? "").hasPrefix("auto"))
        app.buttons["camera.close"].tap()
        XCTAssertEqual(app.buttons["language.source"].value as? String, "auto")
    }
    @MainActor func testPreparedVoiceReturnsAfterCamera() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "YES", "-appInterfaceLanguage", "en",
            "-selectedTranslationModel", "index-translate-9b-q4km", "-translationSource", "en", "-translationTarget", "ru",
            "-automaticLanguage", "NO", "-automaticSpeechVoice", "NO", "-memorySaving", "NO",
            "-historyRecordText", "NO", "-historyRecordAudio", "NO", "-historyRecordImages", "NO"]
        app.launch(); defer { app.terminate() }
        let prepare = app.buttons["voice.prepare"], record = app.buttons["voice.record"]
        XCTAssertFalse(prepare.exists)
        XCTAssertTrue(record.waitForExistence(timeout: 90)); XCTAssertTrue(record.isEnabled)
        for _ in 0..<2 {
            app.segmentedControls.buttons["Camera"].tap()
            let shutter = app.buttons["camera.capture"]
            XCTAssertTrue(shutter.waitForExistence(timeout: 15))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: shutter)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 90), .completed)
            app.buttons["camera.close"].tap()
            XCTAssertTrue(record.waitForExistence(timeout: 45), "Returning from Camera must restore a previously prepared Voice without another preparation tap")
            XCTAssertTrue(record.isEnabled); XCTAssertFalse(prepare.exists)
        }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "voice-ready-after-camera"; shot.lifetime = .keepAlways; add(shot)
    }
    @MainActor func testCameraReturnsToLazyVoiceWithoutPrepareControl() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO", "-appInterfaceLanguage", "en",
            "-selectedTranslationModel", "index-translate-9b-q4km", "-translationSource", "en", "-translationTarget", "ru",
            "-automaticLanguage", "NO", "-memorySaving", "NO", "-historyRecordImages", "NO"]
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.buttons["voice.record"].waitForExistence(timeout: 90))
        XCTAssertFalse(app.buttons["voice.prepare"].exists)
        app.segmentedControls.buttons["Camera"].tap()
        XCTAssertTrue(app.buttons["camera.close"].waitForExistence(timeout: 15))
        app.buttons["camera.close"].tap()
        XCTAssertTrue(app.buttons["voice.record"].waitForExistence(timeout: 45))
        XCTAssertTrue(app.buttons["voice.record"].isEnabled)
        XCTAssertFalse(app.buttons["voice.prepare"].exists)
    }
    @MainActor func testShortGreetingAutomaticLanguageOnPhone() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO", "-appInterfaceLanguage", "en", "-selectedTranslationModel", "index-translate-9b-q4km", "-translationSource", "en", "-translationTarget", "ru", "-automaticLanguage", "YES", "-automaticSpeechText", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.segmentedControls.buttons["Text"].waitForExistence(timeout: 60)); app.segmentedControls.buttons["Text"].tap()
        let editor = app.textViews["Original text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 20)); editor.tap(); editor.typeText("Hello")
        if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
        XCTAssertEqual(app.staticTexts["text.source.language"].label, "English")
        XCTAssertEqual(app.buttons["language.target"].value as? String, "ru")
        app.buttons["text.translate"].tap()
        let result = app.staticTexts["text.translation.text"]
        let translated = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in result.exists && ["привет", "здравств"].contains(where: result.label.lowercased().contains) }, object: nil)
        let translationStatus = XCTWaiter.wait(for: [translated], timeout: 60)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "hello-auto-english-to-russian"; shot.lifetime = .keepAlways; add(shot)
        XCTAssertEqual(translationStatus, .completed, "Output: \(result.debugDescription); UI: \(app.debugDescription)")
        app.buttons["language.target"].tap(); app.searchFields.firstMatch.tap(); app.searchFields.firstMatch.typeText("English")
        XCTAssertTrue(app.buttons["language.option.en"].waitForExistence(timeout: 5)); app.buttons["language.option.en"].tap()
        XCTAssertEqual(app.staticTexts["text.source.language"].label, "English")
        app.buttons["text.translate"].tap()
        let sameLanguage = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in result.exists && result.label == "Hello" }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [sameLanguage], timeout: 15), .completed)
        XCTAssertEqual(app.buttons["language.target"].value as? String, "en")
        app.buttons["text.clear.source"].tap(); editor.tap(); editor.typeText("gift")
        if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
        XCTAssertEqual(app.staticTexts["text.source.language"].label, "Auto", "Unknown source must not display the old manual language")
    }
    @MainActor func testModelLanguageListsMatchPickerSupport() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        let model = "index-translate-9b-q4km"
        let count = 149
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO", "-appInterfaceLanguage", "en", "-selectedTranslationModel", model, "-translationSource", "ru", "-translationTarget", "en", "-favoriteTranslationLanguages", "ban,id,ru,uk"]
        app.launch()
        XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 60))
        app.buttons["language.target"].tap()
        XCTAssertTrue(app.buttons["language.option.ru"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["language.option.ban"].exists, "Online-only favorites must be hidden offline")
        XCTAssertTrue(app.buttons["language.option.id"].exists)
        XCTAssertFalse(app.buttons["language.option.uk"].exists, "The Apple catalog excludes Ukrainian")
        let search = app.searchFields.firstMatch
        search.tap(); search.typeText("Balinese")
        XCTAssertTrue(app.staticTexts["Language not found"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["language.option.ban"].exists)
        endLanguageSearch(app)
        app.buttons["language.close"].tap()
        for button in ["Settings", "settings.category.models", "settings.category.translationModels"] {
            let item = app.buttons[button].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 10), button)
            item.tap()
        }
        let info = app.buttons["model.info." + model]
        for _ in 0..<5 { if info.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(info.waitForExistence(timeout: 10)); info.tap()
        let link = app.buttons["model.languages.open"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        XCTAssertEqual(link.value as? String, String(count))
        link.tap()
        XCTAssertTrue(app.staticTexts["model.languages.count"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["model.languages.count"].label, "Translation languages in the app: \(count)")
        let listShot = XCTAttachment(screenshot: app.screenshot())
        listShot.name = "model-languages-list-" + model; listShot.lifetime = .keepAlways; add(listShot)
        let infoSearch = app.textFields["model.languages.search"]
        infoSearch.tap(); infoSearch.typeText("Balinese")
        let row = app.descendants(matching: .any).matching(identifier: "model.languages.row.ban").firstMatch
        XCTAssertTrue(app.staticTexts["Language not found"].waitForExistence(timeout: 5))
        XCTAssertFalse(row.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "model-languages-" + model; shot.lifetime = .keepAlways; add(shot)
        app.buttons["model.info.close"].tap()
        app.buttons["sheet.done"].tap()
        XCTAssertEqual(app.buttons["language.target"].value as? String, "en")
    }
    @MainActor func testCenteredProcessingOverlayCancelsAndRevealsResult() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO", "-appInterfaceLanguage", "en", "-selectedTranslationModel", "index-translate-9b-q4km", "-translationSource", "en", "-translationTarget", "ru", "-automaticLanguage", "NO", "-automaticSpeechText", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        app.launch(); defer { app.terminate() }
        let mode = app.segmentedControls.buttons["Text"]
        XCTAssertTrue(mode.waitForExistence(timeout: 60)); mode.tap()
        let editor = app.textViews["Original text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 30))
        for _ in 0..<4 where !editor.isHittable { app.swipeUp() }
        editor.tap()
        editor.typeText("The library opens at nine in the morning. Visitors can read books, use the computers, and ask the staff for help. On Saturday, children and their parents meet upstairs to discuss stories. Please bring your library card if you want to borrow a book. The cafe serves tea and fresh bread. After the meeting, we will walk through the park and take the bus home.")
        if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
        app.buttons["text.translate"].tap()
        let cancel = app.buttons["processing.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 90)); XCTAssertTrue(cancel.isHittable)
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
        XCTAssertEqual(cancel.frame.midX, app.frame.midX, accuracy: 3)
        let loading = XCTAttachment(screenshot: app.screenshot()); loading.name = "centered-processing-iphone"; loading.lifetime = .keepAlways; add(loading)
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.buttons["text.translate"].isEnabled)
        app.buttons["text.translate"].tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 15))
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 90))
        XCTAssertTrue(app.buttons["text.copy.target"].isEnabled)
        let result = XCTAttachment(screenshot: app.screenshot()); result.name = "processing-result-iphone"; result.lifetime = .keepAlways; add(result)
    }
    @MainActor func testTranslationTimingFitsPhoneAndClearsWithResult() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO", "-appInterfaceLanguage", "en", "-showTechnicalInfo", "YES",
            "-selectedTranslationModel", "index-translate-9b-q4km", "-translationSource", "en", "-translationTarget", "ru", "-automaticLanguage", "NO", "-automaticSpeechText", "NO", "-memorySaving", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        app.launch(); defer { app.terminate() }
        XCTAssertTrue(app.segmentedControls.buttons["Text"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.buttons["voice.prepare"].exists)
        app.segmentedControls.buttons["Text"].tap()
        let action = app.buttons["text.translate"]
        XCTAssertTrue(action.waitForExistence(timeout: 10))
        XCTAssertEqual(action.label, "Translate")
        XCTAssertFalse(action.isEnabled)
        let empty = XCTAttachment(screenshot: app.screenshot()); empty.name = "translate-empty-disabled"; empty.lifetime = .keepAlways; add(empty)
        let timing = app.staticTexts["text.timing"]
        XCTAssertFalse(timing.exists)
        let editor = app.textViews["Original text"]
        for _ in 0..<4 where !editor.isHittable { app.swipeUp() }
        XCTAssertTrue(editor.isHittable); editor.tap(); editor.typeText("Please bring a glass of water without sugar.")
        XCTAssertTrue(action.isEnabled)
        XCTAssertGreaterThanOrEqual(action.frame.height, 44)
        let keyboard = XCTAttachment(screenshot: app.screenshot()); keyboard.name = "translate-keyboard"; keyboard.lifetime = .keepAlways; add(keyboard)
        if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
        let enabled = XCTAttachment(screenshot: app.screenshot()); enabled.name = "translate-enabled"; enabled.lifetime = .keepAlways; add(enabled)
        // One tap prepares an unloaded model and then translates the input.
        action.tap()
        XCTAssertTrue(timing.waitForExistence(timeout: 90))
        for _ in 0..<4 where !timing.isHittable { app.swipeUp() }
        XCTAssertTrue(timing.label.hasPrefix("Translation: "))
        XCTAssertGreaterThanOrEqual(timing.frame.minX, 0)
        XCTAssertLessThanOrEqual(timing.frame.maxX, app.frame.maxX)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "translation-timing-iphone"; shot.lifetime = .keepAlways; add(shot)
        let clear = app.buttons["text.clear.target"]
        XCTAssertTrue(clear.isHittable); clear.tap()
        XCTAssertFalse(timing.exists)
        let clearSource = app.buttons["text.clear.source"]
        for _ in 0..<4 where !clearSource.isHittable { app.swipeDown() }
        clearSource.tap()
        XCTAssertEqual(action.label, "Translate")
        XCTAssertFalse(action.isEnabled)
        let cleared = XCTAttachment(screenshot: app.screenshot()); cleared.name = "translate-prepared-empty"; cleared.lifetime = .keepAlways; add(cleared)
    }
    /// Catches truncation/duplication and loss of readiness across repeated 8K inference.
    /// Uses the production app/backend; argument-domain settings do not alter saved preferences.
    @MainActor func testFullscreenReaderAndCharacterCounts() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "en", "-AppleLanguages", "(en)", "-automaticModelLoad", "NO"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        let mode = app.segmentedControls.buttons["Text"]
        XCTAssertTrue(mode.waitForExistence(timeout: 60)); mode.tap()
        let expand = app.buttons["text.source.expand"]
        XCTAssertTrue(expand.waitForExistence(timeout: 90)); XCTAssertFalse(expand.isEnabled)
        let editor = app.textViews.firstMatch
        for _ in 0..<4 { if editor.isHittable { break }; app.swipeUp() }
        let fixture = "Hello, world! Reading a translation should be comfortable."
        editor.tap(); editor.typeText(fixture)
        app.buttons["Hide keyboard"].tap()
        XCTAssertTrue(expand.isEnabled)
        XCTAssertLessThanOrEqual(expand.frame.maxX, app.buttons["text.source.playback.speed"].frame.minX)
        XCTAssertEqual(app.staticTexts["text.source.count"].label, "Characters: \(fixture.count)")
        expand.tap()
        let close = app.buttons["reader.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["reader.text"].label, fixture)
        XCTAssertEqual(app.staticTexts["reader.count"].label, "Characters: \(fixture.count)")
        XCTAssertGreaterThan(app.scrollViews["reader.scroll"].frame.height, app.frame.height * 0.75)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "fullscreen-text-reader-iphone"; shot.lifetime = .keepAlways; add(shot)
        close.tap()
        XCTAssertTrue(expand.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, fixture)
    }
    @MainActor func testInAppInterfaceLanguage() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO", "-AppleLanguages", "(en)"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        let settings = app.buttons.matching(NSPredicate(format: "label == 'Settings' OR label == 'Настройки'")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 60))
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: settings)], timeout: 90), .completed)
        settings.tap()
        let interface = app.buttons["settings.category.interface"]
        XCTAssertTrue(interface.waitForExistence(timeout: 10))
        interface.tap()
        let picker = app.buttons["settings.interfaceLanguage"]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        let original = picker.value as? String ?? "System default"
        func choose(_ english: String, _ russian: String) {
            picker.tap()
            let options = app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", english, russian))
            options.element(boundBy: options.count - 1).tap()
        }
        choose("Russian", "Русский")
        XCTAssertTrue(app.navigationBars["Интерфейс"].waitForExistence(timeout: 5))
        let russian = XCTAttachment(screenshot: app.screenshot()); russian.name = "settings-russian"; russian.lifetime = .keepAlways; add(russian)
        choose("English", "English")
        XCTAssertTrue(app.navigationBars["Interface"].waitForExistence(timeout: 5))
        if original == "Russian" || original == "Русский" { choose("Russian", "Русский") }
        else if original != "English" { choose("System default", "Как в системе") }
    }
    @MainActor func testSettingsRecordingMenuAndCopyVersion() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO", "-AppleLanguages", "(en)"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        let settings = app.buttons.matching(NSPredicate(format: "label == 'Settings' OR label == 'Настройки'")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 60))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: settings)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed)
        settings.tap()
        let recording = app.buttons["settings.category.recording"]
        XCTAssertTrue(recording.waitForExistence(timeout: 10))
        recording.tap()
        let mode = app.buttons["settings.recordingMode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 10))
        mode.tap()
        let hold = app.buttons.matching(NSPredicate(format: "label == 'Hold to record' OR label == 'Удерживать для записи'")).firstMatch
        let toggle = app.buttons.matching(NSPredicate(format: "label == 'Tap to start / stop' OR label == 'Нажать для старта / остановки'")).firstMatch
        XCTAssertTrue(hold.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.exists)
        // Close the menu without modifying the current recording mode.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        let done = app.buttons["sheet.done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: settings)], timeout: 15), .completed)
        settings.tap()
        let about = app.buttons["settings.category.about"]
        XCTAssertTrue(about.waitForExistence(timeout: 10))
        about.tap()
        let copy = app.buttons["settings.copyVersion"]
        for _ in 0..<12 { if copy.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(copy.isHittable)
        #if targetEnvironment(simulator)
        let buildPrefix = "sim"
        #else
        let buildPrefix = "ios"
        #endif
        XCTAssertNotNil((copy.value as? String)?.range(of: buildPrefix + "-[0-9a-f]{16}", options: .regularExpression))
        copy.tap()
        let copied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Copied' OR value == 'Скопировано'"), object: copy)
        XCTAssertEqual(XCTWaiter.wait(for: [copied], timeout: 2), .completed)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "settings-copy-version"; shot.lifetime = .keepAlways; add(shot)
    }
    @MainActor func testRecognitionPickerAndNeonSettings() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", "ru", "-AppleLanguages", "(ru)", "-automaticModelLoad", "NO"]
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        app.launch()
        let settings = app.buttons["Настройки"]
        XCTAssertTrue(settings.waitForExistence(timeout: 60))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: settings)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 90), .completed)
        let main = XCTAttachment(screenshot: app.screenshot()); main.name = "neon-main"; main.lifetime = .keepAlways; add(main)
        settings.tap()
        for id in ["settings.category.models", "settings.category.recognitionModels"] {
            let item = app.buttons[id]
            XCTAssertTrue(item.waitForExistence(timeout: 10), id)
            item.tap()
        }
        let first = app.buttons["settings.recognition.whisper"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["settings.recognition.whisperKit"].exists)
        XCTAssertFalse(app.buttons["settings.recognition.apple"].exists)
        for choice in ["ultra", "whisper", "automatic"] {
            let option = app.buttons["settings.recognition." + choice]
            XCTAssertTrue(option.waitForExistence(timeout: 5)); option.tap()
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: option)
            let result = XCTWaiter.wait(for: [selected], timeout: 5)
            let state = XCTAttachment(screenshot: app.screenshot()); state.name = "recognizer-" + choice; state.lifetime = .keepAlways; add(state)
            XCTAssertEqual(result, .completed, "Selection must update to \(choice)")
        }
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "neon-settings-recognizer"; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testRecordingStopsOnFirstTapAfterPreparation() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "ru", "-AppleLanguages", "(ru)", "-automaticModelLoad", "YES", "-unfinishedAutomaticModelLoad", "ui-test", "-selectedTranslationModel", "index-translate-9b-q4km", "-recordingPreprocessing", "NO", "-memorySaving", "NO", "-recordingMode", "toggle", "-recordingSilenceSeconds", "30", "-translationSource", "ru", "-translationTarget", "en", "-automaticLanguage", "YES", "-automaticSpeechVoice", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        defer { app.terminate(); app.launchArguments = []; app.launchEnvironment = [:]; app.launch() }
        app.launchEnvironment["OT_RECORDING_STOP_TRACE"] = "1"
        app.launch()
        let record = app.buttons["voice.record"]
        XCTAssertTrue(record.waitForExistence(timeout: 180))
        XCTAssertEqual(record.frame.midX, app.frame.midX, accuracy: 3)
        XCTAssertGreaterThanOrEqual(record.frame.width, 140)
        XCTAssertLessThan(record.frame.maxY, app.frame.maxY - 70)
        XCTAssertFalse(app.staticTexts["Нажмите для записи"].exists)
        let initial = XCTAttachment(screenshot: app.screenshot()); initial.name = "voice-centered-iphone"; initial.lifetime = .keepAlways; add(initial)
        for attempt in 0..<2 {
            record.tap()
            XCTAssertTrue(app.buttons["voice.pauseResume"].waitForExistence(timeout: 20))
            XCTAssertEqual(record.label, "Завершить запись")
            print("RECORD_STOP_CAPTURE_ACTIVE_\(attempt)")
            Thread.sleep(forTimeInterval: 8)
            XCTAssertEqual(record.label, "Завершить запись", "Capture must still be active before the stop tap")
            let began = Date()
            record.tap() // Exactly once: no retry and no automatic silence stop.
            let stopped = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                !app.buttons["voice.pauseResume"].exists
            }, object: nil)
            let result = XCTWaiter.wait(for: [stopped], timeout: 2)
            let evidence = XCTAttachment(string: "Attempt \(attempt + 1), tap-to-recording-controls-gone: \(Date().timeIntervalSince(began)) s, result: \(result.rawValue)")
            evidence.lifetime = .keepAlways; add(evidence)
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "single-stop-\(attempt)"; shot.lifetime = .keepAlways; add(shot)
            XCTAssertEqual(result, .completed, "One stop tap must end recording without waiting for silence")
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: app.buttons["Настройки"])
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed)
        }
    }

    @MainActor func testCompactTextCardHeader() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-automaticModelLoad", "NO", "-translationSource", "ru", "-translationTarget", "en"]
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        app.launch()
        XCTAssertTrue(app.buttons["voice.record"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["voice.prepare"].exists)
        app.segmentedControls.buttons["Текст"].tap()
        let editor = app.textViews["Текст оригинала"]
        for _ in 0..<5 { if editor.isHittable { break }; app.swipeUp() }
        editor.tap(); editor.typeText("Проверяем компактную строку кнопок.")
        app.buttons["Скрыть клавиатуру"].tap()
        let sourceIDs = ["text.source.playback.speed", "text.source.playback.startStop", "text.copy.source", "text.clear.source"]
        let source = sourceIDs.map { app.buttons[$0] }
        for _ in 0..<5 { if source[0].isHittable { break }; app.swipeDown() }
        for button in source {
            XCTAssertTrue(button.exists)
            XCTAssertEqual(button.frame.midY, source[0].frame.midY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX)
        }
        for index in 1..<source.count { XCTAssertGreaterThanOrEqual(source[index].frame.minX, source[index - 1].frame.maxX) }
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "compact-card-header"; screenshot.lifetime = .keepAlways; add(screenshot)
    }

    @MainActor func testCachedStartupAndSpeakerStop() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-automaticModelLoad", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO", "-automaticSpeechText", "NO", "-automaticLanguage", "NO", "-translationSource", "ru", "-translationTarget", "en"]
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        for pass in 0..<2 {
            let started = Date()
            app.launch()
            let ready = app.buttons["voice.record"]
            XCTAssertTrue(ready.waitForExistence(timeout: pass == 0 ? 240 : 30))
            XCTAssertFalse(app.buttons["voice.prepare"].exists)
            let report = XCTAttachment(string: "restore pass \(pass): \(Date().timeIntervalSince(started)) seconds including app launch")
            report.name = "startup-cache-\(pass)"; report.lifetime = .keepAlways; add(report)
            if pass == 0 { app.terminate() }
        }
        app.segmentedControls.buttons["Текст"].tap()
        let editor = app.textViews["Текст оригинала"]
        for _ in 0..<5 { if editor.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(editor.isHittable)
        editor.tap()
        editor.typeText("Здравствуйте. Мы хотели бы заказать ужин и узнать, во сколько завтра открывается ресторан. Пожалуйста, расскажите о меню и свободных столиках на вечер.")
        app.buttons["Скрыть клавиатуру"].tap()
        let speaker = app.buttons["text.source.playback.startStop"]
        for _ in 0..<5 { if speaker.isHittable { break }; app.swipeDown() }
        XCTAssertTrue(speaker.isHittable); speaker.tap()
        XCTAssertTrue(app.staticTexts["Озвучиваю…"].waitForExistence(timeout: 180), "Wait for actual playback, not just a pending read request")
        let pause = app.buttons["text.source.playback.pauseResume"]
        XCTAssertTrue(pause.waitForExistence(timeout: 180))
        XCTAssertEqual(speaker.label, "Остановить озвучку")
        XCTAssertTrue(speaker.isEnabled)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "speaker-stop-visible"; shot.lifetime = .keepAlways; add(shot)
        speaker.tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: pause)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(speaker.label, "Озвучить оригинал")
    }

    @MainActor func testDownloadValidationCleanup() throws {
        guard ProcessInfo.processInfo.environment["OT_DOWNLOAD_VALIDATION_BUILD"] == "1" else { throw XCTSkip("Opt-in fixture cleanup") }
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "NO"]
        app.launchEnvironment["OT_DOWNLOAD_VALIDATION"] = "cleanup"
        defer { app.terminate() }
        app.launch()
        XCTAssertTrue(app.staticTexts["download-probe-cleaned"].waitForExistence(timeout: 30))
    }
    @MainActor func testBackgroundDownloadValidation() throws {
        guard ProcessInfo.processInfo.environment["OT_DOWNLOAD_VALIDATION_BUILD"] == "1" else { throw XCTSkip("Opt-in small download integration fixture") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "NO"]
        app.launchEnvironment["OT_DOWNLOAD_VALIDATION"] = "1"
        defer { app.terminate() }
        app.launch()
        XCTAssertTrue(app.staticTexts["download-probe-running"].waitForExistence(timeout: 100))
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Notification Center presents the same Live Activity view as the Lock Screen.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.01)).press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.85)))
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "download-live-activity"; shot.lifetime = .keepAlways; add(shot)
        Thread.sleep(forTimeInterval: 45)
        app.activate()
        XCTAssertTrue(app.staticTexts["download-probe-complete"].waitForExistence(timeout: 140))
    }
    /// One tap in Kat opens the system picker. Leave the user's selection untouched.
    @MainActor func testDefaultTranslationGuideOpensSettings() throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KAT_DEFAULT_TRANSLATION_GUIDE"] == "1")
        continueAfterFailure = false
        let kat = XCUIApplication()
        let settingsApp = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        defer { kat.terminate(); settingsApp.terminate() }
        kat.launchArguments = ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", "en",
                               "-AppleLanguages", "(en)", "-automaticModelLoad", "NO"]
        kat.launch()
        let settings = kat.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout: 60))
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: settings)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed)
        settings.tap()
        let row = kat.buttons["settings.systemTranslation"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        for _ in 0..<8 where !row.isHittable { kat.swipeUp() }
        XCTAssertFalse(kat.staticTexts["systemTranslation.path"].exists)
        XCTAssertTrue(row.isHittable)
        row.tap()
        XCTAssertTrue(settingsApp.wait(for: .runningForeground, timeout: 15))
        // The 27.2 simulator may only expose the Settings root. Check the actual
        // destination on a paired phone as part of the opt-in device test.
        let direct = settingsApp.navigationBars["Default Apps"].waitForExistence(timeout: 12)
        print("DEFAULT_TRANSLATION_GUIDE_DIRECT", direct)
        if !direct {
            XCTAssertTrue(settingsApp.navigationBars["Settings"].exists)
        }
        #else
        throw XCTSkip("Simulator only")
        #endif
    }

    #if targetEnvironment(simulator) && KAT_TEXT_INTENT_TEST
    @MainActor func testSpeakLatestIntentWithNoResultDoesNotStartAnyWork() {
        continueAfterFailure = false
        let app=XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment["KAT_SPEECH_INTENT_TEST"]="1"
        app.launchEnvironment["KAT_TEXT_INTENT_TEST"]="0"
        app.launchEnvironment["KAT_DIRECTION_INTENT_TEST"]="0"
        app.launchArguments=["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
            "-automaticModelLoad","NO","-automaticSpeechVoice","NO","-automaticSpeechText","NO","-chatGPTTranslationMode","offline",
            "-historyRecordText","NO","-historyRecordAudio","NO","-historyRecordImages","NO"]
        app.launch()
        let speak=app.buttons["fixture.speech.latest"]
        XCTAssertTrue(speak.waitForExistence(timeout:90))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:speak)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:90),.completed)
        speak.tap()
        let message=app.staticTexts["There is no completed translation to speak in this session."]
        XCTAssertTrue(message.waitForExistence(timeout:10))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.buttons["processing.cancel"].exists)
        print("SPEAK_LATEST_EMPTY_PASS")
    }

    @MainActor func testDirectionIntentMatchesSwapAndPreservesDraft() {
        continueAfterFailure = false
        let app=XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment["KAT_DIRECTION_INTENT_TEST"]="1"
        app.launchEnvironment["KAT_TEXT_INTENT_TEST"]="0"
        app.launchArguments=["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
            "-automaticModelLoad","NO","-translationSource","en","-translationTarget","ru","-automaticLanguage","NO",
            "-twoWayTranslation","YES","-automaticSpeechVoice","NO","-automaticSpeechText","NO","-chatGPTTranslationMode","offline"]
        app.launch()
        let mode=app.segmentedControls.buttons["Text"]
        XCTAssertTrue(mode.waitForExistence(timeout:90))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:mode)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:90),.completed);mode.tap()
        let source=app.buttons["language.source"], target=app.buttons["language.target"]
        func checkDirection(_ from:String,_ to:String) {
            let fromCheck=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",from),object:source)
            let toCheck=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",to),object:target)
            XCTAssertEqual(XCTWaiter.wait(for:[fromCheck,toCheck],timeout:15),.completed)
        }
        checkDirection("en","ru")
        let editor=app.textViews["Original text"]
        XCTAssertTrue(editor.waitForExistence(timeout:10));editor.tap();editor.typeText("My old draft")
        let typed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@", "My old draft"),object:editor)
        XCTAssertEqual(XCTWaiter.wait(for:[typed],timeout:10),.completed)
        if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
        let swap=app.buttons["fixture.direction.swap"]
        XCTAssertTrue(swap.waitForExistence(timeout:10));swap.tap()
        checkDirection("ru","en")
        XCTAssertEqual(editor.value as? String,"My old draft")
        let additional=app.buttons["translation.additional"]
        XCTAssertTrue(additional.waitForExistence(timeout:10))
        for _ in 0..<8 where !additional.isHittable { app.swipeUp() }
        additional.tap()
        let twoWay=app.switches["language.twoWay"]
        XCTAssertTrue(twoWay.waitForExistence(timeout:10));XCTAssertEqual(twoWay.value as? String,"0")
        additional.tap()
        swap.tap()
        checkDirection("en","ru")
        XCTAssertEqual(editor.value as? String,"My old draft")
        XCTAssertFalse(app.buttons["processing.cancel"].exists)
        print("DIRECTION_INTENT_PASS")
    }

    @MainActor func testTextIntentPrefillsAndProtectsAnExistingDraft() {
        continueAfterFailure = false
        let app=XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment["KAT_TEXT_INTENT_TEST"]="1"
        app.launchArguments=["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
            "-automaticModelLoad","NO","-translationSource","en","-translationTarget","ru","-automaticLanguage","NO",
            "-automaticSpeechVoice","NO","-automaticSpeechText","NO","-chatGPTTranslationMode","offline",
            "-historyRecordText","NO","-historyRecordAudio","NO","-historyRecordImages","NO"]
        app.launch()
        let first=app.buttons["fixture.text.one"]
        XCTAssertTrue(first.waitForExistence(timeout:90))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:first)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:90),.completed)
        first.tap()
        let editor=app.textViews["Original text"]
        XCTAssertTrue(editor.waitForExistence(timeout:20))
        func assertDraft(_ text:String) {
            let value=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",text),object:editor)
            XCTAssertEqual(XCTWaiter.wait(for:[value],timeout:15),.completed)
        }
        assertDraft("Good morning")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let second=app.buttons["fixture.text.two"]
        second.tap()
        let confirm=app.alerts["Replace the current text?"]
        XCTAssertTrue(confirm.waitForExistence(timeout:10))
        confirm.buttons["Cancel"].tap()
        assertDraft("Good morning")
        second.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout:10))
        confirm.buttons["Replace"].tap()
        assertDraft("Second message")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["fixture.text.empty"].tap()
        XCTAssertTrue(app.staticTexts["Pass non-empty text up to 1 MB."].waitForExistence(timeout:10))
        assertDraft("Second message")
        XCTAssertFalse(app.buttons["processing.cancel"].exists)
        print("TEXT_INTENT_DRAFT_PASS")
    }
    #endif

    @MainActor func testTextShortcutDiscoverabilityInSystemShortcuts() throws {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["KAT_TEXT_SHORTCUT_PAGE"] == "1" else {
            throw XCTSkip("Opt-in disposable simulator with the Shortcuts app")
        }
        continueAfterFailure = false
        let kat=XCUIApplication()
        let shortcuts=XCUIApplication(bundleIdentifier:"com.apple.shortcuts")
        defer { kat.terminate(); shortcuts.terminate() }
        shortcuts.launch()
        XCTAssertTrue(shortcuts.wait(for:.runningForeground,timeout:15))
        let welcome=shortcuts.staticTexts.matching(NSPredicate(format:"label IN %@",["What’s New in Shortcuts","What's New in Shortcuts"])).firstMatch
        if welcome.waitForExistence(timeout:8) {
            let next=shortcuts.buttons.matching(NSPredicate(format:"label == %@", "Continue"))
            guard next.count==1, next.element.isEnabled, next.element.isHittable,
                  !shortcuts.alerts.firstMatch.exists, welcome.exists else { return XCTFail("Unexpected welcome screen") }
            next.element.tap()
            XCTAssertTrue(welcome.waitForNonExistence(timeout:10))
        }
        kat.launchArguments=["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)","-automaticModelLoad","NO"]
        kat.launch()
        let settings=kat.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout:90))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:settings)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:90),.completed)
        settings.tap()
        let shortcutsMenu=kat.buttons["settings.iosShortcuts"]
        XCTAssertTrue(shortcutsMenu.waitForExistence(timeout:10));shortcutsMenu.tap()
        let actions=kat.descendants(matching:.any)["shortcut.openKatActions"].firstMatch
        // A clipped system link may be considered hittable while its actual
        // button lies below the list viewport. Reveal the entire control first.
        for _ in 0..<8 {
            if actions.exists && actions.isHittable &&
                actions.frame.minY > kat.frame.minY + 110 && actions.frame.maxY < kat.frame.maxY - 28 { break }
            kat.swipeUp()
        }
        XCTAssertTrue(actions.exists && actions.isHittable)
        XCTAssertLessThan(actions.frame.maxY,kat.frame.maxY-28)
        XCTAssertGreaterThan(actions.frame.minY,kat.frame.minY+110)
        print("TEXT_SHORTCUT_LINK_GEOMETRY",actions.frame,kat.frame)
        let help=XCTAttachment(screenshot:kat.screenshot());help.name="text-intent-help";help.lifetime = .keepAlways;add(help)
        actions.tap()
        let opened=shortcuts.wait(for:.runningForeground,timeout:20)
        if !opened {
            let shot=XCTAttachment(screenshot:XCUIScreen.main.screenshot());shot.name="text-shortcuts-link-not-opened";shot.lifetime = .keepAlways;add(shot)
        }
        XCTAssertTrue(opened)
        let item=shortcuts.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@ OR label CONTAINS %@", "Open text in Kat", "Открыть текст в Kat")).firstMatch
        let found=item.waitForExistence(timeout:15)
        let swap=shortcuts.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@ OR label CONTAINS %@", "Swap languages in Kat", "Поменять языки Kat местами")).firstMatch
        let speech=shortcuts.descendants(matching:.any).matching(NSPredicate(format:"label CONTAINS[c] %@ OR label CONTAINS %@", "Speak last translation", "Озвучить последний перевод Kat")).firstMatch
        let foundSwap=swap.waitForExistence(timeout:10)
        let foundSpeech=speech.waitForExistence(timeout:10)
        let result=XCTAttachment(screenshot:shortcuts.screenshot());result.name="text-intent-system-shortcuts";result.lifetime = .keepAlways;add(result)
        print("TEXT_SHORTCUT_PAGE_OPENED foundAction=\(found) swap=\(foundSwap) speech=\(foundSpeech)")
        XCTAssertTrue(found && foundSwap && foundSpeech)
        // The user explicitly runs/configures the shortcut; do not press a tile,
        // agree to a system permission or save a shortcut in this test.
        #else
        throw XCTSkip("Simulator only")
        #endif
    }

    @MainActor func testEnglishPronunciationSheetUsesBundledDictionary() throws {
        #if targetEnvironment(simulator) && KAT_TYPOGRAPHY_TEST
        guard ProcessInfo.processInfo.environment["KAT_TYPOGRAPHY_TEST"] == "1" else {
            throw XCTSkip("Opt-in simulator rendering-only pronunciation fixture")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment["KAT_PRONUNCIATION_TEST"] = "1"
        app.launchArguments = ["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
             "-automaticModelLoad","NO","-historyRecordText","NO","-historyRecordAudio","NO"]
        app.launch()
        let button = app.buttons["translation.pronunciation"]
        XCTAssertTrue(button.waitForExistence(timeout: 30)); button.tap()
        let reading = app.staticTexts["pronunciation.reading"]
        XCTAssertTrue(reading.waitForExistence(timeout: 20))
        let russian = app.buttons["Russian letters"]
        for _ in 0..<10 where !russian.isHittable { app.swipeUp() }
        XCTAssertTrue(russian.isHittable)
        russian.tap()
        let russianReady = XCTNSPredicateExpectation(predicate: NSPredicate(format:"label == %@", "че́кинг зэ во́йсоувэр ав зэ трэнзлэ́йшэн."), object: reading)
        XCTAssertEqual(XCTWaiter.wait(for:[russianReady], timeout:10), .completed, reading.label)
        previewEvidence("pronunciation-english-russian")
        let ipa = app.buttons["IPA"]
        XCTAssertTrue(ipa.isHittable); ipa.tap()
        let ipaReady = XCTNSPredicateExpectation(predicate: NSPredicate(format:"label == %@", "tʃɛkɪŋ ðə vɔɪsoʊvɚ ʌv ðə tɹænzleɪʃən."), object: reading)
        XCTAssertEqual(XCTWaiter.wait(for:[ipaReady], timeout:10), .completed, reading.label)
        previewEvidence("pronunciation-english-ipa")
        print("PRONUNCIATION_ENGLISH_PASS")
        #else
        throw XCTSkip("Simulator pronunciation fixture only")
        #endif
    }

    @MainActor func testThaiPronunciationSheetRetainsNumberAndTones() throws {
        #if targetEnvironment(simulator) && KAT_TYPOGRAPHY_TEST
        guard ProcessInfo.processInfo.environment["KAT_TYPOGRAPHY_TEST"] == "1" else {
            throw XCTSkip("Opt-in simulator pronunciation fixture")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment["KAT_PRONUNCIATION_TEST"] = "thai"
        app.launchArguments = ["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
             "-automaticModelLoad","NO","-historyRecordText","NO","-historyRecordAudio","NO","-showCyrillicGuide","NO"]
        app.launch()
        let button = app.buttons["translation.pronunciation"]
        XCTAssertTrue(button.waitForExistence(timeout: 30)); button.tap()
        let reading = app.staticTexts["pronunciation.reading"]
        XCTAssertTrue(reading.waitForExistence(timeout: 30))
        let expected = "ra:→ kha:→ ha:↘ phan→ ha:↘ ro:y˥ so:ng↗ ba:t˩"
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format:"label == %@", expected), object: reading)
        XCTAssertEqual(XCTWaiter.wait(for:[ready], timeout:20), .completed, reading.label)
        print("PRONUNCIATION_THAI_NUMBER_PASS")
        #else
        throw XCTSkip("Simulator pronunciation fixture only")
        #endif
    }

    @MainActor func testSettingsTypographyAndShortcutNavigation() throws {
        #if targetEnvironment(simulator) && KAT_TYPOGRAPHY_TEST
        guard ProcessInfo.processInfo.environment["KAT_TYPOGRAPHY_TEST"] == "1" else {
            throw XCTSkip("Opt-in simulator rendering-only typography fixture")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment["KAT_TYPOGRAPHY_TEST"] = "1"
        app.launchArguments = ["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
             "-automaticModelLoad","NO","-translationSource","en","-translationTarget","ru","-automaticLanguage","NO",
             "-recognitionPreference","whisper","-twoWayTranslation","YES","-translationAuto","NO",
             "-selectedTranslationModel","voxnexus-mt-06b-q4-0","-automaticSpeechVoice","YES","-automaticSpeechText","YES",
             "-historyRecordText","NO","-historyRecordAudio","NO","-chatGPTTranslationMode","offline"]
        app.launch()
        for mode in ["Voice", "Text"] {
            let item = app.segmentedControls.buttons[mode]
            XCTAssertTrue(item.waitForExistence(timeout: 90))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format:"enabled == true AND hittable == true"),object:item)
            XCTAssertEqual(XCTWaiter.wait(for:[ready], timeout:90), .completed)
            if mode != "Voice" { item.tap() }
            let additional = app.buttons["translation.additional"]
            XCTAssertTrue(additional.waitForExistence(timeout: 20))
            for _ in 0..<8 where !additional.isHittable { app.swipeUp() }
            XCTAssertTrue(additional.isHittable)
            if !app.switches["language.twoWay"].exists { additional.tap() }
            for tag in ["language.twoWay", "language.automaticSpeech"] {
                let row = app.switches[tag]
                XCTAssertTrue(row.waitForExistence(timeout: 10))
                for _ in 0..<9 where !row.isHittable { app.swipeUp() }
                XCTAssertTrue(row.isHittable, tag)
                let shot = XCTAttachment(screenshot: row.screenshot())
                shot.name = "typography-\(mode)-\(tag)"
                shot.lifetime = .keepAlways
                add(shot)
            }
            previewEvidence("typography-\(mode)-workspace")
            print("TYPOGRAPHY_OPTIONS_PRESENT \(mode)")
        }
        // Root settings contain uniform categories, not an inline installation card.
        let settings = app.buttons["settings.open"]
        for _ in 0..<8 where !settings.isHittable { app.swipeDown() }
        XCTAssertTrue(settings.isHittable); settings.tap()
        let screen = app.buttons["settings.screenTranslation"]
        XCTAssertFalse(app.buttons["shortcut.Kat-preview"].exists)
        XCTAssertFalse(app.buttons["shortcut.pickScreenshot"].exists)
        previewEvidence("typography-settings-root")
        // SwiftUI's lazy list does not create offscreen accessibility rows
        // at the largest fonts; actually scroll to the destination.
        for _ in 0..<12 where !screen.isHittable { app.swipeUp() }
        XCTAssertTrue(screen.exists && screen.isHittable)
        XCTAssertFalse(app.buttons["shortcut.Kat-preview"].exists)
        XCTAssertFalse(app.buttons["shortcut.pickScreenshot"].exists)
        previewEvidence("typography-settings-screen-row")
        screen.tap()
        let add = app.buttons["shortcut.Kat-preview"]
        for _ in 0..<10 where !add.isHittable { app.swipeUp() }
        XCTAssertTrue(add.exists && add.isHittable)
        let picker = app.buttons["shortcut.pickScreenshot"]
        for _ in 0..<10 where !picker.isHittable { app.swipeUp() }
        XCTAssertTrue(picker.isHittable)
        previewEvidence("typography-screen-translation")
        print("TYPOGRAPHY_ROOT_NAVIGATION_PASS")
        #else
        throw XCTSkip("Simulator typography fixture only")
        #endif
    }

    @MainActor func testStoredBooleanOverridesForTwoWayAndAutoModel() throws {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["KAT_BOOLEAN_OVERRIDES"] == "1" else {
            throw XCTSkip("Opt-in disposable simulator preference decoding check")
        }
        continueAfterFailure = false
        let app=XCUIApplication()
        defer { app.terminate() }
        for enabled in [false,true] {
            let yesNo=enabled ? "YES" : "NO"
            app.launchArguments=["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
                "-automaticModelLoad","NO","-translationSource","en","-translationTarget","ru","-automaticLanguage","NO",
                "-translationAuto",yesNo,"-selectedTranslationModel","voxnexus-mt-06b-q4-0",
                "-twoWayTranslation",yesNo,"-automaticSpeechVoice","NO","-automaticSpeechText","NO","-chatGPTTranslationMode","offline"]
            app.launch()
            let mode=app.segmentedControls.buttons["Text"]
            XCTAssertTrue(mode.waitForExistence(timeout:90))
            let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:mode)
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:90),.completed); mode.tap()
            let additional=app.buttons["translation.additional"]
            XCTAssertTrue(additional.waitForExistence(timeout:15))
            for _ in 0..<8 where !additional.isHittable { app.swipeUp() }
            XCTAssertTrue(additional.isHittable); additional.tap()
            let twoWay=app.switches["language.twoWay"]
            XCTAssertTrue(twoWay.waitForExistence(timeout:15))
            XCTAssertEqual(twoWay.value as? String,enabled ? "1" : "0")
            let speech=app.switches["language.automaticSpeech"]
            if speech.exists { XCTAssertEqual(speech.value as? String,"0") }
            let settings=app.buttons["Settings"]
            XCTAssertTrue(settings.waitForExistence(timeout:15));settings.tap()
            let setup=app.buttons["settings.setup"]
            XCTAssertTrue(setup.waitForExistence(timeout:10));setup.tap()
            let picker=app.descendants(matching:.any)["setup.translation.picker"].firstMatch
            XCTAssertTrue(picker.waitForExistence(timeout:90))
            let selection=picker.label+" "+(picker.value as? String ?? "")
            XCTAssertTrue(selection.contains(enabled ? "Auto" : "VoxNexus"),selection)
            print("BOOLEAN_OVERRIDE_PASS twoWay=\(enabled) auto=\(selection)")
            app.terminate()
        }
        print("BOOLEAN_OVERRIDES_PASS")
        #else
        throw XCTSkip("Simulator only")
        #endif
    }

    #if targetEnvironment(simulator)
    /// A fixed download panel used to hide the first match as the keyboard appeared.
    @MainActor func testQuickSetupScrollBounds() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        defer {
            app.terminate()
            XCUIDevice.shared.orientation = .portrait
        }
        app.launchArguments = ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", "ru",
            "-AppleLanguages", "(ru)", "-automaticModelLoad", "NO", "-chatGPTTranslationMode", "offline",
            "-automaticRequiredWiFiDownloads", "NO", "-translationSource", "ru", "-translationTarget", "en"]
        app.launch()
        let settings = app.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout: 45))
        let ready = expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: settings)
        wait(for: [ready], timeout: 45)
        settings.tap()
        let setup = app.buttons["settings.setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 10))
        setup.tap()
        let search = app.textFields["setup.search.targets"]
        let form = app.scrollViews.containing(.textField, identifier: "setup.search.targets").firstMatch
        let bar = app.otherElements["setup.bar"].firstMatch
        let wifi = form.switches["setup.automaticRequiredWiFi"].firstMatch
        let nav = app.navigationBars["Ваши языки"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 90))
        XCTAssertTrue(nav.waitForExistence(timeout: 10))
        XCTAssertTrue(bar.waitForExistence(timeout: 10))

        func inline() -> Bool { form.otherElements["setup.bar"].firstMatch.exists }
        func viewport() -> CGRect {
            var frame = form.frame.intersection(app.frame)
            let top = max(frame.minY, nav.frame.maxY)
            let bottom = inline() ? frame.maxY : min(frame.maxY, bar.frame.minY)
            frame.origin.y = top
            frame.size.height = max(0, bottom - top)
            return frame
        }
        func reveal(_ element: XCUIElement) {
            for _ in 0..<18 {
                let frame = viewport()
                if element.exists && element.isHittable && frame.contains(
                    CGPoint(x: element.frame.midX, y: element.frame.midY)) { return }
                // The outside margin scrolls the form even next to the language pickers.
                let origin = app.coordinate(withNormalizedOffset: .zero)
                let delta = element.frame.midY - frame.midY
                let up = delta > 0
                let startY = up ? frame.maxY - 30 : frame.minY + 30
                let distance = min(abs(delta), frame.height - 60)
                let endY = startY + (up ? -distance : distance)
                let start = origin.withOffset(CGVector(dx: frame.minX + 15, dy: startY))
                let end = origin.withOffset(CGVector(dx: frame.minX + 15, dy: endY))
                let speed: XCUIGestureVelocity = abs(delta) > frame.height * 1.5 ? .fast : .slow
                start.press(forDuration: 0.1, thenDragTo: end, withVelocity: speed, thenHoldForDuration: 0.25)
            }
            XCTFail("Unreachable control: \(element.identifier)")
        }
        reveal(search)
        if inline() {
            let primary = app.textFields["setup.search.primary"]
            XCTAssertLessThanOrEqual(primary.frame.maxY, search.frame.minY)
        } else {
            XCTAssertLessThanOrEqual(form.frame.maxY, bar.frame.minY + 1)
        }
        search.tap()
        search.typeText("th")
        let result = app.buttons["setup.target.th"]
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        previewEvidence("quick-search")
        // Calling tap() first lets XCTest auto-scroll a covered row into view.
        // Check the whole match while the keyboard is still up.
        let visible = viewport()
        XCTAssertTrue(inline())
        XCTAssertGreaterThanOrEqual(search.frame.minY, visible.minY - 1)
        XCTAssertLessThanOrEqual(result.frame.maxY, visible.maxY + 1)
        XCTAssertTrue(result.isHittable)
        if app.keyboards.firstMatch.exists {
            XCTAssertLessThanOrEqual(result.frame.maxY, app.keyboards.firstMatch.frame.minY)
        }
        result.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
        XCUIDevice.shared.orientation = .landscapeLeft
        let horizontal = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { app.frame.width > app.frame.height }
        }, evaluatedWith: app)
        wait(for: [horizontal], timeout: 10)
        previewEvidence("quick-landscape")
        if app.frame.height < 500 { XCTAssertTrue(inline()) }
        XCUIDevice.shared.orientation = .portrait
        let vertical = expectation(for: NSPredicate { _, _ in
            MainActor.assumeIsolated { app.frame.width < app.frame.height }
        }, evaluatedWith: app)
        wait(for: [vertical], timeout: 10)
        reveal(wifi)
        previewEvidence("quick-bottom")
        XCTAssertTrue(wifi.isHittable)
        XCTAssertLessThanOrEqual(wifi.frame.maxY, bar.frame.minY + 1)
        if !inline() { XCTAssertLessThanOrEqual(wifi.frame.maxY, viewport().maxY + 1) }
        XCTAssertTrue(nav.buttons["sheet.done"].isHittable)
    }
    #endif

    @MainActor func testSetupRemainingSizeTracksModelAndSpeechDraft() throws {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["KAT_SETUP_SIZE_CHECK"] == "1" else {
            throw XCTSkip("Opt-in disposable simulator setup size check")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", "en",
            "-AppleLanguages", "(en)", "-automaticModelLoad", "NO", "-translationSource", "ru", "-translationTarget", "en"]
        app.launch()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 90))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: settings)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 90), .completed)
        settings.tap()
        let setup = app.buttons["settings.setup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 10)); setup.tap()
        let search = app.textFields["setup.search.targets"]
        XCTAssertTrue(search.waitForExistence(timeout: 120))
        let scroll = app.scrollViews.containing(.textField, identifier: "setup.search.targets").firstMatch
        let bar = app.otherElements["setup.bar"]
        func viewport() -> CGRect {
            var visible = scroll.frame.intersection(app.frame)
            let navigation = app.navigationBars.firstMatch
            if navigation.exists, navigation.frame.maxY > visible.minY, navigation.frame.maxY < visible.maxY {
                let bottom=visible.maxY
                visible.origin.y=navigation.frame.maxY
                visible.size.height=bottom-visible.minY
            }
            // The accessibility-size footer is part of the scroll content.
            if bar.exists && !scroll.descendants(matching: .any)["setup.bar"].exists &&
                bar.frame.minY > visible.minY {
                visible.size.height = min(visible.maxY,bar.frame.minY) - visible.minY
            }
            return visible
        }
        func show(_ element: XCUIElement) {
            for _ in 0..<20 {
                let v=viewport()
                if element.exists && element.isHittable && v.insetBy(dx:0,dy:8).contains(CGPoint(x:element.frame.midX,y:element.frame.midY)) { return }
                let up = !element.exists || element.frame.midY >= v.midY
                let from = CGPoint(x:v.midX,y:v.minY+v.height*(up ? 0.78 : 0.25))
                let to = CGPoint(x:v.midX,y:v.minY+v.height*(up ? 0.25 : 0.78))
                let origin=app.coordinate(withNormalizedOffset:.zero)
                origin.withOffset(CGVector(dx:from.x-app.frame.minX,dy:from.y-app.frame.minY))
                    .press(forDuration:0.1,thenDragTo:origin.withOffset(CGVector(dx:to.x-app.frame.minX,dy:to.y-app.frame.minY)))
            }
            let shot=XCTAttachment(screenshot:app.screenshot());shot.name="setup-element-unreachable";shot.lifetime = .keepAlways;add(shot)
            XCTFail("Unreachable \(element.identifier): \(element.frame), viewport \(viewport())")
        }
        let bytes = app.staticTexts["setup.bytes"]
        func label() -> String {
            XCTAssertTrue(bytes.waitForExistence(timeout: 20))
            XCTAssertFalse(bytes.label.contains("Verifying models"), bytes.label)
            return bytes.label
        }
        let recognition = app.switches["setup.recognition"]
        let speech = app.switches["setup.speech"]
        func setSwitch(_ element: XCUIElement, _ on: Bool) {
            let desired = on ? "1" : "0"
            XCTAssertTrue(element.isHittable)
            let before = element.value as? String ?? "?"
            if before != desired {
                let shot=XCTAttachment(screenshot:app.screenshot());shot.name="setup-\(element.identifier)-before";shot.lifetime = .keepAlways;add(shot)
                print("SETUP_SWITCH_GEOMETRY",element.identifier,element.frame,"viewport",viewport())
                element.tap()
                let changed=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",desired),object:element)
                if XCTWaiter.wait(for:[changed],timeout:2) != .completed {
                    element.coordinate(withNormalizedOffset:CGVector(dx:0.92,dy:0.5)).tap()
                    let trailing=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",desired),object:element)
                    _=XCTWaiter.wait(for:[trailing],timeout:2)
                }
            }
            let after = element.value as? String ?? "?"
            print("SETUP_SWITCH",element.identifier,before,"->",after)
            if after != desired {
                let shot=XCTAttachment(screenshot:app.screenshot());shot.name="setup-\(element.identifier)-after";shot.lifetime = .keepAlways;add(shot)
            }
            XCTAssertEqual(after,desired)
        }
        show(recognition); setSwitch(recognition,false)
        show(speech); setSwitch(speech,false)
        XCTAssertEqual(recognition.value as? String,"0")
        XCTAssertEqual(speech.value as? String,"0")
        let picker = app.descendants(matching: .any)["setup.translation.picker"].firstMatch
        show(picker)
        func select(_ title: String) {
            show(picker); picker.tap()
            let candidate = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
            XCTAssertTrue(candidate.waitForExistence(timeout: 10), title)
            candidate.tap()
        }
        select("VoxNexus · 0.6B")
        let vox=label()
        select("Index-Translate 9B · MTP2")
        let index=label()
        func mb(_ value: String) throws -> Double {
            if !value.hasPrefix("Remaining download:") && !value.hasPrefix("Remaining preparation:") {
                XCTAssertTrue(value.lowercased().contains("downloaded"),value)
                return 0
            }
            let parts=value.split(whereSeparator: { $0.isWhitespace })
            let amount=try XCTUnwrap(Double(parts[parts.count-2].replacingOccurrences(of:",",with:"")))
            return parts.last=="GB" ? amount*1000 : amount
        }
        XCTAssertLessThanOrEqual(try mb(vox),363.0,vox)
        XCTAssertGreaterThan(try mb(index),5000,index)
        XCTAssertEqual(recognition.value as? String,"0")
        XCTAssertEqual(speech.value as? String,"0")
        select("VoxNexus · 0.6B")
        XCTAssertEqual(label(),vox)
        print("SETUP_SIZE_MODEL_VOX",vox,"INDEX",index)
        // Return to speech switches within the actual scroll viewport.
        show(recognition)
        setSwitch(recognition,true)
        let withASR=label()
        XCTAssertGreaterThan(try mb(withASR),try mb(vox))
        setSwitch(recognition,false)
        XCTAssertEqual(label(),vox)
        print("SETUP_SIZE_WITH_ASR",withASR,"WITHOUT",vox)
        let action=app.buttons["setup.download"]
        let inline=scroll.descendants(matching: .any)["setup.bar"].exists
        if inline { show(bytes); show(action) }
        XCTAssertTrue(bytes.exists)
        XCTAssertTrue(action.isHittable)
        print("SETUP_ACTION_REACHABLE",action.frame,"viewport",viewport())
        if inline {
            let shot=XCTAttachment(screenshot:app.screenshot());shot.name="setup-inline-action";shot.lifetime = .keepAlways;add(shot)
        }
        let later=app.buttons["Later"]
        XCTAssertTrue(later.waitForExistence(timeout: 10))
        later.tap()
        XCTAssertFalse(bytes.exists)
        print("SETUP_DRAFT_SIZE_PASS")
        #else
        throw XCTSkip("Simulator only")
        #endif
    }

    @MainActor func testLanguageSetupDependenciesAndSearch() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        for english in [false, true] {
            app.launchArguments = ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", english ? "en" : "ru", "-AppleLanguages", english ? "(en)" : "(ru)", "-automaticModelLoad", "NO", "-translationSource", "ru", "-translationTarget", "en"]
            app.launch()
            let settings = app.buttons[english ? "Settings" : "Настройки"]
            XCTAssertTrue(settings.waitForExistence(timeout: 60))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: settings)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed)
            settings.tap()
            let setup = app.buttons["settings.setup"]
            XCTAssertTrue(setup.waitForExistence(timeout: 10)); setup.tap()
            XCTAssertTrue(app.textFields["setup.search.targets"].waitForExistence(timeout: 10))
            let voice = app.switches["setup.recognition"]
            XCTAssertEqual(voice.value as? String, "1")
            XCTAssertEqual(app.switches["setup.speech"].value as? String, "1")
            let search = app.textFields["setup.search.targets"]
            search.tap(); search.typeText(english ? "Thai" : "th")
            let thai = app.buttons["setup.target.th"]
            XCTAssertTrue(thai.waitForExistence(timeout: 5)); thai.tap()
            app.swipeUp()
            let kit = app.descendants(matching: .any).matching(identifier: "setup.asr.whisper-large-v3-turbo-q8_0").firstMatch
            for _ in 0..<4 where !kit.isHittable { app.swipeUp() }
            XCTAssertTrue(kit.exists)
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = english ? "language-setup-en" : "language-setup-ru"; shot.lifetime = .keepAlways; add(shot)
            // Dismiss without saving or downloading; the test preserves installed models and user choices.
            app.buttons.matching(NSPredicate(format: "label IN %@", ["Позже", "Later"])).firstMatch.tap()
            app.terminate()
        }
    }
    /// Line starts on a panel screen: every element that begins a line must start on a text edge
    /// shared with other lines. A lone start 4–24 pt off the nearest edge is the "not quite even"
    /// look (extra button insets, stray padding); larger offsets are icons or nested content.
    @MainActor private func misalignedLineStarts(_ app: XCUIApplication, in scope: XCUIElement, screen: String) -> [String] {
        let bounds = app.windows.firstMatch.frame
        // Scoped to the sheet: the screen underneath stays in the accessibility tree.
        let items = (scope.staticTexts.allElementsBoundByIndex + scope.buttons.allElementsBoundByIndex + scope.switches.allElementsBoundByIndex)
            .map { ($0.label, $0.frame) }
            .filter { !$0.1.isEmpty && $0.1.width < bounds.width - 1 && $0.1.minY >= bounds.minY + 100 && $0.1.maxY <= bounds.maxY - 40 && $0.1.minX < bounds.midX }
        func overlaps(_ a: CGRect, _ b: CGRect) -> Bool { min(a.maxY, b.maxY) - max(a.minY, b.minY) > min(a.height, b.height) / 2 }
        // Row buttons whose label holds other texts are containers, not line content.
        // A list row that holds a single text reports the whole cell frame; it says nothing about insets.
        let cells = scope.cells.allElementsBoundByIndex.map(\.frame)
        let leaves = items.filter { item in !items.contains { $0.1 != item.1 && item.1.contains($0.1) }
            && !cells.contains { abs($0.minX - item.1.minX) < 1 && abs($0.width - item.1.width) < 1 } }
        let starts = leaves.filter { item in !leaves.contains { $0.1 != item.1 && overlaps($0.1, item.1) && $0.1.minX < item.1.minX - 1 } }
        // Text edges are line starts shared by at least two lines (cards and nested panels each
        // have one); a lone start a few points off the nearest edge is the misalignment.
        let counts = Dictionary(grouping: starts) { Int($0.1.minX.rounded()) }.mapValues(\.count)
        let edges = counts.filter { $0.value >= 2 }.keys
        return starts.compactMap { item in
            let x = Int(item.1.minX.rounded())
            guard counts[x] == 1, let edge = edges.min(by: { abs($0 - x) < abs($1 - x) }) else { return nil }
            let offset = x - edge
            // 4 pt tolerance: SF Symbols in Labels carry a few points of side bearing.
            return abs(offset) > 4 && abs(offset) < 24 ? "\(screen): «\(item.0.prefix(50))» starts \(offset) pt from the text edge (x \(x), edge \(edge), y \(Int(item.1.minY)))" : nil
        }
    }

    /// Rightmost x (points) of the lime accent on one screenshot row, scanning right from `from`.
    private func rightmostAccentX(_ image: UIImage, y: CGFloat, from: CGFloat) -> CGFloat? {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let scale = CGFloat(cg.width) / image.size.width, row = Int(y * scale), stride = cg.bytesPerRow, step = cg.bitsPerPixel / 8
        guard row >= 0, row < cg.height, step >= 3 else { return nil }
        let bgr = cg.bitmapInfo.contains(.byteOrder32Little)
        var found: Int?
        for x in Int(from * scale)..<cg.width {
            let o = row * stride + x * step
            let (r, g, b) = bgr ? (bytes[o + 2], bytes[o + 1], bytes[o]) : (bytes[o], bytes[o + 1], bytes[o + 2])
            if g > 200 && r > 150 && b < 120 { found = x }
        }
        return found.map { CGFloat($0 + 1) / scale }
    }

    /// Read-only audit of the Models and language setup screens; nothing is downloaded or saved.
    @MainActor func testPanelScreensAlignLineStarts() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        app.launchArguments = ["-automaticModelLoad", "NO"]
        app.launch()
        var problems = Set<String>()
        let models = app.buttons.matching(NSPredicate(format: "label IN %@", ["Модели", "Models"])).firstMatch
        XCTAssertTrue(models.waitForExistence(timeout: 120)); models.tap()
        let setup = app.buttons["models.languageSetup"]
        XCTAssertTrue(setup.waitForExistence(timeout: 10))
        for step in 0..<10 {
            let found = misalignedLineStarts(app, in: app.collectionViews.containing(.button, identifier: "models.languageSetup").firstMatch, screen: "models")
            if !found.isEmpty { let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "audit-models-problem-\(step)"; shot.lifetime = .keepAlways; add(shot) }
            problems.formUnion(found)
            if step == 0 { let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "audit-models"; shot.lifetime = .keepAlways; add(shot) }
            app.swipeUp()
        }
        for _ in 0..<12 where !setup.isHittable { app.swipeDown() }
        setup.tap()
        XCTAssertTrue(app.textFields["setup.search.targets"].waitForExistence(timeout: 30))
        // Side-by-side actions share one width (an inactive Download once rendered as bare text).
        let done = app.buttons["setup.done"], download = app.buttons["setup.download"]
        if done.exists { XCTAssertEqual(done.frame.width, download.frame.width, accuracy: 1, "Download and Done widths differ") }
        // Sizes use the app language, not the system one (an English UI once showed «ГБ»).
        let english = app.staticTexts["Your languages"].exists || app.navigationBars["Your languages"].exists
        let foreignUnits = english ? ["ГБ", "МБ", "КБ"] : [" GB", " MB", " KB"]
        let sizes = app.staticTexts.allElementsBoundByIndex.map(\.label).filter { label in foreignUnits.contains { label.contains($0) } }
        XCTAssertTrue(sizes.isEmpty, "Units in the other language: \(sizes.prefix(3))")
        let panel = app.otherElements["setup.panel.models"], bar = app.otherElements["setup.bar"]
        XCTAssertTrue(panel.exists && bar.exists, "Setup panels must be reachable by identifier")
        for step in 0..<4 {
            // Toggles stay within the width of the cards above and below them.
            // The system switch draws its track beyond its frame, so measure the drawn pixels.
            let screen = app.screenshot().image
            for toggle in [app.switches["setup.recognition"], app.switches["setup.speech"]] where toggle.exists && toggle.frame.minY > 100 && toggle.frame.maxY < bar.frame.minY {
                if let drawn = rightmostAccentX(screen, y: toggle.frame.midY, from: toggle.frame.midX), drawn > panel.frame.maxX + 1 {
                    problems.insert("setup: toggle drawn \(Int(drawn - panel.frame.maxX)) pt right of the cards")
                }
            }
            problems.formUnion(misalignedLineStarts(app, in: app.scrollViews.containing(.textField, identifier: "setup.search.targets").firstMatch, screen: "setup"))
            if step == 0 { let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "audit-setup"; shot.lifetime = .keepAlways; add(shot) }
            app.swipeUp()
        }
        // Scrolled to the end, the bottom bar covers no control.
        for _ in 0..<4 { app.swipeUp() }
        // Sizes in the models card sit at its right text edge, as on Mac.
        for size in panel.staticTexts.matching(identifier: "setup.size").allElementsBoundByIndex {
            if abs(panel.frame.maxX - 16 - size.frame.maxX) > 2 { problems.insert("setup: size «\(size.label)» ends \(Int(panel.frame.maxX - 16 - size.frame.maxX)) pt left of the card edge") }
        }
        // Scrolled to the end, the content (the models card and the notes under it) clears the bottom bar.
        let last = app.scrollViews.containing(.textField, identifier: "setup.search.targets").firstMatch.staticTexts.allElementsBoundByIndex.last
        if let last, bar.exists, last.frame.maxY > bar.frame.minY { problems.insert("setup: bottom bar covers «\(last.label.prefix(40))»") }
        if panel.exists, bar.exists, panel.frame.maxY > bar.frame.minY { problems.insert("setup: bottom bar covers the models card") }
        XCTAssertTrue(problems.isEmpty, problems.sorted().joined(separator: "\n"))
    }
    @MainActor func testHybridRecognitionPackagesAreReadyInBothUILanguages() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        for english in [false, true] {
            let code = english ? "en" : "ru"
            app.launchArguments = ["-AppleLanguages", "(\(code))", "-automaticModelLoad", "NO"]
            app.launch()
            let models = app.buttons[english ? "Models" : "Модели"]
            XCTAssertTrue(models.waitForExistence(timeout: 120)); models.tap()
            // Restoring every installed voice/model continues after this sheet opens.
            XCTAssertTrue(app.staticTexts[english ? "Translation packages are ready" : "Пакеты для перевода готовы"].waitForExistence(timeout: 180))
            for id in ["asr-parakeet-ultra", "whisper-large-v3-turbo-q8_0"] {
                let ready = app.descendants(matching: .any).matching(identifier: "model.installed." + id).firstMatch
                for _ in 0..<14 { if ready.exists && ready.isHittable { break }; app.swipeUp() }
                XCTAssertTrue(ready.exists); XCTAssertTrue(ready.isHittable)
                XCTAssertFalse(app.buttons["model.download." + id].exists)
                let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "recognition-" + id + "-" + code; shot.lifetime = .keepAlways; add(shot)
            }
            app.terminate()
        }
    }
    @MainActor func testPrivacyAndRecordingPreviewSetting() throws {
        let app = XCUIApplication()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        for english in [false, true] {
            app.launchArguments = ["-AppleLanguages", english ? "(en)" : "(ru)", "-automaticModelLoad", "NO"]
            app.launch()
            XCTAssertFalse(app.buttons["toolbar.diagnostics"].exists)
            app.buttons[english ? "Settings" : "Настройки"].tap()
            XCTAssertTrue(app.staticTexts[english ? "Recording controls" : "Управление записью"].waitForExistence(timeout: 10))
            let top = XCTAttachment(screenshot: app.screenshot()); top.name = english ? "settings-top-en" : "settings-top-ru"; top.lifetime = .keepAlways; add(top)
            let preview = app.switches["settings.recordingPreprocessing"]
            for _ in 0..<4 where !preview.isHittable { app.swipeUp() }
            XCTAssertTrue(preview.exists)
            let previewWasOn = preview.value as? String == "1"
            if !previewWasOn { preview.switches.firstMatch.tap() }
            XCTAssertEqual(preview.value as? String, "1")
            let verification = app.switches["settings.recordingPreviewVerification"]
            for _ in 0..<3 where !verification.isHittable { app.swipeUp() }
            XCTAssertTrue(verification.exists)
            XCTAssertEqual(verification.value as? String, "1")
            verification.switches.firstMatch.tap(); XCTAssertEqual(verification.value as? String, "0")
            verification.switches.firstMatch.tap(); XCTAssertEqual(verification.value as? String, "1")
            let experiment = XCTAttachment(screenshot: app.screenshot()); experiment.name = english ? "settings-experiment-en" : "settings-experiment-ru"; experiment.lifetime = .keepAlways; add(experiment)
            if !previewWasOn { preview.switches.firstMatch.tap() }
            let privacy = app.buttons["settings.privacy"]
            for _ in 0..<10 where !privacy.isHittable { app.swipeUp() }
            XCTAssertTrue(app.staticTexts["settings.version"].exists || app.otherElements["settings.version"].exists)
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = english ? "about-en" : "about-ru"; shot.lifetime = .keepAlways; add(shot)
            let diagnostics = app.switches["settings.showTechnicalInfo"]
            XCTAssertTrue(diagnostics.exists)
            XCTAssertEqual(diagnostics.value as? String, "0")
            diagnostics.switches.firstMatch.tap()
            app.buttons[english ? "Done" : "Готово"].firstMatch.tap()
            XCTAssertTrue(app.buttons["toolbar.diagnostics"].waitForExistence(timeout: 5))
            app.buttons[english ? "Settings" : "Настройки"].tap()
            for _ in 0..<12 where !diagnostics.isHittable { app.swipeUp() }
            diagnostics.switches.firstMatch.tap()
            app.buttons[english ? "Done" : "Готово"].firstMatch.tap()
            XCTAssertFalse(app.buttons["toolbar.diagnostics"].exists)
            app.buttons[english ? "Settings" : "Настройки"].tap()
            for _ in 0..<12 where !privacy.isHittable { app.swipeUp() }
            privacy.tap()
            XCTAssertTrue(app.staticTexts[english ? "On-device processing" : "Обработка на устройстве"].waitForExistence(timeout: 5))
            let policy = XCTAttachment(screenshot: app.screenshot()); policy.name = english ? "privacy-en" : "privacy-ru"; policy.lifetime = .keepAlways; add(policy)
            app.terminate()
        }
    }
    @MainActor func testRecordingPreviewShortCaptureCanRestart() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OT_TTS_MEMORY_TRACE"] = "1"
        // A prior interrupted developer run may leave the intentional startup crash guard.
        // Override it only in this test's argument domain; normal app behavior is unchanged.
        app.launchArguments = ["-AppleLanguages", "(ru)", "-automaticModelLoad", "YES", "-unfinishedAutomaticModelLoad", "ui-test", "-selectedTranslationModel", "qwen35-9b-q4km", "-recordingPreprocessing", "YES", "-memorySaving", "NO", "-recordingMode", "toggle", "-translationSource", "ru", "-translationTarget", "en", "-automaticLanguage", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        defer { app.terminate(); app.launchArguments = []; app.launchEnvironment = [:]; app.launch() }
        app.launch()
        let record = app.buttons["voice.record"]
        XCTAssertTrue(record.waitForExistence(timeout: 180))
        for _ in 0..<2 {
            record.tap()
            let pause = app.buttons["voice.pauseResume"]
            XCTAssertTrue(pause.waitForExistence(timeout: 10))
            record.tap()
            let ready = NSPredicate(format: "enabled == true")
            expectation(for: ready, evaluatedWith: app.buttons["Настройки"])
            waitForExpectations(timeout: 45)
        }
    }
    @MainActor private func endLanguageSearch(_ app: XCUIApplication) {
        // iOS temporarily replaces the sheet's Done toolbar while the search field is active.
        for label in ["Close", "Cancel", "Закрыть", "Отменить", "Отмена"] {
            let cancel = app.buttons[label].firstMatch
            if cancel.exists { cancel.tap(); return }
        }
    }

    @MainActor func testRussianEnglishInterfaceAndAlignedLanguageIcons() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        func screenshot(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }
        for english in [false, true] {
            app.terminate()
            let code = english ? "en" : "ru"
            app.launchArguments = ["-AppleLanguages", "(\(code))", "-AppleLocale", english ? "en_US" : "ru_RU", "-automaticModelLoad", "NO", "-showTechnicalInfo", "YES"] + ["-showTechnicalInfo", "YES"]
            app.launch()
            XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 120))
            let source = app.buttons["language.source"].value as? String
            let target = app.buttons["language.target"].value as? String
            let selectedModel = app.staticTexts["model.current"].label
            XCTAssertTrue(app.buttons[english ? "Voice" : "Голос"].exists)
            app.buttons[english ? "Text" : "Текст"].tap()
            XCTAssertTrue(app.buttons["text.translate"].exists)
            screenshot(code + "-text")
            app.buttons[english ? "Voice" : "Голос"].tap()
            app.buttons[english ? "Settings" : "Настройки"].tap()
            XCTAssertTrue(app.staticTexts[english ? "Recording controls" : "Управление записью"].waitForExistence(timeout: 10))
            screenshot(code + "-settings")
            app.buttons[english ? "Voices and samples" : "Голоса и образцы"].tap()
            XCTAssertTrue(app.navigationBars[english ? "Voices" : "Голоса"].waitForExistence(timeout: 10))
            screenshot(code + "-voices")
            app.navigationBars[english ? "Voices" : "Голоса"].buttons.firstMatch.tap()
            app.buttons[english ? "Done" : "Готово"].firstMatch.tap()
            app.buttons[english ? "Models" : "Модели"].tap()
            XCTAssertTrue(app.staticTexts[english ? "Translation model" : "Модель перевода"].waitForExistence(timeout: 10))
            screenshot(code + "-models")
            app.buttons[english ? "Done" : "Готово"].firstMatch.tap()
            app.buttons[english ? "Report and measurements" : "Отчёт и измерения"].tap()
            XCTAssertTrue(app.staticTexts[english ? "Current resources" : "Ресурсы сейчас"].waitForExistence(timeout: 10))
            screenshot(code + "-diagnostics")
            app.buttons[english ? "Done" : "Готово"].firstMatch.tap()
            let queries = english ? [("Русский", "ru")] : [("Болгарский", "bg"), ("Верхнелужицкий", "hsb"), ("Гаитянский", "ht"), ("Валлийский", "cy")]
            var columnX: [CGFloat]?
            for (query, id) in queries {
                app.buttons["language.target"].tap()
                let search = app.searchFields.firstMatch
                XCTAssertTrue(search.waitForExistence(timeout: 10))
                search.tap()
                if !app.keyboards.firstMatch.waitForExistence(timeout: 3) { search.tap() }
                search.typeText(query)
                XCTAssertTrue(app.buttons["language.option." + id].waitForExistence(timeout: 10))
                let mic = app.images["language.speech." + id]
                let voice = app.buttons["language.voice." + id]
                let favorite = app.buttons["language.favorite." + id]
                XCTAssertTrue(mic.exists)
                XCTAssertEqual(mic.frame.midY, voice.frame.midY, accuracy: 2)
                XCTAssertEqual(voice.frame.midY, favorite.frame.midY, accuracy: 2)
                let positions = [mic.frame.midX, voice.frame.midX, favorite.frame.midX]
                if let columnX { for index in 0..<3 { XCTAssertEqual(columnX[index], positions[index], accuracy: 2) } }
                columnX = positions
                screenshot(code + "-language-" + id)
                endLanguageSearch(app)
                app.buttons["language.close"].tap()
            }
            XCTAssertEqual(app.buttons["language.source"].value as? String, source)
            XCTAssertEqual(app.buttons["language.target"].value as? String, target)
            XCTAssertEqual(app.staticTexts["model.current"].label, selectedModel)
        }
    }

    @MainActor func testLanguageCapabilityIcons() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "NO", "-languageSetupCompleted", "YES", "-appInterfaceLanguage", "ru", "-selectedTranslationModel", "qwen35-9b-q4km"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 120))
        app.buttons["language.target"].tap()
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "language-capabilities-list"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["language.legend"].tap()
        XCTAssertTrue(app.staticTexts["Озвучка доступна — голос нужно скачать"].waitForExistence(timeout: 5))
        let legend = XCTAttachment(screenshot: app.screenshot())
        legend.name = "language-icon-legend"; legend.lifetime = .keepAlways; add(legend)
        app.buttons["language.legend"].tap()
        for (query, id, speech, voice) in [
            ("Русский", "ru", "Распознавание речи поддерживается", "Озвучка"),
            ("Indonesian", "id", "Распознавание речи поддерживается", "Озвучка"),
            ("Балийский", "ban", "Распознавание речи", "Озвучка")
        ] {
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap(); search.typeText(query)
            let row = app.buttons["language.option." + id]
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertTrue((row.value as? String ?? "").contains(speech))
            XCTAssertTrue((row.value as? String ?? "").contains(voice))
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "language-capabilities-" + id; shot.lifetime = .keepAlways; add(shot)
            endLanguageSearch(app)
            app.buttons["language.close"].tap()
            app.buttons["language.target"].tap()
        }
        app.buttons["language.close"].tap()
    }

    @MainActor func testAllTransferredVoicesAreReady() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-automaticModelLoad", "NO"]
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        app.launch()
        let settings = app.buttons["Настройки"]
        XCTAssertTrue(settings.waitForExistence(timeout: 180)); settings.tap()
        let voices = app.buttons["Голоса и образцы"]
        for _ in 0..<4 { if voices.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(voices.waitForExistence(timeout: 10)); voices.tap()
        let coverage = app.staticTexts["voices.coverage"]
        XCTAssertTrue(coverage.waitForExistence(timeout: 30))
        expectation(for: NSPredicate(format: "label == %@", "Готово языков: 108 из 108"), evaluatedWith: coverage)
        waitForExpectations(timeout: 360)
        XCTAssertFalse(app.buttons["voices.downloadAll"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "all-108-voice-languages-ready"; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testOmniVoiceAloneAndWithIndex9() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        defer { app.terminate(); app.launchArguments = []; app.launchEnvironment = [:]; app.launch() }
        for warm in [false, true] {
            app.terminate()
            app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-automaticModelLoad", warm ? "YES" : "NO", "-translationSource", warm ? "ru" : "ms", "-translationTarget", warm ? "ms" : "en", "-automaticLanguage", "NO", "-selectedTranslationModel", "index-translate-9b-q4km", "-memorySaving", "NO", "-automaticSpeechText", warm ? "YES" : "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
            app.launchEnvironment = ["OT_TTS_MEMORY_TRACE": "1", "OT_MT_MEMORY_TRACE": "1"]
            app.launch()
            XCTAssertTrue(app.segmentedControls.buttons["Текст"].waitForExistence(timeout: 180))
            app.segmentedControls.buttons["Текст"].tap()
            let editor = app.textViews["Текст оригинала"]
            XCTAssertTrue(editor.waitForExistence(timeout: 30)); editor.tap()
            editor.typeText(warm ? "Доброе утро. Спасибо за вашу помощь." : "Selamat pagi! Terima kasih atas bantuan anda.")
            if app.buttons["Скрыть клавиатуру"].exists { app.buttons["Скрыть клавиатуру"].tap() }
            if warm {
                let translate = app.buttons["text.translate"]
                expectation(for: NSPredicate(format: "label == %@ AND enabled == true", "Перевести"), evaluatedWith: translate)
                waitForExpectations(timeout: 180)
                translate.tap()
            } else {
                let start = app.buttons["text.source.playback.startStop"]
                expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: start)
                waitForExpectations(timeout: 180); start.tap()
            }
            XCTAssertTrue(app.staticTexts["Озвучиваю…"].waitForExistence(timeout: 90), "OmniVoice must produce playable audio")
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = warm ? "omnivoice-with-index9" : "omnivoice-alone"; shot.lifetime = .keepAlways; add(shot)
            let prefix = warm ? "text.translation.playback" : "text.source.playback"
            let pause = app.buttons[prefix + ".pauseResume"]
            if pause.exists && pause.isHittable {
                pause.tap()
                XCTAssertEqual(pause.label, "Продолжить озвучку")
                pause.tap()
            }
            let stop = app.buttons[prefix + ".startStop"]
            if stop.exists && stop.label == "Остановить озвучку" { stop.tap() }
        }
    }

    @MainActor func testRoundTwoVoicesDownloadAndNativePlayback() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        defer { app.terminate(); app.launchArguments = []; app.launchEnvironment = [:]; app.launch() }
        for (code, name, voice, phrase) in [
            ("fa", "Персидский", "vits-piper-fa_IR-amir-medium", "سلام، حال شما چطور است؟"),
            ("tl", "Тагальский", "mms-tts-tgl-onnx", "Kumusta! Magandang umaga."),
            ("hy", "Армянский", "piper-hy_AM-gor-medium", "Բարև ձեզ։ Ինչպե՞ս եք։")
        ] {
            app.terminate()
            app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU", "-automaticModelLoad", "YES", "-translationSource", code, "-translationTarget", "en", "-automaticLanguage", "NO", "-selectedTranslationModel", "index-translate-9b-q4km", "-memorySaving", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
            app.launchEnvironment = ["OT_TTS_MEMORY_TRACE": "1", "OT_MT_MEMORY_TRACE": "1"]
            app.launch()
            let source = app.buttons["language.source"]
            XCTAssertTrue(source.waitForExistence(timeout: 180))
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: source)
            waitForExpectations(timeout: 180)
            source.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 10)); search.tap(); search.typeText(name)
            let status = app.buttons["language.voice." + code]
            XCTAssertTrue(status.waitForExistence(timeout: 10))
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: status)
            waitForExpectations(timeout: 180)
            status.tap()
            let sample = app.buttons["voices.preview." + code + "." + voice]
            XCTAssertTrue(sample.waitForExistence(timeout: 15))
            XCTAssertTrue(app.buttons["Использовать этот голос"].waitForExistence(timeout: 240))
            sample.tap()
            XCTAssertTrue(app.buttons["Остановить образец"].waitForExistence(timeout: 3))
            sample.tap()
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "new-voice-ready-" + code; shot.lifetime = .keepAlways; add(shot)
            app.buttons["language.close"].tap()
            app.segmentedControls.buttons["Текст"].tap()
            let editor = app.textViews["Текст оригинала"]
            XCTAssertTrue(editor.waitForExistence(timeout: 10)); editor.tap(); editor.typeText(phrase)
            if app.buttons["Скрыть клавиатуру"].exists { app.buttons["Скрыть клавиатуру"].tap() }
            let start = app.buttons["text.source.playback.startStop"]
            XCTAssertTrue(start.waitForExistence(timeout: 10))
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: start)
            waitForExpectations(timeout: 60)
            start.tap()
            XCTAssertTrue(app.staticTexts["Озвучиваю…"].waitForExistence(timeout: 60), "Actual native synthesis must reach playback")
            let audio = XCTAttachment(screenshot: app.screenshot()); audio.name = "new-voice-native-playback-" + code; audio.lifetime = .keepAlways; add(audio)
            if start.label == "Остановить озвучку" { start.tap() }
        }
    }

    @MainActor func testSpeechExpansionDownloadAndMemoryAdvice() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(); app.launchArguments = ["-automaticModelLoad", "NO"]; app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 120))
        let source = app.buttons["language.source"].value as? String
        let target = app.buttons["language.target"].value as? String
        app.buttons["language.target"].tap()
        let readyVoice = app.buttons["language.voice.en"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: readyVoice)
        waitForExpectations(timeout: 120)
        let search = app.searchFields.firstMatch; XCTAssertTrue(search.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: search)
        waitForExpectations(timeout: 10)
        search.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 3) { search.tap() }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        search.typeText("Балийский")
        let voice = app.buttons["language.voice.ban"]
        XCTAssertTrue(voice.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: voice)
        waitForExpectations(timeout: 120)
        let before = XCTAttachment(screenshot: app.screenshot()); before.name = "balinese-download-icon"; before.lifetime = .keepAlways; add(before)
        voice.tap()
        let preview = app.buttons["voices.preview.ban.mms-tts-ban-onnx"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15), "Voice icon should navigate to the selected language")
        XCTAssertTrue(preview.isHittable, "Target language should be visible without manual scrolling")
        let downloading = XCTAttachment(screenshot: app.screenshot()); downloading.name = "balinese-voice-download"; downloading.lifetime = .keepAlways; add(downloading)
        // A completed two-file package exposes the selection action. No manual second Download tap.
        XCTAssertTrue(app.buttons["Использовать этот голос"].waitForExistence(timeout: 180))
        preview.tap()
        XCTAssertTrue(app.buttons["Остановить образец"].waitForExistence(timeout: 3))
        preview.tap()
        let ready = XCTAttachment(screenshot: app.screenshot()); ready.name = "balinese-voice-ready"; ready.lifetime = .keepAlways; add(ready)
        // Close the enclosing language sheet; opening voices must not change either language.
        app.buttons["language.close"].tap()
        XCTAssertEqual(app.buttons["language.source"].value as? String, source)
        XCTAssertEqual(app.buttons["language.target"].value as? String, target)
        app.buttons["Модели"].tap()
        for id in ["index-translate-9b-q4km"] {
            let badge = app.descendants(matching: .any)["model.recommended." + id].firstMatch
            for _ in 0..<5 { if badge.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(badge.exists)
        }
        XCTAssertFalse(app.descendants(matching: .any)["model.recommended.qwen35-9b-q4km"].firstMatch.exists)
        let ram = XCTAttachment(screenshot: app.screenshot()); ram.name = "model-ram-recommendations"; ram.lifetime = .keepAlways; add(ram)
        app.buttons["Готово"].tap()
    }

    @MainActor func testExpandedVoicePackageRestoresWithoutRedownload() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(); app.launchArguments = ["-automaticModelLoad", "NO"]; app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 120))
        let source = app.buttons["language.source"].value as? String
        let target = app.buttons["language.target"].value as? String
        app.buttons["language.target"].tap()
        let voice = app.buttons["language.voice.id"]
        XCTAssertTrue(voice.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "value == 'Готов'"), evaluatedWith: voice)
        waitForExpectations(timeout: 120)
        voice.tap()
        let sample = app.buttons["voices.preview.id.sherpa-onnx-supertonic-3-tts-int8-2026-05-11"]
        XCTAssertTrue(sample.waitForExistence(timeout: 10)); XCTAssertTrue(sample.isHittable)
        sample.tap()
        XCTAssertTrue(app.buttons["Остановить образец"].waitForExistence(timeout: 3))
        sample.tap()
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "expanded-supertonic-restored"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["language.close"].tap()
        XCTAssertEqual(app.buttons["language.source"].value as? String, source)
        XCTAssertEqual(app.buttons["language.target"].value as? String, target)
    }

    @MainActor func testSelectedDownloadedModelLoadsAtLaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "YES", "-selectedTranslationModel", "qwen35-9b-q4km", "-memorySaving", "NO"] + ["-showTechnicalInfo", "YES"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        XCTAssertTrue(app.buttons["voice.record"].waitForExistence(timeout: 180), "Downloaded selected model should become ready without pressing Prepare")
        XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
        XCTAssertTrue(app.staticTexts["model.current"].label.contains("Qwen"))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "automatic-model-ready"; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testCachedLanguagePickerNativeSearchFavoriteAndSelection() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-appInterfaceLanguage", "en", "-selectedTranslationModel", "index-translate-9b-q4km",
            "-translationSource", "en", "-translationTarget", "ru", "-automaticLanguage", "NO",
            "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        app.launch(); defer { app.terminate() }
        let target = app.buttons["language.target"]
        XCTAssertTrue(target.waitForExistence(timeout: 60))
        target.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap(); search.typeText("tieng")
        let option = app.buttons["language.option.vi"]
        let star = app.buttons["language.favorite.vi"]
        XCTAssertTrue(option.waitForExistence(timeout: 10), "Accentless search matches the native Vietnamese name")
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        let wasFavorite = (star.value as? String) == "Favorite"
        if !wasFavorite { star.tap() }
        XCTAssertEqual(star.value as? String, "Favorite")
        XCTAssertTrue(search.exists)
        option.tap()
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        XCTAssertEqual(target.value as? String, "vi")
        target.tap()
        XCTAssertTrue(app.buttons["language.option.vi"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["language.favorite.vi"].value as? String, "Favorite")
        if !wasFavorite { app.buttons["language.favorite.vi"].tap() }
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "cached-language-picker"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["language.close"].tap()
        print("IOS_CACHED_LANGUAGE_PICKER_PASS")
    }

    @MainActor func testFavoriteLanguagesPersistAcrossPickersAndRelaunch() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(); app.launchArguments = ["-automaticModelLoad", "NO"]; app.launch()
        XCTAssertTrue(app.buttons["language.target"].waitForExistence(timeout: 120))
        app.buttons["language.target"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText("Indonesian")
        let star = app.buttons["language.favorite.id"]
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        let wasFavorite = star.value as? String == "Избранный"
        if !wasFavorite { star.tap() }
        XCTAssertEqual(star.value as? String, "Избранный")
        XCTAssertTrue(app.searchFields.firstMatch.exists, "Star must not select the language or close the picker")
        endLanguageSearch(app)
        app.buttons["language.close"].tap()
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["language.source"].waitForExistence(timeout: 120))
        app.buttons["language.source"].tap()
        let favorite = app.buttons["language.favorite.id"]
        XCTAssertTrue(favorite.waitForExistence(timeout: 5)); XCTAssertEqual(favorite.value as? String, "Избранный")
        XCTAssertTrue(app.staticTexts["Избранные"].exists)
        XCTAssertTrue(app.buttons["language.option.id"].isHittable, "Favorite should be at the top without scrolling")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "language-favorites"; shot.lifetime = .keepAlways; add(shot)
        if !wasFavorite { favorite.tap() }
        app.buttons["language.close"].tap()
    }

    @MainActor func testLanguageSearchAndNewTextDirection() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "NO"]; app.launch()
        XCTAssertTrue(app.buttons["language.source"].waitForExistence(timeout: 120))
        let savedSource = app.buttons["language.source"].value as? String ?? "ru"
        let savedTarget = app.buttons["language.target"].value as? String ?? "en"
        app.terminate()
        app.launchArguments = ["-automaticModelLoad", "NO", "-selectedTranslationModel", "qwen35-9b-q4km", "-translationSource", "ru", "-translationTarget", "en", "-automaticLanguage", "NO", "-automaticSpeechText", "NO", "-memorySaving", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        app.launch()
        func select(_ side: String, query: String, id: String) {
            let button = app.buttons["language." + side]
            for _ in 0..<6 { if button.isHittable { break }; app.swipeDown() }
            button.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap(); search.typeText(query)
            let option = app.buttons["language.option." + id]
            XCTAssertTrue(option.waitForExistence(timeout: 5)); XCTAssertTrue(option.isEnabled)
            option.tap()
            XCTAssertEqual(app.buttons["language." + side].value as? String, id)
        }
        defer {
            if app.searchFields.firstMatch.exists { endLanguageSearch(app) }
            if app.buttons["language.close"].exists { app.buttons["language.close"].tap() }
            if app.buttons["Отменить"].exists { app.buttons["Отменить"].tap() }
            if app.segmentedControls.buttons["Текст"].exists { app.segmentedControls.buttons["Текст"].tap() }
            select("source", query: savedSource, id: savedSource)
            select("target", query: savedTarget, id: savedTarget)
            app.terminate(); app.launchArguments = []; app.launch()
        }
        XCTAssertTrue(app.buttons["Модели"].waitForExistence(timeout: 120))
        app.buttons["Модели"].tap()
        let selected = app.buttons["model.select.qwen35-9b-q4km"]
        for _ in 0..<6 { if selected.exists { break }; app.swipeUp() }
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: selected)
        waitForExpectations(timeout: 180)
        app.buttons["Готово"].tap()
        app.segmentedControls.buttons["Текст"].tap()
        select("target", query: "Балий", id: "ban")
        XCTAssertTrue(app.staticTexts["Для этого языка пока доступен перевод без озвучки."].exists)
        select("source", query: "Indonesian", id: "id")
        select("target", query: "Русский", id: "ru")
        app.buttons["language.target"].tap()
        let search = app.searchFields.firstMatch
        search.tap(); search.typeText("несуществующийязык")
        XCTAssertTrue(app.staticTexts["Язык не найден"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "language-search-empty"; shot.lifetime = .keepAlways; add(shot)
        endLanguageSearch(app)
        app.buttons["language.close"].tap()
        let editor = app.textViews["Текст оригинала"]
        for _ in 0..<6 { if editor.isHittable { break }; app.swipeUp() }
        editor.tap(); editor.typeText("Di mana apotek terdekat?")
        XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
        let translate = app.buttons["Перевести"]
        XCTAssertTrue(translate.waitForExistence(timeout: 180)); translate.tap()
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["text.copy.target"])
        waitForExpectations(timeout: 90)
        XCTAssertFalse(app.staticTexts["text.translation.text"].label.isEmpty)
        let result = XCTAttachment(string: app.staticTexts["text.translation.text"].label); result.name = "indonesian-russian"; result.lifetime = .keepAlways; add(result)
        let translated = XCTAttachment(screenshot: app.screenshot()); translated.name = "language-indonesian-result"; translated.lifetime = .keepAlways; add(translated)
        // Verify selecting the same language swaps the pair, and the reverse control still works.
        select("source", query: "Русский", id: "ru")
        XCTAssertEqual(app.buttons["language.target"].value as? String, "id")
        app.buttons["Поменять языки местами"].tap()
        XCTAssertEqual(app.buttons["language.source"].value as? String, "id")
        select("source", query: "Балий", id: "ban")
        app.segmentedControls.buttons["Голос"].tap()
        XCTAssertTrue(app.staticTexts["Голосовой ввод этого языка пока недоступен. Используйте текстовый режим."].exists)
        app.segmentedControls.buttons["Текст"].tap()
    }

    /// Same fixtures, A/B/B/A order. MT timing comes from the backend trace, not UI waits.
    @MainActor func testIndexQwenMatchedDeviceBenchmark() throws {
        guard ProcessInfo.processInfo.environment["OFFLINE_RUN_LONG_BENCHMARK"] == "1" else { throw XCTSkip("Long stress tests are opt-in; user requested no more large runs.") }
        try runMatchedBenchmark(includeLong: true)
    }
    @MainActor func testIndexQwenMatchedWarmComparison() throws {
        try runMatchedBenchmark(includeLong: false)
    }
    @MainActor private func runMatchedBenchmark(includeLong: Bool) throws {
        continueAfterFailure = false
        executionTimeAllowance = 2400
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        defer { app.terminate(); app.launchArguments = []; app.launchEnvironment = [:]; app.launch() }
        let fixtures = [
            "Где находится ближайшая аптека?",
            "Где находится ближайшая аптека?",
            "Не отменяйте бронь. Измените дату приезда с 15 на 16 октября. Завтрак включён, а ужин оплачивается отдельно.",
            "Здравствуйте. Мы забронировали номер на две ночи и уже оплатили проживание. В номере не работает кондиционер, а из окна слышен сильный шум. Можно переселить нас в тихий номер за ту же цену? Если свободных номеров нет, пожалуйста, пришлите мастера сегодня, а не завтра."
        ]
        let longFixtures = [
            """
            Здравствуйте. Я пишу, чтобы подробно описать нашу поездку и уточнить условия бронирования. Мы приезжаем 15 октября вечером и уезжаем 22 октября утром. С нами будут двое взрослых и ребёнок семи лет. Нам нужен один тихий номер с двумя отдельными кроватями и дополнительным спальным местом. Номер для курящих нам не подходит. Пожалуйста, не отменяйте существующую бронь: сначала сообщите, какие изменения возможны и сколько они будут стоить.

            Наш самолёт должен приземлиться в 19:40, но задержка рейса может составить до двух часов. На паспортный контроль и получение багажа мы закладываем ещё девяносто минут. Поэтому в гостиницу мы, возможно, приедем после полуночи. Подтвердите, что позднее заселение разрешено и стойка регистрации будет работать. Если нужен специальный код для входа, пришлите его заранее вместе с адресом и фотографией главного входа. У нас не всегда будет доступ к интернету.

            Предоплата за проживание уже внесена: с карты списали 18 500 рублей. В подтверждении написано, что оставшаяся сумма составляет 7 200 рублей, однако в последнем письме указаны 8 700 рублей. Объясните, пожалуйста, откуда появилась разница. Если это туристический сбор, укажите его отдельно и уточните, берут ли его с детей. Я не согласен на дополнительные услуги без предварительного обсуждения. Чек и подтверждение оплаты у меня сохранены.

            У ребёнка аллергия на арахис и кешью. Это не просто предпочтение в еде: даже небольшое количество орехов может вызвать реакцию. Нас интересует не только состав блюда, но и возможность перекрёстного загрязнения на кухне. Можно ли приготовить завтрак отдельно и использовать чистую посуду? Если вы не можете этого гарантировать, честно сообщите об этом. Мы выберем другой вариант питания, и это не будет основанием для отмены номера.
            Последний пункт: сохраните код проверки ZX-2048.
            """,
            """
            Здравствуйте. Я пишу, чтобы подробно описать нашу поездку и уточнить условия бронирования. Мы приезжаем 15 октября вечером и уезжаем 22 октября утром. С нами будут двое взрослых и ребёнок семи лет. Нам нужен один тихий номер с двумя отдельными кроватями и дополнительным спальным местом. Номер для курящих нам не подходит. Пожалуйста, не отменяйте существующую бронь: сначала сообщите, какие изменения возможны и сколько они будут стоить.

            Наш самолёт должен приземлиться в 19:40, но задержка рейса может составить до двух часов. На паспортный контроль и получение багажа мы закладываем ещё девяносто минут. Поэтому в гостиницу мы, возможно, приедем после полуночи. Подтвердите, что позднее заселение разрешено и стойка регистрации будет работать. Если нужен специальный код для входа, пришлите его заранее вместе с адресом и фотографией главного входа. У нас не всегда будет доступ к интернету.

            Предоплата за проживание уже внесена: с карты списали 18 500 рублей. В подтверждении написано, что оставшаяся сумма составляет 7 200 рублей, однако в последнем письме указаны 8 700 рублей. Объясните, пожалуйста, откуда появилась разница. Если это туристический сбор, укажите его отдельно и уточните, берут ли его с детей. Я не согласен на дополнительные услуги без предварительного обсуждения. Чек и подтверждение оплаты у меня сохранены.

            У ребёнка аллергия на арахис и кешью. Это не просто предпочтение в еде: даже небольшое количество орехов может вызвать реакцию. Нас интересует не только состав блюда, но и возможность перекрёстного загрязнения на кухне. Можно ли приготовить завтрак отдельно и использовать чистую посуду? Если вы не можете этого гарантировать, честно сообщите об этом. Мы выберем другой вариант питания, и это не будет основанием для отмены номера.

            В стоимость нашего тарифа включён завтрак, но не включены обед и ужин. Мы хотели бы узнать, во сколько открывается ресторан и можно ли взять завтрак с собой в день ранней экскурсии. Экскурсия начинается в 06:30, а автобус забирает нас в 05:50. Нам подойдёт простой набор: вода, хлеб, сыр и фрукты без орехов. Не добавляйте сладкие батончики, состав которых неизвестен. Если такая услуга платная, сначала назовите цену за каждого человека.

            В описании гостиницы говорится, что трансфер из аэропорта бесплатный, но только при бронировании от семи ночей. У нас именно семь ночей, поэтому прошу подтвердить, что это условие действует. В машине необходимо детское кресло, подходящее для ребёнка ростом 125 сантиметров. Обычный ремень без дополнительного удерживающего устройства нас не устраивает. У водителя должна быть табличка с фамилией Иванов. Пожалуйста, сообщите точное место встречи после выхода из зоны прилёта.

            Если трансфер опоздает, мы подождём не больше тридцати минут, после чего возьмём официальное такси. Можно ли будет компенсировать его стоимость, если задержка произошла по вашей вине? Я понимаю, что дорожные пробки предсказать трудно, поэтому заранее прошу дать номер диспетчера. Мы не будем садиться в машину человека, который не сможет назвать номер нашего бронирования. Все расчёты за дорогу должны быть понятными до начала поездки.

            Нам важна тишина ночью, поэтому номер рядом с лифтом, баром или техническим помещением не подойдёт. Вид на море приятен, но не является обязательным. Гораздо важнее исправный кондиционер, горячая вода и возможность плотно закрыть окно. Если на территории сейчас идёт ремонт, укажите часы шумных работ. Мы готовы рассмотреть другой корпус за ту же цену. Доплачивать за устранение недостатков, о которых заранее не сообщалось, мы не планируем.

            На второй день поездки мы собираемся арендовать автомобиль. Нужна машина с автоматической коробкой передач, страховкой и понятным размером залога. Объясните разницу между полной страховкой и базовым покрытием: какие повреждения оплачиваются отдельно и есть ли франшиза? Особенно интересуют колёса, стёкла и днище. При получении машины мы хотим вместе с сотрудником осмотреть кузов и записать все старые царапины в акт, чтобы потом не возникло спора.

            Водительское удостоверение и международное разрешение у нас есть. Мы не хотим оставлять оригинал паспорта в качестве залога. Можно предъявить его для проверки и предоставить копию, но документ должен остаться у владельца. Оплата возможна картой или наличными после подписания договора. Если карточный платёж требует комиссии, её нужно указать заранее. Пожалуйста, не меняйте валюту платежа без нашего согласия и выдайте документ с окончательной суммой.

            На экскурсию к водопаду мы хотели бы поехать 18 октября. Подскажите, насколько сложна тропа, есть ли опасные участки и можно ли пройти её с ребёнком. Мы не уверены, что готовы к длительному подъёму по скользким камням. Если в день экскурсии будет сильный дождь, предпочтём перенос или возврат денег. Обычный небольшой дождь нас не пугает. Решение должно зависеть от безопасности маршрута, а не только от желания организатора сохранить расписание.

            Нас интересует также поездка на лодке, но только при спокойном море. У каждого пассажира должен быть исправный спасательный жилет подходящего размера. Ребёнку нельзя выдавать взрослый жилет, который соскальзывает через голову. Мы готовы отказаться от поездки, если капитан считает условия опасными. Перед выходом уточните время возвращения, наличие питьевой воды и возможность укрыться от солнца. Стоимость снаряжения должна входить в согласованную цену.

            Во время прогулки мы потеряли небольшой синий рюкзак. Внутри были зарядное устройство, детская кофта и блокнот, но не было паспорта и банковских карт. Последний раз рюкзак видели в кафе возле северного входа в парк около 16:20. Если кто-нибудь его нашёл, попросите оставить вещь у администратора. Мы можем подробно описать содержимое и показать фотографию рюкзака. Вознаграждение за возврат возможно, однако переводить деньги неизвестному человеку заранее мы не будем.

            В ресторане вчера возникла ошибка в счёте. Мы заказали два супа по 180, одно основное блюдо за 320 и три бутылки воды по 40. Общая сумма без сбора должна составлять 800. В счёте указано 980, причём отдельная строка обслуживания отсутствует. Пожалуйста, проверьте позиции: возможно, нам добавили чужой заказ. Мы не отказываемся платить за то, что действительно получили, но хотим сначала разобраться в расчёте и получить исправленный чек.

            Если во время поездки понадобится медицинская помощь, подскажите ближайшую клинику, где принимают иностранцев. У нас есть туристическая страховка, и перед обращением мы должны связаться с сервисной компанией. При неотложной ситуации ожидать ответа страховой не будем. Нужны адрес, телефон и примерное время в пути от гостиницы. Мы не просим персонал ставить диагноз или назначать лекарства: требуется только помощь с организацией обращения к специалисту.

            В день отъезда нам нужно освободить номер до 11:00, а самолёт вылетает только в 20:15. Можно ли оставить чемоданы в закрытой комнате хранения и забрать их около 16:30? Нам также пригодится место, где можно переодеться перед дорогой. Если поздний выезд доступен за дополнительную плату, укажите точную стоимость и время, до которого разрешено пользоваться номером. Не продлевайте проживание автоматически: окончательное решение мы сообщим накануне.

            Пожалуйста, ответьте на вопросы по пунктам и не заменяйте конкретные условия общей рекламой гостиницы. Если какая-то услуга пока не подтверждена, так и напишите. Нас устроит честный ответ с вариантами решения. Особенно важно сохранить даты, суммы, количество гостей и сведения об аллергии без изменений. Спасибо за помощь в подготовке поездки. Мы рассчитываем заранее договориться о деталях, чтобы на месте спокойно отдыхать и не тратить время на выяснение недоразумений.
            Последний пункт: сохраните код проверки ZX-8192.
            """
        ]
        let order = ["index-translate-9b-q4km", "qwen35-9b-q4km", "qwen35-9b-q4km", "index-translate-9b-q4km"] + (includeLong ? ["index-translate-9b-q4km", "qwen35-9b-q4km"] : [])
        for (block, id) in order.enumerated() {
            app.terminate()
            app.launchEnvironment = ["OT_MT_MEMORY_TRACE": "1"]
            app.launchArguments = ["-automaticModelLoad", "NO", "-selectedTranslationModel", id, "-translationSource", "ru", "-translationTarget", "en", "-automaticLanguage", "NO", "-automaticSpeechText", "NO", "-memorySaving", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
            app.launch()
            XCTAssertTrue(app.buttons["Модели"].waitForExistence(timeout: 120))
            app.buttons["Модели"].tap()
            let selected = app.buttons["model.select." + id]
            for _ in 0..<6 { if selected.exists { break }; app.swipeUp() }
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: selected)
            waitForExpectations(timeout: 180) // All package verification/voice preparation has finished.
            XCTAssertEqual(selected.value as? String, "Выбрана")
            app.buttons["Готово"].tap()
            XCTAssertTrue(app.segmentedControls.buttons["Текст"].waitForExistence(timeout: 120))
            app.segmentedControls.buttons["Текст"].tap()
            for (number, fixture) in (block < 4 ? fixtures : longFixtures).enumerated() {
                let clear = app.buttons["text.clear.source"]
                if number > 0 {
                    for _ in 0..<5 { if clear.isHittable { break }; app.swipeDown() }
                    clear.tap()
                }
                let editor = app.textViews["Текст оригинала"]
                for _ in 0..<5 { if editor.isHittable { break }; app.swipeUp() }
                editor.tap(); editor.typeText(fixture)
                XCTAssertEqual(editor.value as? String, fixture)
                XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
                let translate = app.buttons["Перевести"]
                XCTAssertTrue(translate.waitForExistence(timeout: 180))
                expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: translate)
                waitForExpectations(timeout: 180)
                let started = Date().timeIntervalSince1970
                translate.tap()
                expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["text.copy.target"])
                waitForExpectations(timeout: 600)
                let result = app.staticTexts["text.translation.text"]
                XCTAssertFalse(result.label.isEmpty)
                let data = try JSONSerialization.data(withJSONObject: ["block": block, "case": number, "model": id, "source": fixture, "translation": result.label, "startedAt": started, "finishedAt": Date().timeIntervalSince1970, "endMarkerPresent": block < 4 || result.label.contains(number == 0 ? "ZX-2048" : "ZX-8192")], options: [.sortedKeys, .prettyPrinted])
                let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
                attachment.name = "matched-\(block)-\(number)"; attachment.lifetime = .keepAlways; add(attachment)
            }
        }
    }

    @MainActor func testLargeTextProgressAndCancellation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "NO", "-selectedTranslationModel", "index-translate-9b-q4km", "-translationSource", "ru", "-translationTarget", "en", "-automaticLanguage", "NO", "-automaticSpeechText", "NO", "-memorySaving", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        XCTAssertTrue(app.buttons["Модели"].waitForExistence(timeout: 120))
        app.buttons["Модели"].tap()
        let selected = app.buttons["model.select.index-translate-9b-q4km"]
        for _ in 0..<6 { if selected.exists { break }; app.swipeUp() }
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: selected)
        waitForExpectations(timeout: 180)
        app.buttons["Готово"].tap()
        app.segmentedControls.buttons["Текст"].tap()
        let fixture = String(String(repeating: "Здравствуйте. Мы забронировали тихий номер на две ночи. Не отменяйте бронь, только измените дату приезда с 15 на 16 октября. Завтрак включён в стоимость, но ужин оплачивается отдельно. ", count: 6).prefix(1000))
        XCTAssertGreaterThanOrEqual(fixture.count, 1000)
        let editor = app.textViews["Текст оригинала"]
        for _ in 0..<5 { if editor.isHittable { break }; app.swipeUp() }
        editor.tap(); editor.typeText(fixture)
        XCTAssertEqual(editor.value as? String, fixture)
        XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
        let translate = app.buttons["Перевести"]
        XCTAssertTrue(translate.waitForExistence(timeout: 180)); translate.tap()
        let progress = app.descendants(matching: .any).matching(identifier: "translation.progress").firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 15))
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "translation-progress"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["Отменить"].tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: progress)
        waitForExpectations(timeout: 15)
        XCTAssertTrue(translate.waitForExistence(timeout: 30))
        let clear = app.buttons["text.clear.source"]
        for _ in 0..<5 { if clear.isHittable { break }; app.swipeDown() }
        clear.tap(); editor.tap(); editor.typeText("Где находится ближайшая аптека?")
        translate.tap()
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["text.copy.target"])
        waitForExpectations(timeout: 90)
        XCTAssertFalse(progress.exists)
        XCTAssertFalse(app.staticTexts["text.translation.text"].label.isEmpty)
    }

    @MainActor func testModelAdviceDoesNotChangeSelection() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launchArguments = ["-automaticModelLoad", "NO"] + ["-showTechnicalInfo", "YES"]; app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        XCTAssertTrue(app.buttons["Модели"].waitForExistence(timeout: 120))
        let current = app.staticTexts["model.current"].label
        app.buttons["Модели"].tap()
        func reveal(_ element: XCUIElement) {
            for _ in 0..<8 { if element.isHittable { return }; app.swipeUp() }
            XCTAssertTrue(element.isHittable)
        }
        let indexBadge = app.descendants(matching: .any)["model.recommended.index-translate-9b-q4km"].firstMatch
        reveal(indexBadge)
        XCTAssertTrue(indexBadge.exists)
        let qwen = app.buttons["model.info.qwen35-9b-q4km"]
        reveal(qwen)
        XCTAssertFalse(app.descendants(matching: .any)["model.recommended.qwen35-9b-q4km"].firstMatch.exists)
        qwen.tap()
        XCTAssertTrue(app.staticTexts["Заявлено авторами: 201 язык и диалект"].waitForExistence(timeout: 5))
        let detail = XCTAttachment(screenshot: app.screenshot()); detail.name = "model-advice-qwen"; detail.lifetime = .keepAlways; add(detail)
        app.buttons["model.info.close"].tap()
        XCTAssertFalse(app.buttons["model.select.mil-mmt46-12b-v1-q4km"].exists)
        XCTAssertFalse(app.buttons["model.info.mil-mmt46-12b-v1-q4km"].exists)
        let menu = XCTAttachment(screenshot: app.screenshot()); menu.name = "model-advice-list"; menu.lifetime = .keepAlways; add(menu)
        app.buttons["Готово"].tap()
        XCTAssertEqual(app.staticTexts["model.current"].label, current, "Reading advice must not select or unload another model")
    }

    #if targetEnvironment(simulator) && KAT_VOICE_SCROLL_FIXTURE
    @MainActor func testLongVoiceResultReadingScroll() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment["KAT_VOICE_SCROLL_FIXTURE"] = "1"
        app.launchArguments = ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", "en", "-AppleLanguages", "(en)",
            "-automaticModelLoad", "NO", "-translationSource", "en", "-translationTarget", "ru", "-automaticLanguage", "NO",
            "-automaticSpeechVoice", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO",
            "-historyRecordImages", "NO", "-chatGPTTranslationMode", "offline"]
        app.launch()
        let reading = app.scrollViews["voice.reading"].firstMatch
        XCTAssertTrue(reading.waitForExistence(timeout: 90))
        let translated = app.staticTexts["voice.translation.text"]
        XCTAssertTrue(translated.waitForExistence(timeout: 60))
        XCTAssertTrue(translated.label.hasSuffix("TRANSLATION-END"))
        let original = app.buttons["voice.original.disclosure"]
        // Read forward into the original and then backwards into the translation.
        for _ in 0..<12 where !original.isHittable { reading.swipeUp() }
        XCTAssertTrue(original.isHittable)
        let text = app.staticTexts["voice.original.text"]
        if !text.exists { original.tap() }
        XCTAssertTrue(text.exists)
        XCTAssertTrue(text.label.hasSuffix("ORIGINAL-END"))
        for _ in 0..<12 where !app.buttons["voice.copy.target"].isHittable { reading.swipeDown() }
        XCTAssertTrue(app.buttons["voice.copy.target"].isHittable)
        XCTAssertTrue(translated.label.hasSuffix("TRANSLATION-END"))
        print("IOS_LONG_VOICE_READING_SCROLL_PASS")
    }
    #endif

    @MainActor func testVoiceRecordingPauseAndSpeedDrag() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "NO", "-recordingMode", "toggle", "-recordingSilenceSeconds", "1", "-historyRecordText", "NO", "-historyRecordAudio", "NO", "-automaticSpeechVoice", "NO"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        let record = app.buttons["voice.record"]
        XCTAssertFalse(app.buttons["voice.prepare"].exists)
        XCTAssertTrue(record.waitForExistence(timeout: 180))
        record.tap()
        let pause = app.buttons["voice.pauseResume"]
        XCTAssertTrue(pause.waitForExistence(timeout: 15))
        pause.tap(); XCTAssertEqual(pause.label, "Продолжить запись")
        let timer = app.staticTexts["voice.recording.time"]
        let frozen = timer.label
        let delay = expectation(description: "Stay paused longer than silence timeout")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { delay.fulfill() }
        wait(for: [delay], timeout: 5)
        XCTAssertEqual(timer.label, frozen)
        XCTAssertEqual(record.label, "Завершить запись")
        XCTAssertEqual(record.frame.midY, pause.frame.midY, accuracy: 4)
        XCTAssertGreaterThan(pause.frame.minX, record.frame.maxX)
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "recording-paused-bottom-controls"; screenshot.lifetime = .keepAlways; add(screenshot)
        pause.tap(); XCTAssertEqual(pause.label, "Приостановить запись")
        pause.tap(); record.tap()
        expectation(for: NSPredicate(format: "label == %@", "Начать запись"), evaluatedWith: record)
        waitForExpectations(timeout: 120)
        let textTab = app.segmentedControls.buttons["Текст"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: textTab)
        waitForExpectations(timeout: 120)
        textTab.tap()
        let speed = app.buttons["text.source.playback.speed"]
        for _ in 0..<5 { if speed.isHittable { break }; app.swipeUp() }
        XCTAssertEqual(speed.value as? String, "×1")
        let origin = speed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        origin.press(forDuration: 0.6, thenDragTo: origin.withOffset(CGVector(dx: -168, dy: 0)))
        XCTAssertEqual(speed.value as? String, "×2", "All four speeds must be reachable toward the free left side")
        origin.press(forDuration: 0.6, thenDragTo: origin.withOffset(CGVector(dx: 56, dy: 0)))
        XCTAssertEqual(speed.value as? String, "×1,5")
        speed.tap(); XCTAssertEqual(speed.value as? String, "×2")
    }

    @MainActor func testPlaybackSpeedMenuPauseAndRecordingLimit() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO", "-automaticSpeechText", "NO", "-automaticLanguage", "NO"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        XCTAssertTrue(app.buttons["Настройки"].waitForExistence(timeout: 30))
        app.buttons["Настройки"].tap()
        let limit = app.steppers["recording.limit.stepper"]
        XCTAssertTrue(limit.waitForExistence(timeout: 10))
        let limitValue = app.descendants(matching: .any).matching(identifier: "recording.limit.value").firstMatch
        func minutes() -> Int { Int((limitValue.value as? String ?? "").split(separator: " ").first ?? "") ?? 0 }
        let initial = minutes()
        XCTAssertTrue((1...30).contains(initial))
        let changed = initial == 30 ? initial - 1 : initial + 1
        limit.buttons.element(boundBy: initial == 30 ? 0 : 1).tap()
        XCTAssertEqual(minutes(), changed)
        app.buttons["Готово"].tap()
        app.buttons["Настройки"].tap()
        XCTAssertEqual(minutes(), changed)
        for _ in 0..<30 {
            let current = minutes()
            if current == 10 { break }
            limit.buttons.element(boundBy: current > 10 ? 0 : 1).tap()
        }
        XCTAssertEqual(minutes(), 10)
        app.buttons["Готово"].tap()
        app.segmentedControls.buttons["Текст"].tap()
        app.buttons["Выбрать исходный язык"].tap(); app.buttons["Русский"].tap()
        app.buttons["Выбрать язык перевода"].tap(); app.buttons["Английский"].tap()
        let action = app.buttons["text.translate"]
        expectation(for: NSPredicate(format: "label == %@", "Перевести"), evaluatedWith: action)
        waitForExpectations(timeout: 180)
        XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
        expectation(for: NSPredicate(format: "label == %@", "Перевести"), evaluatedWith: action)
        waitForExpectations(timeout: 180)
        func reveal(_ element: XCUIElement) {
            for _ in 0..<5 { if element.isHittable { return }; app.swipeUp() }
            XCTAssertTrue(element.isHittable)
        }
        let speed = app.buttons["text.source.playback.speed"]
        reveal(speed)
        XCTAssertEqual(speed.value as? String, "×1")
        for value in ["×1,25", "×1,5", "×2", "×1"] {
            speed.tap(); XCTAssertEqual(speed.value as? String, value)
        }
        speed.press(forDuration: 0.7)
        let first = app.buttons["text.source.playback.speed.option.1.0"]
        let fast = app.buttons["text.source.playback.speed.option.1.5"]
        XCTAssertTrue(fast.waitForExistence(timeout: 5))
        XCTAssertEqual(speed.value as? String, "×1", "Holding must not also advance the speed")
        XCTAssertEqual(first.frame.midY, fast.frame.midY, accuracy: 2)
        XCTAssertGreaterThan(first.frame.minX, fast.frame.minX, "Faster options must appear to the left")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "horizontal-speed-menu"; shot.lifetime = .keepAlways; add(shot)
        fast.tap(); XCTAssertEqual(speed.value as? String, "×1,5")
        let editor = app.textViews["Текст оригинала"]
        reveal(editor); editor.tap()
        editor.typeText(String(repeating: "Здравствуйте. Мы хотели бы заказать ужин и узнать, во сколько завтра открывается ресторан. ", count: 5))
        app.buttons["Скрыть клавиатуру"].tap()
        if !speed.isHittable { app.swipeDown() }; reveal(speed)
        let startStop = app.buttons["text.source.playback.startStop"]
        startStop.tap()
        let pause = app.buttons["text.source.playback.pauseResume"]
        XCTAssertTrue(pause.waitForExistence(timeout: 30))
        pause.tap(); XCTAssertEqual(pause.label, "Продолжить озвучку")
        speed.tap(); XCTAssertEqual(speed.value as? String, "×2")
        let paused = XCTAttachment(screenshot: app.screenshot()); paused.name = "paused-playback"; paused.lifetime = .keepAlways; add(paused)
        pause.tap(); XCTAssertEqual(pause.label, "Приостановить озвучку")
        pause.tap(); startStop.tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: pause)
        waitForExpectations(timeout: 15)
        XCTAssertEqual(startStop.label, "Озвучить оригинал")
        app.buttons["text.clear.source"].tap()
    }

    @MainActor func testRepeatedCopyReplacesClipboardAgain() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO", "-automaticSpeechText", "NO", "-automaticLanguage", "NO"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        XCTAssertTrue(app.segmentedControls.buttons["Текст"].waitForExistence(timeout: 30))
        app.segmentedControls.buttons["Текст"].tap()
        app.buttons["Выбрать исходный язык"].tap(); app.buttons["Русский"].tap()
        app.buttons["Выбрать язык перевода"].tap(); app.buttons["Английский"].tap()
        let action = app.buttons["text.translate"]
        expectation(for: NSPredicate(format: "label == %@", "Перевести"), evaluatedWith: action)
        waitForExpectations(timeout: 180)
        XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
        expectation(for: NSPredicate(format: "label == %@", "Перевести"), evaluatedWith: action)
        waitForExpectations(timeout: 180)
        func reveal(_ element: XCUIElement) {
            for _ in 0..<5 { if element.isHittable { return }; app.swipeUp() }
            XCTAssertTrue(element.isHittable)
        }
        let editor = app.textViews["Текст оригинала"]
        reveal(editor); editor.tap(); editor.typeText("Где находится вокзал?")
        action.tap()
        let target = app.buttons["text.copy.target"], source = app.buttons["text.copy.source"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: target)
        waitForExpectations(timeout: 120)
        let translated = app.staticTexts["text.translation.text"].label
        XCTAssertFalse(translated.isEmpty)
        reveal(target); target.tap()
        // The other field changes the clipboard; tapping the same target again must restore it.
        if !source.isHittable { app.swipeDown() }; reveal(source); source.tap()
        reveal(target); target.tap(); XCTAssertTrue(target.isEnabled)
        app.buttons["text.clear.target"].tap()
        if !editor.isHittable { app.swipeDown() }; reveal(editor)
        editor.tap(); editor.press(forDuration: 1.2)
        let paste = app.menuItems.matching(NSPredicate(format: "label == 'Paste' OR label == 'Вставить'")).firstMatch
        XCTAssertTrue(paste.waitForExistence(timeout: 5)); paste.tap()
        XCTAssertEqual(editor.value as? String, translated)
        app.buttons["Скрыть клавиатуру"].tap()
        app.buttons["text.clear.source"].tap()
    }

    @MainActor func testTransferredCandidateModelsAreInstalled() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["Модели"].waitForExistence(timeout: 30))
        app.buttons["Модели"].tap()
        let index = app.buttons["model.select.index-translate-9b-q4km"]
        for _ in 0..<5 { if index.exists && index.isHittable { break }; app.swipeUp() }
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: index)
        waitForExpectations(timeout: 180)
        index.tap()
        expectation(for: NSPredicate(format: "value == %@", "Выбрана"), evaluatedWith: index)
        waitForExpectations(timeout: 15)
        for id in ["qwen35-9b-q4km", "mil-mmt46-4b-v1-q4km"] {
            let installed = app.descendants(matching: .any).matching(identifier: "model.installed." + id).firstMatch
            for _ in 0..<16 { if installed.exists && installed.isHittable { break }; app.swipeUp() }
            XCTAssertTrue(installed.exists)
            XCTAssertFalse(app.buttons["model.download." + id].exists)
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "installed-" + id; shot.lifetime = .keepAlways; add(shot)
        }
        app.buttons["Готово"].tap()
        app.terminate(); app.launch()
        let current = app.staticTexts["model.current"]
        XCTAssertTrue(current.waitForExistence(timeout: 30))
        XCTAssertTrue(current.label.contains("Index-Translate 9B"))
    }

    @MainActor func testTranslationModelSelectionPersistsWithoutLoadingWeights() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Модели"].waitForExistence(timeout: 120))
        app.buttons["Модели"].tap()
        let selected = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'model.select.' AND value == 'Выбрана'")).firstMatch
        XCTAssertTrue(selected.waitForExistence(timeout: 30))
        let originalID = selected.identifier
        func reveal(_ element: XCUIElement, upward: Bool = true) {
            for _ in 0..<14 {
                if element.exists && element.isHittable { return }
                if upward { app.swipeUp() } else { app.swipeDown() }
            }
            XCTAssertTrue(element.isHittable)
        }
        defer {
            app.terminate(); app.launch()
            if app.buttons["Модели"].waitForExistence(timeout: 30) {
                app.buttons["Модели"].tap()
                let original = app.buttons[originalID]
                reveal(original)
                expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: original)
                waitForExpectations(timeout: 180)
                original.tap()
                expectation(for: NSPredicate(format: "value == %@", "Выбрана"), evaluatedWith: original)
                waitForExpectations(timeout: 15)
                app.buttons["Готово"].tap()
            }
        }
        for id in ["qwen35-9b-q4km", "mil-mmt46-4b-v1-q4km"] {
            let choice = app.buttons["model.select." + id]
            reveal(choice)
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: choice)
            waitForExpectations(timeout: 30)
            choice.tap()
            expectation(for: NSPredicate(format: "value == %@", "Выбрана"), evaluatedWith: choice)
            waitForExpectations(timeout: 15)
            let package = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", ["model.download." + id, "model.installed." + id])).firstMatch
            reveal(package)
            XCTAssertTrue(package.exists, "Each candidate needs its own downloadable or already installed package")
            app.buttons["Готово"].tap()
            app.terminate(); app.launch()
            XCTAssertTrue(app.buttons["Модели"].waitForExistence(timeout: 30))
            app.buttons["Модели"].tap()
            reveal(choice)
            XCTAssertEqual(choice.value as? String, "Выбрана")
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "candidate-" + id; shot.lifetime = .keepAlways; add(shot)
        }
    }

    @MainActor func testIndex9ShortProbeAndSwitchBack() throws {
        try runIndex9Probe(full: false)
    }

    @MainActor func testIndex9OnDeviceAndSwitchBackWithoutDeletingModels() throws {
        try runIndex9Probe(full: true)
    }

    @MainActor func testIndex9WarmTranslationsWithSpeech() throws {
        try runIndex9Probe(full: false, warm: true)
    }

    @MainActor private func runIndex9Probe(full: Bool, warm: Bool = false) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["OT_MT_MEMORY_TRACE"] = "1"
        app.launchArguments = ["-automaticModelLoad", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO", "-automaticSpeechText", warm ? "YES" : "NO", "-memorySaving", "NO"] + ["-showTechnicalInfo", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Модели"].waitForExistence(timeout: 120))
        app.buttons["Модели"].tap()
        let index = app.buttons["model.select.index-translate-9b-q4km"]
        for _ in 0..<4 { if index.isHittable { break }; app.swipeUp() }
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: index)
        waitForExpectations(timeout: 120)
        index.tap()
        expectation(for: NSPredicate(format: "value == %@", "Выбрана"), evaluatedWith: index)
        waitForExpectations(timeout: 10)
        app.buttons["Готово"].tap()
        app.terminate(); app.launch()
        XCTAssertTrue(app.staticTexts["model.current"].waitForExistence(timeout: 120))
        XCTAssertTrue(app.staticTexts["model.current"].label.contains("Index-Translate 9B"))
        app.segmentedControls.buttons["Текст"].tap()
        app.buttons["Выбрать исходный язык"].tap(); app.buttons["Русский"].tap()
        let automaticLanguage = app.switches["Автоопределение языка"]
        let restoreAutomatic = warm && automaticLanguage.value as? String == "1"
        if restoreAutomatic { automaticLanguage.tap() }
        let fixtures: [(String, String)] = [
            ("Английский", "У меня аллергия на арахис. В этом блюде есть арахис?"),
            ("Тайский", "Не отменяйте бронь. Измените дату с 15 на 16 октября."),
            ("Испанский", "Мне нужен билет в одну сторону, не туда-обратно."),
            ("Немецкий", "Я потерял паспорт, а не билет."),
            ("Французский", "Я заплатил 500, вы вернули 50. Сдача должна быть 150."),
            ("Турецкий", "У меня аллергия на арахис. В этом блюде есть арахис?"),
            ("Английский", String(repeating: "Здравствуйте. Я забронировал номер на два дня. Не отменяйте бронь, только измените дату приезда с 15 на 16 октября. Завтрак включён в стоимость, но ужин не включён. ", count: 8))
        ]
        let cases = warm ? [fixtures[0], ("Английский", fixtures[1].1)] : full ? fixtures : Array(fixtures.prefix(1))
        for (number, fixture) in cases.enumerated() {
            app.buttons["Выбрать язык перевода"].tap(); app.buttons[fixture.0].tap()
            let editor = app.textViews["Текст оригинала"]
            editor.tap()
            if number > 0 { editor.tap(withNumberOfTaps: 3, numberOfTouches: 1) }
            editor.typeText(fixture.1)
            XCTAssertEqual(editor.value as? String, fixture.1)
            app.swipeDown()
            XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
            let translate = app.buttons["Перевести"]
            XCTAssertTrue(translate.waitForExistence(timeout: 120))
            translate.tap()
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["Скопировать перевод"])
            waitForExpectations(timeout: warm ? 90 : 240)
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: translate)
            waitForExpectations(timeout: 120)
            let text = XCTAttachment(string: app.debugDescription); text.name = "Index9 result \(number) \(fixture.0)"; text.lifetime = .keepAlways; add(text)
        }
        if warm {
            if restoreAutomatic { automaticLanguage.tap() }
            app.terminate(); app.launchEnvironment = [:]; app.launchArguments = []; app.launch()
            XCTAssertTrue(app.staticTexts["model.current"].waitForExistence(timeout: 120))
            XCTAssertTrue(app.staticTexts["model.current"].label.contains("Index-Translate 9B"))
            return
        }
        app.buttons["Модели"].tap()
        let vox = app.buttons["model.select.voxnexus-mt-06b-q4-0"]
        for _ in 0..<4 { if vox.isHittable { break }; app.swipeUp() }
        vox.tap()
        expectation(for: NSPredicate(format: "value == %@", "Выбрана"), evaluatedWith: vox)
        waitForExpectations(timeout: 10)
        app.buttons["Готово"].tap()
        XCTAssertTrue(app.staticTexts["model.current"].label.contains("VoxNexus"))
        app.terminate()
        app.launchEnvironment = [:]; app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.staticTexts["model.current"].waitForExistence(timeout: 120))
        XCTAssertTrue(app.staticTexts["model.current"].label.contains("VoxNexus"))
    }

    @MainActor func testHistoryRecordingSettingsPersistAndClearCanBeCancelled() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.buttons["Настройки"].waitForExistence(timeout: 30))
        app.buttons["Настройки"].tap()
        func reveal(_ element: XCUIElement) {
            for _ in 0..<5 { if element.isHittable { return }; app.swipeUp() }
            XCTAssertTrue(element.isHittable)
        }
        func flip(_ element: XCUIElement) {
            let before = element.value as? String
            // SwiftUI exposes the entire labelled row as a switch; press its actual thumb.
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            expectation(for: NSPredicate(format: "value != %@", before ?? ""), evaluatedWith: element)
            waitForExpectations(timeout: 5)
        }
        let text = app.switches["history.recordText"], audio = app.switches["history.recordAudio"]
        reveal(text); let oldText = text.value as? String; flip(text)
        reveal(audio); let oldAudio = audio.value as? String; flip(audio)
        app.buttons["Готово"].tap(); app.buttons["Настройки"].tap()
        reveal(text); XCTAssertNotEqual(text.value as? String, oldText); flip(text)
        reveal(audio); XCTAssertNotEqual(audio.value as? String, oldAudio); flip(audio)
        let clear = app.buttons["history.clear"]; reveal(clear); clear.tap()
        XCTAssertTrue(app.buttons["Удалить весь текст и аудио"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Clear history confirmation"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["Отмена"].tap() // Never delete the user's history in a device test.
        XCTAssertTrue(clear.exists)
        app.buttons["Готово"].tap()
    }

    // Completion is not a pronunciation assertion: inspect the captured text/audio separately.
    @MainActor func testCaptureRussianThaiGreetingForQualityReview() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.segmentedControls.buttons["Текст"].waitForExistence(timeout: 30))
        app.segmentedControls.buttons["Текст"].tap()
        app.buttons["Выбрать исходный язык"].tap(); app.buttons["Русский"].tap()
        app.buttons["Выбрать язык перевода"].tap(); app.buttons["Тайский"].tap()
        let automaticSpeech = app.switches["Автоматически озвучивать"]
        let wasAutomatic = automaticSpeech.value as? String == "1"
        if !wasAutomatic { automaticSpeech.tap() }
        let editor = app.textViews["Текст оригинала"]
        editor.tap(); editor.typeText("Привет как дела?")
        XCTAssertEqual(editor.value as? String, "Привет как дела?")
        app.swipeDown()
        XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
        XCTAssertTrue(app.buttons["Перевести"].waitForExistence(timeout: 120))
        app.buttons["Перевести"].tap()
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["Скопировать перевод"])
        waitForExpectations(timeout: 120)
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["Выбрать исходный язык"])
        waitForExpectations(timeout: 120)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Actual RU TH greeting result"; shot.lifetime = .keepAlways; add(shot)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "Actual RU TH result hierarchy"; tree.lifetime = .keepAlways; add(tree)
        if !wasAutomatic { automaticSpeech.tap() }
    }

    @MainActor func testTextAutoAndNewVoicePlaybackCanBeStopped() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        app.segmentedControls.buttons["Текст"].tap()
        func choose(_ button: String, _ language: String) {
            app.buttons[button].tap(); app.buttons[language].tap()
        }
        choose("Выбрать исходный язык", "Английский")
        choose("Выбрать язык перевода", "Русский")
        let auto = app.switches["Автоопределение языка"]
        XCTAssertTrue(auto.exists)
        if auto.value as? String != "1" { auto.tap() }
        let editor = app.textViews["Текст оригинала"]
        editor.tap(); editor.typeText("Hello, please tell me where the railway station is. I would like to buy a ticket for tomorrow morning.")
        app.swipeDown()
        XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
        let translate = app.buttons["Перевести"]
        XCTAssertTrue(translate.waitForExistence(timeout: 120)); translate.tap()
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["Скопировать перевод"])
        waitForExpectations(timeout: 120)
        if app.buttons["Остановить озвучку"].exists { app.buttons["Остановить озвучку"].tap() }
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["Выбрать исходный язык"])
        waitForExpectations(timeout: 60)
        let autoShot = XCTAttachment(screenshot: app.screenshot()); autoShot.name = "Automatic text translation"; autoShot.lifetime = .keepAlways; add(autoShot)
        for (language, text) in [
            ("Тайский", "สวัสดี นี่คือเสียงของฉัน รถไฟออกตอนห้าโมง สวัสดี นี่คือเสียงของฉัน รถไฟออกตอนห้าโมง"),
            ("Японский", "こんにちは。これが私の声です。電車は五時に出発します。こんにちは。これが私の声です。電車は五時に出発します。")
        ] {
            app.swipeDown()
            choose("Выбрать исходный язык", language)
            editor.tap()
            // Select the whole one-paragraph fixture; tapping alone may position the cursor at its start.
            editor.tap(withNumberOfTaps: 3, numberOfTouches: 1)
            editor.typeText(text)
            XCTAssertEqual(editor.value as? String, text)
            app.swipeDown()
            let speak = app.buttons["Озвучить оригинал"]
            XCTAssertTrue(speak.isEnabled); speak.tap()
            XCTAssertTrue(app.staticTexts["Озвучиваю…"].waitForExistence(timeout: 90), language)
            let stop = app.buttons["Остановить озвучку"]
            XCTAssertTrue(stop.isHittable); stop.tap()
            XCTAssertTrue(speak.waitForExistence(timeout: 15))
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: speak)
            waitForExpectations(timeout: 15)
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = language + " speech stopped"; shot.lifetime = .keepAlways; add(shot)
        }
        app.swipeDown()
        choose("Выбрать исходный язык", "Русский"); choose("Выбрать язык перевода", "Английский")
    }

    @MainActor func testTextResultsStayInTextTabAndEitherCrossClearsBothFields() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-automaticModelLoad", "NO", "-historyRecordText", "NO", "-historyRecordAudio", "NO", "-automaticSpeechText", "NO", "-automaticLanguage", "NO"]
        app.launch()
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        XCTAssertTrue(app.segmentedControls.buttons["Текст"].waitForExistence(timeout: 30))
        app.segmentedControls.buttons["Текст"].tap()
        app.buttons["Выбрать исходный язык"].tap(); app.buttons["Русский"].tap()
        app.buttons["Выбрать язык перевода"].tap(); app.buttons["Английский"].tap()
        let action = app.buttons["text.translate"]
        expectation(for: NSPredicate(format: "label == %@", "Перевести"), evaluatedWith: action)
        waitForExpectations(timeout: 180)
        XCTAssertFalse(app.buttons["Подготовить перевод"].exists)
        expectation(for: NSPredicate(format: "label == %@", "Перевести"), evaluatedWith: action)
        waitForExpectations(timeout: 180)
        let editor = app.textViews["Текст оригинала"]
        func reveal(_ element: XCUIElement) {
            for _ in 0..<5 { if element.isHittable { return }; app.swipeUp() }
            XCTAssertTrue(element.isHittable)
        }
        for clearID in ["text.clear.target", "text.clear.source"] {
            editor.tap(); editor.typeText("Где находится вокзал?")
            XCTAssertTrue(app.keyboards.firstMatch.exists)
            XCTAssertTrue(action.isHittable)
            XCTAssertLessThanOrEqual(action.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
            action.tap()
            let copy = app.buttons["Скопировать перевод"]
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: copy)
            waitForExpectations(timeout: 120)
            app.segmentedControls.buttons["Голос"].tap()
            XCTAssertFalse(app.staticTexts["voice.translation.text"].exists)
            XCTAssertFalse(app.buttons["Скопировать перевод"].exists)
            app.segmentedControls.buttons["Текст"].tap()
            XCTAssertEqual(editor.value as? String, "Где находится вокзал?")
            XCTAssertTrue(copy.isEnabled)
            let clear = app.buttons[clearID]; reveal(clear); clear.tap()
            XCTAssertTrue(editor.exists)
            XCTAssertEqual(editor.value as? String ?? "", "")
            XCTAssertFalse(copy.isEnabled)
            XCTAssertFalse(app.buttons["Скопировать оригинал"].isEnabled)
            XCTAssertFalse(action.isEnabled)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "Both fields cleared via \(clearID)"; shot.lifetime = .keepAlways; add(shot)
            app.swipeDown()
        }
    }

    @MainActor func testDownloadAllLanguageVoices() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); app.launch()
        let settings = app.buttons["Настройки"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30)); settings.tap()
        let voices = app.buttons["Голоса и образцы"]
        if !voices.isHittable { app.swipeUp() }
        XCTAssertTrue(voices.waitForExistence(timeout: 5)); voices.tap()
        let coverage = app.staticTexts["voices.coverage"]
        XCTAssertTrue(coverage.waitForExistence(timeout: 30))
        let button = app.buttons["voices.downloadAll"]
        expectation(for: NSPredicate { _, _ in
            coverage.label.contains("14 из 14") || (button.exists && button.isEnabled)
        }, evaluatedWith: app)
        waitForExpectations(timeout: 120)
        if button.exists && button.isEnabled { button.tap() }
        expectation(for: NSPredicate(format: "label CONTAINS '14 из 14'"), evaluatedWith: coverage)
        waitForExpectations(timeout: 900)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "All voices installed"; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testClearInputAndTranslateButtonAboveKeyboard() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.segmentedControls.buttons["Текст"].waitForExistence(timeout: 30))
        app.segmentedControls.buttons["Текст"].tap()
        let editor = app.textViews["Текст оригинала"]
        editor.tap(); editor.typeText("Where is the station?")
        let keyboard = app.keyboards.firstMatch, translate = app.buttons["text.translate"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertTrue(translate.isHittable)
        XCTAssertLessThanOrEqual(translate.frame.maxY, keyboard.frame.minY + 1)
        let clear = app.buttons["text.clear.source"]
        for _ in 0..<3 { if clear.isHittable { break }; app.swipeDown() }
        XCTAssertTrue(clear.isHittable); clear.tap()
        XCTAssertTrue(editor.exists)
            XCTAssertEqual(editor.value as? String ?? "", "")
        XCTAssertFalse(app.buttons["Скопировать оригинал"].isEnabled)
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = "Clear field and pinned translate action"; shot.lifetime = .keepAlways; add(shot)
    }

    #if targetEnvironment(simulator) && KAT_LOOPBACK_TRANSFER
    @MainActor func testSettingsRecognitionPackage() async throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        let port = try XCTUnwrap(UInt16(env["KAT_TEST_PORT"] ?? ""))
        XCTAssertGreaterThan(port, 1023)
        let route = try XCTUnwrap(UUID(uuidString: env["KAT_TEST_ROUTE_recognition"] ?? ""))
        func signal(_ event: String) async throws {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/\(route.uuidString)/\(event)"))
            var request = URLRequest(url: url, timeoutInterval: 12)
            request.httpMethod = "POST"
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204, event)
        }

        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "ru", "-AppleLanguages", "(en)",
            "-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-automaticSpeechText", "NO", "-automaticSpeechVoice", "NO", "-chatGPTTranslationMode", "offline"]
        for key in ["KAT_TEST_PORT", "KAT_TEST_ROUTE_recognition", "KAT_TEST_GZIP_SIZE", "KAT_TEST_GZIP_HASH"] {
            app.launchEnvironment[key] = try XCTUnwrap(env[key])
        }
        let download = app.buttons["model.download.kat-loopback-asr"]
        let installed = app.descendants(matching: .any)["model.installed.kat-loopback-asr"].firstMatch
        let pause = app.buttons["Пауза"].firstMatch
        let cancel = app.buttons["model.cancel.kat-loopback-asr"]
        let note = app.staticTexts["model.download.stalled"]
        func reveal(_ element: XCUIElement) {
            for _ in 0..<12 {
                if element.exists && element.isHittable && element.frame.midY < app.frame.height * 0.62 { return }
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.79))
                    .press(forDuration: 0.12, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.51)))
            }
            XCTAssertTrue(element.isHittable)
        }
        func recognition(_ target: XCUIElement) {
            let settings = app.buttons["settings.open"]
            XCTAssertTrue(settings.waitForExistence(timeout: 35))
            XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
            XCTAssertTrue(settings.wait(for: \.isEnabled, toEqual: true, timeout: 20))
            settings.tap()
            for id in ["settings.category.models", "settings.category.recognitionModels"] {
                let button = app.buttons[id]
                XCTAssertTrue(button.waitForExistence(timeout: 10))
                if !button.isHittable { reveal(button) }
                button.tap()
            }
            reveal(target)
        }
        func progress(_ percent: Int) -> XCUIElement {
            app.otherElements.matching(NSPredicate(format: "label == 'Загрузка' AND value BEGINSWITH %@",
                                                    String(percent))).firstMatch
        }

        if let pair = env["KAT_TEST_ASR_PAIR"] {
            app.launchEnvironment["KAT_TEST_ASR_PAIR"] = pair
            app.launchArguments += ["-translationSource", "ru", "-translationTarget", "es",
                                    "-recognitionPreference", "tinyASR"]
            let east = "asr-tinyasr-en-ru-uk-v8"
            let latin = "asr-tinyasr-en-es-it-pt-v8"
            let (selected, other) = pair != "manual" ? (east, latin) : (latin, east)
            let start = app.buttons["test.recognition.pair"]
            let resume = app.buttons["model.download." + selected]
            let sibling = app.descendants(matching: .any)["model.installed." + other].firstMatch
            let ready = app.descendants(matching: .any)["model.installed." + selected].firstMatch
            app.launch()
            defer { app.terminate() }
            recognition(start)
            try await signal("begin")
            start.tap()
            XCTAssertTrue(progress(25).waitForExistence(timeout: 25))
            try await signal("both")
            // On large text the sibling row may be outside the lazily rendered list.
            func show(_ element: XCUIElement, above: Bool = false) {
                if above {
                    for _ in 0..<6 {
                        if element.exists && element.isHittable { break }
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.41))
                            .press(forDuration: 0.15, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.72)))
                    }
                } else { reveal(element) }
                XCTAssertTrue(element.isHittable)
            }
            let stop = app.buttons["model.pause." + selected]
            show(stop)
            XCTAssertEqual(stop.label, "Пауза")
            XCTAssertGreaterThanOrEqual(stop.frame.height, 44)
            previewEvidence("81-both-" + pair)
            stop.tap()
            XCTAssertTrue(app.staticTexts["На паузе"].waitForExistence(timeout: 12))
            show(resume)
            XCTAssertEqual(resume.label, "Продолжить скачивание")
            XCTAssertTrue(resume.isEnabled)
            if pair != "manual" { XCTAssertFalse(app.buttons["model.cancel." + selected].exists) }
            previewEvidence("82-paused-" + pair)
            try await signal("paused")
            if pair == "parallel" {
                resume.tap()
                // Installing removes the progress and action rows. The new label can end
                // up above the visible list even though the next package has not moved.
                if !ready.waitForExistence(timeout: 4) { show(ready, above: true) }
                XCTAssertTrue(ready.exists)
                try await signal("resumed")
                previewEvidence("83-resumed-" + pair)
                show(sibling)
                try await signal("restored")
                previewEvidence("85-ready-" + pair)
                return
            }
            show(sibling, above: pair == "manual")
            try await signal("sibling")
            previewEvidence("83-sibling-" + pair)
            app.terminate()
            app.launch()
            recognition(resume)
            XCTAssertTrue(resume.isEnabled)
            XCTAssertEqual(resume.label, "Продолжить скачивание")
            try await signal("reopened")
            previewEvidence("84-reopened-" + pair)
            resume.tap()
            XCTAssertTrue(ready.waitForExistence(timeout: 30))
            try await signal("restored")
            previewEvidence("85-ready-" + pair)
            return
        }

        app.launch()
        defer { app.terminate() }
        recognition(download)
        XCTAssertEqual(download.label, "Скачать")
        previewEvidence("71-initial-group")
        try await signal("begin")
        download.tap()
        XCTAssertTrue(progress(25).waitForExistence(timeout: 30))
        XCTAssertFalse(note.exists)
        previewEvidence("72-quarter-group")
        try await Task.sleep(for: .seconds(32))
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        previewEvidence("73-stalled-group")
        func cancelAndRetry(_ screenshot: String) async throws {
            if !cancel.isHittable { reveal(cancel) }
            XCTAssertEqual(cancel.label, "Отменить скачивание")
            cancel.tap()
            XCTAssertTrue(download.wait(for: \.label, toEqual: "Скачать", timeout: 12))
            XCTAssertTrue(download.isEnabled)
            XCTAssertFalse(cancel.exists)
            XCTAssertFalse(note.exists)
            try await signal("cancelled")
            previewEvidence(screenshot)
            download.tap()
            XCTAssertTrue(progress(25).waitForExistence(timeout: 20))
            XCTAssertFalse(note.exists)
        }
        func pauseTransfer() async throws {
            XCTAssertTrue(pause.isHittable)
            pause.tap()
            XCTAssertTrue(download.wait(for: \.label, toEqual: "Продолжить скачивание", timeout: 12))
            XCTAssertTrue(download.isEnabled)
            XCTAssertTrue(app.staticTexts["На паузе"].exists)
            XCTAssertTrue(progress(25).exists)
            XCTAssertFalse(note.exists)
            try await signal("paused")
        }
        try await cancelAndRetry("73a-cancel-active-group")
        try await pauseTransfer()
        previewEvidence("74-paused-group")
        try await cancelAndRetry("75-cancelled-group")
        try await pauseTransfer()
        download.tap()
        let verifying = app.staticTexts["Проверка целостности…"]
        XCTAssertTrue(verifying.waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(2))
        try await signal("assembling")
        XCTAssertFalse(pause.exists)
        XCTAssertFalse(cancel.exists)
        XCTAssertFalse(progress(100).exists)
        previewEvidence("76-assembling-group")
        try await Task.sleep(for: .seconds(31))
        XCTAssertTrue(verifying.exists)
        XCTAssertFalse(note.exists)
        XCTAssertTrue(installed.waitForExistence(timeout: 22))
        previewEvidence("77-installed-group")
        for (locale, title, action) in [("ru", "Скачано и проверено", "Удалить"),
                                        ("en", "Downloaded and verified", "Delete"),
                                        ("es", "Descargado y verificado", "Eliminar"),
                                        ("tr", "İndirildi ve doğrulandı", "Sil")] {
            app.terminate()
            app.launchArguments[1] = locale
            app.launch()
            recognition(installed)
            XCTAssertTrue(installed.label.contains(title))
            XCTAssertTrue(app.buttons[action].firstMatch.isHittable)
            if locale == "ru" { try await signal("restored") }
            previewEvidence("78-restored-group-\(locale)")
        }
    }

    /// User retries are separate from any reconnect by the background session.
    @MainActor func testSettingsTransferRetry() async throws {
        continueAfterFailure = false
        // Keep the installation and data container across all three transfers.
        let watch = ProcessInfo.processInfo.environment["KAT_TEST_PROGRESS"] == "1"
        for mode in (watch ? ["drop", "pause", "cancel"] : ["drop", "cancel", "pause"]) {
            try await checkSettingsTransfer(mode, watch: watch)
        }
    }

    @MainActor private func checkSettingsTransfer(_ mode: String, watch: Bool) async throws {
        let environment = ProcessInfo.processInfo.environment
        let port = try XCTUnwrap(UInt16(environment["KAT_TEST_PORT"] ?? ""))
        XCTAssertGreaterThan(port, 1023)
        let route = try XCTUnwrap(UUID(uuidString: environment["KAT_TEST_ROUTE_" + mode] ?? ""))
        func signal(_ event: String) async throws {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/\(route.uuidString)/\(event)"))
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.httpMethod = "POST"
            let (_, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204, event)
        }

        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "ru", "-AppleLanguages", "(en)",
            "-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-automaticSpeechText", "NO", "-automaticSpeechVoice", "NO", "-chatGPTTranslationMode", "offline"]
        app.launchEnvironment = ["KAT_TEST_PORT": String(port), "KAT_TEST_ROUTE": route.uuidString,
                                 "KAT_TEST_TRANSFER": mode]
        let id = "kat-loopback-" + mode
        let download = app.buttons["model.download." + id]
        let installed = app.descendants(matching: .any)["model.installed." + id].firstMatch
        let downloads = app.buttons["settings.category.downloads"]
        let back = app.buttons["BackButton"].firstMatch
        let partial = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH '262' AND label CONTAINS 'КБ'")).firstMatch
        let notice = app.staticTexts["model.download.stalled"]
        func enterDownloads() {
            XCTAssertTrue(downloads.waitForExistence(timeout: 10))
            if !downloads.isHittable { app.swipeUp() }
            XCTAssertTrue(downloads.isHittable)
            downloads.tap()
        }
        func openFromHome() {
            let settings = app.buttons["settings.open"]
            XCTAssertTrue(settings.waitForExistence(timeout: 35))
            XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
            XCTAssertTrue(settings.wait(for: \.isEnabled, toEqual: true, timeout: 20))
            settings.tap()
            let models = app.buttons["settings.category.models"]
            XCTAssertTrue(models.waitForExistence(timeout: 10))
            models.tap()
            enterDownloads()
        }

        try await signal("begin")
        if app.state != .notRunning { app.terminate() }
        app.launch()
        defer { app.terminate() }
        openFromHome()
        XCTAssertTrue(download.waitForExistence(timeout: 10))
        XCTAssertEqual(download.label, "Скачать")
        XCTAssertTrue(download.isEnabled && download.isHittable)
        previewEvidence("51-before-" + mode)
        try await signal("start")
        download.tap()
        XCTAssertTrue(partial.waitForExistence(timeout: 35))
        previewEvidence("52-progress-" + mode)
        back.tap()
        enterDownloads()
        XCTAssertTrue(partial.waitForExistence(timeout: 10))
        XCTAssertFalse(installed.exists)
        previewEvidence("53-reopened-" + mode)
        if mode == "drop" {
            try await signal("drop")
        } else {
            if watch && mode == "cancel" {
                try await signal("drop")
                try await Task.sleep(for: .seconds(12))
                XCTAssertFalse(notice.exists)
                previewEvidence("61-early-" + mode)
                try await Task.sleep(for: .seconds(30))
                previewEvidence("62-late-" + mode)
                XCTAssertTrue(notice.exists)
                XCTAssertEqual(notice.label, "Загрузка пока не продвигается.")
                XCTAssertTrue(app.buttons["Пауза"].firstMatch.isHittable)
            }
            if watch && mode == "pause" {
                XCUIDevice.shared.press(.home)
                XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8))
                try await Task.sleep(for: .seconds(34))
                app.activate()
                XCTAssertTrue(partial.waitForExistence(timeout: 10))
                XCTAssertFalse(notice.exists)
                previewEvidence("63-returned-" + mode)
            }
            let button = app.buttons[mode == "cancel" ? "Отменить" : "Пауза"].firstMatch
            XCTAssertTrue(button.isHittable)
            button.tap()
        }
        XCTAssertTrue(download.waitForExistence(timeout: 40))
        XCTAssertTrue(download.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        XCTAssertFalse(installed.exists)
        if mode == "drop" {
            let messages = ["Файл скачан не полностью. Попробуйте скачать модель заново.",
                            "Сервер вернул HTTP 503. Попробуйте позже."]
            let explanation = app.staticTexts.matching(NSPredicate(format: "label IN %@", messages)).firstMatch
            XCTAssertTrue(explanation.waitForExistence(timeout: 5))
        }
        if mode == "pause" {
            XCTAssertTrue(app.staticTexts["На паузе"].waitForExistence(timeout: 5))
            XCTAssertEqual(download.label, "Продолжить скачивание")
            back.tap()
            enterDownloads()
            XCTAssertTrue(app.staticTexts["На паузе"].waitForExistence(timeout: 5))
        } else {
            XCTAssertEqual(download.label, "Скачать")
            XCTAssertFalse(partial.exists)
        }
        if watch && mode == "pause" {
            try await Task.sleep(for: .seconds(33))
            XCTAssertTrue(app.staticTexts["На паузе"].exists)
            XCTAssertFalse(notice.exists)
            previewEvidence("64-paused-" + mode)
        }
        XCTAssertFalse(notice.exists)
        previewEvidence("54-retry-" + mode)
        try await signal("retry")
        download.tap()
        if watch && mode == "drop" {
            for prefix in ["262", "524", "786", "918"] {
                let step = app.staticTexts.matching(NSPredicate(
                    format: "label BEGINSWITH %@ AND label CONTAINS 'КБ'", prefix)).firstMatch
                XCTAssertTrue(step.waitForExistence(timeout: 24))
                XCTAssertFalse(notice.exists)
            }
            previewEvidence("65-steady-" + mode)
            // Hold this healthy connection open. A pause in delivery has no known cause.
            try await Task.sleep(for: .seconds(32))
            XCTAssertTrue(notice.waitForExistence(timeout: 5))
            XCTAssertEqual(notice.label, "Загрузка пока не продвигается.")
            previewEvidence("66-quiet-" + mode)
            try await signal("advance")
            let advanced = app.staticTexts.matching(NSPredicate(
                format: "label BEGINSWITH '983' AND label CONTAINS 'КБ'")).firstMatch
            XCTAssertTrue(advanced.waitForExistence(timeout: 12))
            XCTAssertTrue(notice.waitForNonExistence(timeout: 3))
            XCTAssertTrue(app.buttons["Пауза"].firstMatch.isHittable)
            XCTAssertTrue(app.buttons["Отменить"].firstMatch.isHittable)
            previewEvidence("67-advanced-" + mode)
            try await signal("finish")
        }
        XCTAssertTrue(installed.waitForExistence(timeout: 40))
        XCTAssertFalse(download.exists)
        previewEvidence("55-installed-" + mode)
        app.terminate()
        app.launch()
        openFromHome()
        XCTAssertTrue(installed.waitForExistence(timeout: 12))
        XCTAssertFalse(download.exists)
        previewEvidence("56-restored-" + mode)
        try await signal("restored")
    }
    #endif

    #if targetEnvironment(simulator) && KAT_DOWNLOAD_ACCESS_TEST && KAT_CAMERA_FIXTURE
    /// Only the test build pins the network monitor offline. No real transfer or approval.
    @MainActor private func checkOfflinePackage(installVox: Bool) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "en", "-AppleLanguages", "(en)",
            "-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-translationSource", "ru", "-translationTarget", "en", "-automaticLanguage", "NO",
            "-automaticSpeechText", "NO", "-automaticSpeechVoice", "NO", "-chatGPTTranslationMode", "offline"]
        if !installVox {
            // The local embedded Vox no longer needs network consent. Index is
            // a real missing remote package and still exercises offline refusal.
            app.launchArguments += ["-translationAuto", "NO", "-selectedTranslationModel", "index-translate-9b-q4km"]
        }
        if installVox {
            // Reuse the simulator fixture that installs and verifies the bundled Vox file.
            // Its preview mode also fails immediately if any live camera capture is attempted.
            app.launchEnvironment["KAT_CAMERA_CASE"] = "preview"
        }
        app.launch()
        defer { app.terminate() }
        let settings = app.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
        expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: settings)
        waitForExpectations(timeout: 30)
        let translation = app.buttons["download.translation"]
        let id = installVox ? "download.recognition" : "download.translation"
        let button = app.buttons[id]
        let cancel = app.buttons["download.confirm.cancel"]
        let start = app.buttons["download.confirm.start"]
        let bytes = app.staticTexts["download.confirm.bytes"]
        let cellular = app.switches["download.confirm.cellular"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 12))
        XCTAssertEqual(translation.exists, !installVox)
        XCTAssertFalse(cancel.exists)
        let original = button.label
        for _ in 0..<5 {
            if button.isHittable && button.frame.midY < app.frame.height * 0.8 { break }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.72))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.42))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTAssertTrue(button.isHittable)
        previewEvidence("41-package-action")
        var firstSize: String?
        for attempt in 1...2 {
            button.tap()
            XCTAssertTrue(bytes.waitForExistence(timeout: 10))
            if attempt == 1 { previewEvidence("42-offline") }
            XCTAssertFalse(bytes.label.isEmpty)
            if let firstSize { XCTAssertEqual(firstSize, bytes.label) }
            firstSize = bytes.label
            XCTAssertFalse(start.isEnabled)
            XCTAssertEqual(cellular.value as? String, "0")
            XCTAssertTrue(cancel.isHittable)
            XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
            XCTAssertLessThanOrEqual(start.frame.maxY, cancel.frame.minY)
            if attempt == 1 {
                let initialY = cancel.frame.midY
                let from = bytes.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
                from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -130)),
                           withVelocity: .slow, thenHoldForDuration: 0.15)
                XCTAssertTrue(cancel.isHittable)
                XCTAssertEqual(cancel.frame.midY, initialY, accuracy: 2)
                previewEvidence("44-scrolled")
            }
            cancel.tap()
            XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
            XCTAssertTrue(button.isHittable)
            XCTAssertEqual(button.label, original)
            XCTAssertFalse(app.descendants(matching: .any)[id + ".progress"].exists)
            XCTAssertEqual(translation.exists, !installVox)
            XCTAssertFalse(app.alerts.firstMatch.exists)
        }
        previewEvidence("43-after-cancel")
    }

    /// The local sideload profile contains the full signed Vox file. With the
    /// simulated network offline it must prepare that file without a network prompt.
    @MainActor func testBundledVoxPreparesOfflineWithoutNetworkPrompt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "en", "-AppleLanguages", "(en)",
            "-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-translationSource", "en", "-translationTarget", "ru", "-automaticLanguage", "NO",
            "-translationAuto", "NO", "-selectedTranslationModel", "voxnexus-mt-06b-q4-0",
            "-automaticSpeechText", "NO", "-automaticSpeechVoice", "NO", "-chatGPTTranslationMode", "offline"]
        app.launch()
        defer { app.terminate() }
        let settings=app.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout:30))
        XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout:60))
        let button=app.buttons["download.translation"]
        XCTAssertTrue(button.waitForExistence(timeout:15))
        for _ in 0..<6 where !button.isHittable || button.frame.midY >= app.frame.height*0.8 {
            let from=app.coordinate(withNormalizedOffset:CGVector(dx:0.45,dy:0.72))
            let to=app.coordinate(withNormalizedOffset:CGVector(dx:0.45,dy:0.42))
            from.press(forDuration:0.1,thenDragTo:to,withVelocity:.slow,thenHoldForDuration:0.15)
        }
        XCTAssertTrue(button.isHittable)
        XCTAssertTrue(button.label.contains("Prepare"),button.label)
        let cancel=app.buttons["download.confirm.cancel"]
        XCTAssertFalse(cancel.exists)
        button.tap()
        let started=XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in
            cancel.exists || !button.exists || app.descendants(matching:.any)["download.translation.progress"].exists
        },object:app)
        XCTAssertEqual(XCTWaiter.wait(for:[started],timeout:15),.completed)
        if cancel.exists { previewEvidence("bundled-vox-unexpected-network-prompt") }
        XCTAssertFalse(cancel.exists,"The directly bundled signed file does not require network consent")
        XCTAssertTrue(button.waitForNonExistence(timeout:90))
        XCTAssertFalse(cancel.exists)
        XCTAssertTrue(app.buttons["download.recognition"].waitForExistence(timeout:30))
        print("BUNDLED_VOX_OFFLINE_UI_PASS")
    }

    @MainActor func testOfflineMissingTranslation() {
        checkOfflinePackage(installVox: false)
    }

    @MainActor func testOfflineInstalledTranslation() {
        checkOfflinePackage(installVox: true)
    }

    /// Run after the installed-package case. No installer runs on this launch.
    @MainActor func testTranslateWithPreservedVox() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "en", "-AppleLanguages", "(en)",
            "-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-translationSource", "en", "-translationTarget", "ru", "-automaticLanguage", "NO",
            "-translationAuto", "NO", "-selectedTranslationModel", "voxnexus-mt-06b-q4-0",
            "-historyRecordText", "NO", "-historyRecordAudio", "NO",
            "-automaticSpeechText", "NO", "-automaticSpeechVoice", "NO", "-chatGPTTranslationMode", "offline"]
        app.launch()
        defer { app.terminate() }
        let mode = app.segmentedControls.buttons["Text"]
        XCTAssertTrue(mode.waitForExistence(timeout: 30))
        expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: mode)
        waitForExpectations(timeout: 60)
        mode.tap()
        let editor = app.textViews["Original text"]
        XCTAssertTrue(editor.waitForExistence(timeout: 15))
        editor.tap()
        // Split the repeated keystroke: a busy simulator can drop the second o.
        editor.typeText("Go")
        editor.typeText("od morning")
        let hide = app.buttons["Hide keyboard"]
        if hide.exists && hide.isHittable { hide.tap() }
        XCTAssertEqual(editor.value as? String, "Good morning")
        let translate = app.buttons["text.translate"]
        XCTAssertTrue(translate.isHittable)
        XCTAssertEqual(translate.label, "Translate")
        XCTAssertFalse(app.buttons["download.translation"].exists)
        XCTAssertFalse(app.buttons["text.copy.target"].isEnabled)
        previewEvidence("45-ready")
        translate.tap()
        let result = app.staticTexts["text.translation.text"]
        expectation(for: NSPredicate(format: "exists == true AND label CONTAINS[c] %@", "доброе утро"), evaluatedWith: result)
        waitForExpectations(timeout: 75)
        let copy = app.buttons["text.copy.target"]
        XCTAssertTrue(copy.isEnabled)
        XCTAssertFalse(app.buttons["download.confirm.cancel"].exists)
        previewEvidence("46-translated")
        XCTAssertTrue(copy.isHittable)
        XCTAssertLessThanOrEqual(copy.frame.maxY, translate.frame.minY)
        XCTAssertLessThanOrEqual(result.frame.maxY, translate.frame.minY)
        if app.buttons["translation.access.menu"].exists {
            let speech = app.buttons["text.target.playback.startStop"]
            let share = app.buttons["text.share.target"]
            let clear = app.buttons["text.clear.target"]
            XCTAssertLessThanOrEqual(speech.frame.maxY, copy.frame.minY)
            XCTAssertLessThanOrEqual(copy.frame.maxX, share.frame.minX)
            XCTAssertLessThanOrEqual(share.frame.maxX, clear.frame.minX)
            XCTAssertTrue(share.isHittable)
            XCTAssertTrue(clear.isHittable)
        }
    }
    #endif

    #if targetEnvironment(simulator) && KAT_HISTORY_FIXTURE
    @MainActor private func openSeededHistory() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "ru", "-AppleLanguages", "(ru)",
            "-languageSetupCompleted", "YES", "-automaticModelLoad", "NO", "-automaticSpeechVoice", "NO",
            "-historyRecordText", "YES", "-historyRecordAudio", "YES", "-historyRecordImages", "YES"]
        app.launch()
        let history = app.buttons["toolbar.history"]
        XCTAssertTrue(history.waitForExistence(timeout: 35))
        XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
        expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: history)
        waitForExpectations(timeout: 20)
        history.tap()
        XCTAssertTrue(app.buttons[historyID("expand", 1)].waitForExistence(timeout: 10))
        return app
    }

    private func historyID(_ action: String, _ index: Int) -> String {
        "history." + action + ".00000000-0000-4000-8000-00000000000" + String(index)
    }

    @MainActor private func revealHistory(_ item: XCUIElement, in app: XCUIApplication, up: Bool = false) {
        for _ in 0..<12 {
            // SwiftUI reports partial rows under the sheet toolbar as hittable.
            if item.exists && item.isHittable {
                let y = item.frame.midY / app.frame.height
                if up ? y > 0.25 : y < 0.91 { return }
            }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: up ? 0.44 : 0.78))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: up ? 0.78 : 0.44))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.15)
        }
        XCTFail("Cannot reach history control " + item.identifier)
    }

    @MainActor func testHistoryPreviewAndOriginalCopy() {
        let app = openSeededHistory()
        let first = app.buttons[historyID("expand", 1)]
        let second = app.buttons[historyID("expand", 2)]
        let original = app.staticTexts[historyID("original", 1)]
        let translation = app.staticTexts[historyID("translation", 1)]
        XCTAssertEqual(first.label, "Показать полностью")
        XCTAssertEqual(first.value as? String, "Свёрнуто")
        XCTAssertGreaterThanOrEqual(first.frame.height, 44)
        XCTAssertTrue(original.label.hasSuffix("…"))
        XCTAssertTrue(translation.label.hasSuffix("…"))
        let top = first.frame.minY
        previewEvidence("01-collapsed")
        first.tap()
        XCTAssertEqual(first.label, "Свернуть")
        XCTAssertEqual(first.value as? String, "Развёрнуто")
        XCTAssertEqual(first.frame.minY, top, accuracy: 3)
        XCTAssertTrue(original.label.hasSuffix("ORIGINAL-END"))
        XCTAssertTrue(translation.label.hasSuffix("TRANSLATION-END"))
        previewEvidence("02-expanded")
        revealHistory(second, in: app)
        XCTAssertEqual(second.value as? String, "Свёрнуто")
        second.tap()
        XCTAssertEqual(second.value as? String, "Развёрнуто")
        let lines = app.staticTexts[historyID("original", 2)]
        revealHistory(lines, in: app)
        XCTAssertEqual(lines.label, "Line one\nLine two\nLine three\nLine four")
        revealHistory(first, in: app, up: true)
        XCTAssertEqual(first.value as? String, "Развёрнуто")
        first.tap()
        XCTAssertEqual(first.value as? String, "Свёрнуто")
        revealHistory(second, in: app)
        XCTAssertEqual(second.value as? String, "Развёрнуто")
        second.tap()
        XCTAssertEqual(lines.label, "Line one Line two Line three Line four")
        let short = app.staticTexts[historyID("original", 3)]
        revealHistory(short, in: app)
        XCTAssertEqual(short.label, "Hello")
        XCTAssertFalse(app.buttons[historyID("expand", 3)].exists)
        let last = app.buttons[historyID("expand", 4)]
        revealHistory(last, in: app)
        XCTAssertEqual(last.label, "Показать полностью")
        XCTAssertTrue(app.buttons[historyID("image", 4)].isEnabled)
        XCTAssertTrue(app.buttons[historyID("shareImage", 4)].isEnabled)
        last.tap()
        let lastText = app.staticTexts[historyID("translation", 4)]
        revealHistory(lastText, in: app)
        XCTAssertTrue(lastText.label.hasSuffix("SECOND-END"))
        let delete = app.buttons[historyID("delete", 4)]
        revealHistory(delete, in: app)
        XCTAssertTrue(app.buttons[historyID("playback", 4) + ".startStop"].isEnabled)
        XCTAssertTrue(app.buttons[historyID("shareAudio", 4)].isEnabled)
        previewEvidence("03-attachments")
        let copy = app.buttons[historyID("copyOriginal", 1)]
        revealHistory(copy, in: app, up: true)
        previewEvidence("06-original-copy")
        copy.tap()
        XCTAssertEqual(copy.value as? String, "Скопировано")
    }

    @MainActor func testHistoryAccessibilityAndTranslationCopy() {
        let app = openSeededHistory()
        let toggle = app.buttons[historyID("expand", 1)]
        XCTAssertEqual(toggle.label, "Показать полностью")
        XCTAssertEqual(toggle.value as? String, "Свёрнуто")
        XCTAssertGreaterThan(toggle.frame.height, 80)
        XCTAssertTrue(toggle.isHittable)
        previewEvidence("04-dynamic-type")
        let top = toggle.frame.minY
        toggle.tap()
        XCTAssertEqual(toggle.frame.minY, top, accuracy: 3)
        XCTAssertEqual(toggle.value as? String, "Развёрнуто")
        XCTAssertEqual(toggle.label, "Свернуть")
        toggle.tap()
        XCTAssertEqual(toggle.frame.minY, top, accuracy: 3)
        XCTAssertEqual(toggle.value as? String, "Свёрнуто")
        let copy = app.buttons[historyID("copyTranslation", 1)]
        revealHistory(copy, in: app)
        XCTAssertEqual(copy.label, "Скопировать перевод")
        previewEvidence("05-dynamic-copy")
        copy.tap()
        XCTAssertEqual(copy.value as? String, "Скопировано")
    }
    #endif

    #if targetEnvironment(simulator) && KAT_CAMERA_FIXTURE
    @MainActor func testVoxSpokenClockKeepsOriginalAndCorrectHour() {
        verifySpokenClockUI(sourceLanguage:"ru",targetLanguage:"en",cases:[
            ("Я буду занят до половины третьего.","2:30"),("Том приехал полчетвёртого.","3:30"),
            ("Мне надо быть дома не позднее половины третьего.","2:30"),
            ("Не приходите раньше половины пятого вечера.","16:30")
        ])
    }

    @MainActor func testVoxExplicitEnglishDaypartKeepsOriginal() {
        verifySpokenClockUI(sourceLanguage:"en",targetLanguage:"ru",cases:[
            ("Do not arrive before half past four in the afternoon.","16:30"),
            ("The bus leaves at half past seven in the evening.","19:30")
        ])
    }

    @MainActor private func verifySpokenClockUI(sourceLanguage:String,targetLanguage:String,cases:[(String,String)]) {
        continueAfterFailure = false
        let app=XCUIApplication()
        defer { app.terminate() }
        // The build-only camera fixture installs the signed bundled Vox model;
        // the actual camera is never opened in this text-only check.
        app.launchEnvironment["KAT_CAMERA_CASE"]="denied"
        app.launchArguments=["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
            "-automaticModelLoad","NO","-translationSource",sourceLanguage,"-translationTarget",targetLanguage,"-automaticLanguage","NO",
            "-translationAuto","NO","-twoWayTranslation","NO","-selectedTranslationModel","voxnexus-mt-06b-q4-0",
            "-automaticSpeechText","NO","-automaticSpeechVoice","NO","-historyRecordText","NO","-historyRecordAudio","NO",
            "-historyRecordImages","NO","-chatGPTTranslationMode","offline"]
        app.launch()
        let mode=app.segmentedControls.buttons["Text"]
        XCTAssertTrue(mode.waitForExistence(timeout:90))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:mode)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:90),.completed);mode.tap()
        for (text,expected) in cases {
            let editor=app.textViews["Original text"]
            XCTAssertTrue(editor.waitForExistence(timeout:30))
            if app.buttons["text.clear.source"].exists && app.buttons["text.clear.source"].isHittable { app.buttons["text.clear.source"].tap() }
            editor.tap()
            // Wait for the keyboard and the SwiftUI editor's focus transition before
            // delivering the synthetic input burst (especially after Clear).
            XCTAssertTrue(app.buttons["Hide keyboard"].waitForExistence(timeout:15))
            let first=String(text.prefix(1))
            editor.typeText(first)
            let started=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",first),object:editor)
            XCTAssertEqual(XCTWaiter.wait(for:[started],timeout:15),.completed, "Editor after initial key: \(editor.value ?? "")")
            editor.typeText(String(text.dropFirst()))
            let exact=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",text),object:editor)
            XCTAssertEqual(XCTWaiter.wait(for:[exact],timeout:15),.completed, "Editor after input: \(editor.value ?? "")")
            if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
            app.buttons["text.translate"].tap()
            let result=app.staticTexts["text.translation.text"]
            let translated=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@",expected),object:result)
            XCTAssertEqual(XCTWaiter.wait(for:[translated],timeout:90),.completed)
            XCTAssertEqual(editor.value as? String,text)
            print("IOS_VOX_CLOCK_FLOW expected=\(expected) sourcePreserved=true")
        }
        print("IOS_VOX_CLOCK_PASS")
    }

    @MainActor func testFastOnlineProfileSettings() {
        continueAfterFailure = false
        let app=XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment["KAT_CAMERA_CASE"]="denied"
        app.launchArguments=["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
            "-automaticModelLoad","NO","-translationSource","en","-translationTarget","ru","-automaticLanguage","NO",
            "-translationAuto","NO","-twoWayTranslation","NO","-selectedTranslationModel","voxnexus-mt-06b-q4-0",
            "-automaticSpeechText","NO","-automaticSpeechVoice","NO","-historyRecordText","NO","-historyRecordAudio","NO",
            "-historyRecordImages","NO","-chatGPTTranslationMode","online"]
        app.launch()
        let settings=app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout:90))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:settings)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:90),.completed);settings.tap()
        let plan=app.descendants(matching:.any)["chatgpt.settings"].firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout:20))
        for _ in 0..<4 where !plan.isHittable { app.swipeUp() }
        XCTAssertTrue(plan.isHittable);plan.tap()
        let toggle=app.switches["chatgpt.fastText"]
        XCTAssertTrue(toggle.waitForExistence(timeout:30))
        XCTAssertEqual(toggle.value as? String,"1")
        // SwiftUI exposes the whole labeled row as the switch. Tap the native
        // switch control at its trailing edge, not the row's label midpoint.
        let control=toggle.coordinate(withNormalizedOffset:CGVector(dx:0.9,dy:0.5))
        control.tap()
        let off=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","0"),object:toggle)
        XCTAssertEqual(XCTWaiter.wait(for:[off],timeout:8),.completed)
        app.terminate(); app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout:90))
        XCTAssertEqual(XCTWaiter.wait(for:[XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:settings)],timeout:90),.completed)
        settings.tap()
        XCTAssertTrue(plan.waitForExistence(timeout:20))
        for _ in 0..<4 where !plan.isHittable { app.swipeUp() }
        plan.tap()
        XCTAssertTrue(toggle.waitForExistence(timeout:30))
        XCTAssertEqual(toggle.value as? String,"0")
        toggle.coordinate(withNormalizedOffset:CGVector(dx:0.9,dy:0.5)).tap()
        let on=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","1"),object:toggle)
        XCTAssertEqual(XCTWaiter.wait(for:[on],timeout:8),.completed)
        print("IOS_FAST_TEXT_PROFILE_UI_PASS synthetic settings only, no translation sent")
    }

    @MainActor func testVoxParagraphStructure() {
        continueAfterFailure = false
        let app=XCUIApplication()
        defer { app.terminate() }
        app.launchEnvironment["KAT_CAMERA_CASE"]="denied"
        app.launchArguments=["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
            "-automaticModelLoad","NO","-translationSource","en","-translationTarget","ru","-automaticLanguage","NO",
            "-translationAuto","NO","-twoWayTranslation","NO","-selectedTranslationModel","voxnexus-mt-06b-q4-0",
            "-automaticSpeechText","NO","-automaticSpeechVoice","NO","-historyRecordText","NO","-historyRecordAudio","NO",
            "-historyRecordImages","NO","-chatGPTTranslationMode","offline"]
        app.launch()
        let mode=app.segmentedControls.buttons["Text"]
        XCTAssertTrue(mode.waitForExistence(timeout:90))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:mode)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:90),.completed);mode.tap()
        let text="The library opens at nine.\n\nThe library does not open on Sundays.\nTickets cost 12 dollars."
        let editor=app.textViews["Original text"]
        XCTAssertTrue(editor.waitForExistence(timeout:30))
        editor.tap()
        XCTAssertTrue(app.buttons["Hide keyboard"].waitForExistence(timeout:15))
        editor.typeText("T")
        let started=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@","T"),object:editor)
        XCTAssertEqual(XCTWaiter.wait(for:[started],timeout:15),.completed)
        editor.typeText(String(text.dropFirst()))
        let exact=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",text),object:editor)
        XCTAssertEqual(XCTWaiter.wait(for:[exact],timeout:20),.completed)
        if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
        app.buttons["text.translate"].tap()
        let result=app.staticTexts["text.translation.text"]
        let translated=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@","12"),object:result)
        XCTAssertEqual(XCTWaiter.wait(for:[translated],timeout:90),.completed)
        let lines=result.label.split(omittingEmptySubsequences:false,whereSeparator: \.isNewline).map(String.init)
        XCTAssertEqual(lines.count,4,result.label)
        XCTAssertEqual(lines[1],"")
        XCTAssertTrue(lines[2].localizedCaseInsensitiveContains("не"),result.label)
        XCTAssertTrue(lines[3].contains("12"),result.label)
        XCTAssertEqual(editor.value as? String,text)
        let copiedText = result.label
        let copy = app.buttons["text.copy.target"]
        for _ in 0..<5 { if copy.isHittable { break }; app.swipeUp() }
        XCTAssertTrue(copy.isHittable && copy.isEnabled)
        copy.tap()
        print("IOS_PARAGRAPH_CLIPBOARD_EXPECTED_BASE64 \(Data(copiedText.utf8).base64EncodedString())")
        print("IOS_VOX_PARAGRAPH_PASS 3 paragraphs, original preserved")
    }

    @MainActor func testVoxVietnameseStreetKeepsOriginalAndSpelling() {
        continueAfterFailure = false
        let app=XCUIApplication()
        defer { app.terminate() }
        // The build-only camera fixture installs the signed bundled Vox model;
        // the actual camera is never opened in this text-only check.
        app.launchEnvironment["KAT_CAMERA_CASE"]="denied"
        app.launchArguments=["-languageSetupCompleted","YES","-appInterfaceLanguage","en","-AppleLanguages","(en)",
            "-automaticModelLoad","NO","-translationSource","ru","-translationTarget","vi","-automaticLanguage","NO",
            "-translationAuto","NO","-twoWayTranslation","NO","-selectedTranslationModel","voxnexus-mt-06b-q4-0",
            "-automaticSpeechText","NO","-automaticSpeechVoice","NO","-historyRecordText","NO","-historyRecordAudio","NO",
            "-historyRecordImages","NO","-chatGPTTranslationMode","offline"]
        app.launch()
        let mode=app.segmentedControls.buttons["Text"]
        XCTAssertTrue(mode.waitForExistence(timeout:90))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:mode)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:90),.completed);mode.tap()
        let cases=[("Идите по адресу: улица Hoàng Diệu, дом 45.","Hoàng Diệu"),
                   ("Идите по адресу: улица Trần Hưng Đạo, дом 29.","Trần Hưng Đạo"),
                   ("Аптека находится на улице Hoàng Diệu.","Hoàng Diệu")]
        for (text,expected) in cases {
            let editor=app.textViews["Original text"]
            XCTAssertTrue(editor.waitForExistence(timeout:30))
            if app.buttons["text.clear.source"].exists && app.buttons["text.clear.source"].isHittable { app.buttons["text.clear.source"].tap() }
            editor.tap()
            // Wait for the keyboard and the SwiftUI editor's focus transition before
            // delivering the synthetic input burst (especially after Clear).
            XCTAssertTrue(app.buttons["Hide keyboard"].waitForExistence(timeout:15))
            let first=String(text.prefix(1))
            editor.typeText(first)
            let started=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",first),object:editor)
            XCTAssertEqual(XCTWaiter.wait(for:[started],timeout:15),.completed, "Editor after initial key: \(editor.value ?? "")")
            editor.typeText(String(text.dropFirst()))
            let exact=XCTNSPredicateExpectation(predicate:NSPredicate(format:"value == %@",text),object:editor)
            XCTAssertEqual(XCTWaiter.wait(for:[exact],timeout:15),.completed, "Editor after input: \(editor.value ?? "")")
            if app.buttons["Hide keyboard"].exists { app.buttons["Hide keyboard"].tap() }
            app.buttons["text.translate"].tap()
            let result=app.staticTexts["text.translation.text"]
            let translated=XCTNSPredicateExpectation(predicate:NSPredicate(format:"label CONTAINS %@",expected),object:result)
            XCTAssertEqual(XCTWaiter.wait(for:[translated],timeout:90),.completed)
            XCTAssertEqual(editor.value as? String,text)
            print("IOS_VOX_STREET_FLOW expected=\(expected) sourcePreserved=true")
        }
        print("IOS_VOX_STREET_PASS")
    }

    @MainActor private func cameraFixture(_ mode: String, textHistory: Bool = false, imageHistory: Bool? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "ru", "-AppleLanguages", "(ru)",
            "-languageSetupCompleted", "YES", "-automaticModelLoad", "NO",
            "-translationSource", "en", "-translationTarget", "ru", "-automaticLanguage", "NO",
            "-translationAuto", "NO", "-selectedTranslationModel", "voxnexus-mt-06b-q4-0",
            "-historyRecordText", textHistory ? "YES" : "NO", "-historyRecordAudio", "NO", "-automaticSpeechVoice", "NO"]
        if let imageHistory { app.launchArguments += ["-historyRecordImages", imageHistory ? "YES" : "NO"] }
        app.launchEnvironment["KAT_CAMERA_CASE"] = mode
        app.launch()
        return app
    }

    @MainActor private func verifyMorning(_ app: XCUIApplication) {
        let text = app.buttons["Текст перевода"]
        expectation(for: NSPredicate(format: "exists == true AND enabled == true"), evaluatedWith: text)
        waitForExpectations(timeout: 60)
        text.tap()
        let output = app.staticTexts["camera.translationText"]
        XCTAssertTrue(output.waitForExistence(timeout: 10))
        let result = output.label.lowercased()
        XCTAssertTrue(result.contains("доброе утро"), result)
    }

    @MainActor func testPickScreenshotWithoutCameraOrShortcut() {
        let app = cameraFixture("preview")
        let settings = app.buttons["settings.open"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
        expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: settings)
        waitForExpectations(timeout: 20)
        settings.tap()
        let screen = app.buttons["settings.screenTranslation"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10))
        screen.tap()
        let pick = app.buttons["shortcut.pickScreenshot"]
        XCTAssertTrue(pick.waitForExistence(timeout: 15))
        for _ in 0..<8 where !pick.isHittable { app.swipeUp() }
        XCTAssertTrue(pick.isHittable)
        previewEvidence("01-choose-existing-screenshot")
        pick.tap()
        let photo = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 30))
        let cancel = app.buttons.matching(NSPredicate(format: "label IN %@",
            ["Cancel", "Close", "Отменить", "Отмена", "Закрыть"])).firstMatch
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(photo.waitForNonExistence(timeout: 10))
        XCTAssertTrue(pick.isEnabled)
        pick.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 30))
        photo.tap()
        XCTAssertTrue(app.buttons["camera.close"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["camera.permissionSettings"].exists)
        verifyMorning(app)
        previewEvidence("02-translated-without-camera")
    }

    // Detached simulator only: no physical camera or photo library is used.
    @MainActor func testLargeDynamicCameraAndSharedPhotoControls() throws {
        try checkCameraAndSharedPhotoControls(auditText: true)
    }

    /// The ordinary-size regression checks current layout and actual actions. The
    /// separate maximum-size test performs Apple's text clipping audit. At ordinary
    /// size the same audit may emit predictions for a larger size, not actual clipping.
    @MainActor func testStandardCameraAndSharedPhotoControls() throws {
        try checkCameraAndSharedPhotoControls(auditText: false)
    }

    @MainActor private func checkCameraAndSharedPhotoControls(auditText: Bool) throws {
        continueAfterFailure = true
        XCUIDevice.shared.orientation = .portrait
        let cases = [
            ("en","Camera","Photos","Translated text","Done","Save","Share photo","Recognition settings"),
            ("ru","Камера","Галерея","Текст перевода","Готово","Сохранить","Поделиться снимком","Настройки распознавания"),
            ("es","Cámara","Fotos","Texto traducido","Hecho","Guardar","Compartir foto","Ajustes de reconocimiento"),
            ("tr","Kamera","Fotoğraflar","Çevrilmiş metin","Tamamlandı","Kaydet","Fotoğrafı paylaş","Tanıma ayarları")
        ]
        for (locale,cameraLabel,galleryLabel,textLabel,doneLabel,saveLabel,shareLabel,settingsLabel) in cases {
            for mode in ["denied","screen"] {
                let app=XCUIApplication()
                app.launchArguments=["-appInterfaceLanguage",locale,"-AppleLanguages","(\(locale))",
                    "-languageSetupCompleted","YES","-automaticModelLoad","NO","-translationSource","en","-translationTarget","ru",
                    "-automaticLanguage","NO","-translationAuto","NO","-twoWayTranslation","NO",
                    "-selectedTranslationModel","voxnexus-mt-06b-q4-0","-automaticSpeechVoice","NO","-automaticSpeechText","NO",
                    "-historyRecordText","NO","-historyRecordAudio","NO","-historyRecordImages","NO","-chatGPTTranslationMode","offline"]
                app.launchEnvironment["KAT_CAMERA_CASE"]=mode
                app.launch()
                defer { app.terminate() }
                if mode=="denied" {
                    let camera=app.segmentedControls.buttons[cameraLabel]
                    guard camera.waitForExistence(timeout:60) else { XCTFail("Missing camera mode \(locale)"); continue }
                    let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:camera)
                    guard XCTWaiter.wait(for:[ready],timeout:90) == .completed else { XCTFail("Camera unavailable \(locale)");continue }
                    camera.tap()
                }
                let close=app.buttons["camera.close"]
                guard close.waitForExistence(timeout:60) else { XCTFail("Camera screen missing \(locale) \(mode)");continue }
                let gallery=app.buttons[galleryLabel]
                let critical:[XCUIElement] = mode=="denied" ?
                    [close,gallery,app.buttons["camera.permissionSettings"],app.buttons[settingsLabel]] :
                    [close,gallery,app.buttons[textLabel],app.buttons[saveLabel],app.buttons[shareLabel],app.buttons["camera.readingOrder"]]
                if mode=="screen" {
                    let text=app.buttons[textLabel]
                    let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == true AND enabled == true"),object:text)
                    guard XCTWaiter.wait(for:[ready],timeout:90) == .completed else { XCTFail("Synthetic photo unavailable \(locale)");continue }
                } else {
                    let denied=app.buttons["camera.permissionSettings"]
                    guard denied.waitForExistence(timeout:60) else { XCTFail("Camera denial state not ready \(locale)");continue }
                    let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"exists == true AND enabled == true AND hittable == true"),object:gallery)
                    guard XCTWaiter.wait(for:[ready],timeout:30) == .completed else { XCTFail("Gallery unavailable \(locale)");continue }
                }
                previewEvidence("large-camera-\(locale)-\(mode)")
                if auditText { do { try app.performAccessibilityAudit(for:.textClipped) }
                catch { XCTFail("Initial camera text clipping \(locale) \(mode): \(error)") } }
                let window=app.windows.firstMatch.frame
                let scroll=app.scrollViews["camera.accessibleScroll"]
                func reveal(_ item:XCUIElement) -> Bool {
                    if !scroll.exists { return item.exists && item.isHittable }
                    for _ in 0..<18 {
                        if item.exists && item.isHittable && window.insetBy(dx:-1,dy:-1).contains(item.frame) { return true }
                        let top = item.exists && item.frame.midY < scroll.frame.midY
                        let from=scroll.coordinate(withNormalizedOffset:CGVector(dx:0.93,dy:top ? 0.22 : 0.78))
                        let to=scroll.coordinate(withNormalizedOffset:CGVector(dx:0.93,dy:top ? 0.78 : 0.22))
                        from.press(forDuration:0.08,thenDragTo:to)
                    }
                    return false
                }
                // The scrolling large-text layout allows controls to move fully into
                // view instead of shrinking/truncating them over the preview.
                for (index,item) in critical.enumerated() {
                    guard reveal(item) else { XCTFail("Missing/unreachable control \(locale) \(mode) index \(index)"); continue }
                    XCTAssertTrue(window.insetBy(dx:-1,dy:-1).contains(item.frame),"Outside window \(locale) \(mode) \(item.label) \(item.frame)")
                }
                let language=app.buttons["language.target"]
                XCTAssertTrue(reveal(language))
                previewEvidence("large-camera-languages-\(locale)-\(mode)")
                if auditText { do { try app.performAccessibilityAudit(for:.textClipped) }
                catch { XCTFail("Text clipping \(locale) \(mode): \(error)") } }
                if mode=="screen", reveal(app.buttons[textLabel]) {
                    app.buttons[textLabel].tap()
                    let output=app.staticTexts["camera.translationText"]
                    guard output.waitForExistence(timeout:15) else { XCTFail("Reader output missing \(locale)");continue }
                    XCTAssertTrue(output.label.localizedCaseInsensitiveContains("доброе утро"))
                    XCTAssertTrue(app.buttons["camera.copyTranslation"].isHittable)
                    XCTAssertTrue(app.buttons[doneLabel].isHittable)
                    previewEvidence("large-photo-text-\(locale)")
                    if auditText { do { try app.performAccessibilityAudit(for:.textClipped) }
                    catch { XCTFail("Photo reader clipping \(locale): \(error)") } }
                }
                print("CAMERA_AX_CASE_EXECUTED \(locale) \(mode)")
                app.terminate()
            }
        }
        print("CAMERA_AX_ALL_CASES_EXECUTED")
    }

    @MainActor func testKatScreenWithVox() {
        let app = cameraFixture("screen")
        XCTAssertTrue(app.buttons["camera.close"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.buttons["camera.permissionSettings"].exists)
        let copy = app.buttons["camera.copyResult"]
        XCTAssertTrue(copy.waitForExistence(timeout: 60))
        let ready = expectation(for: NSPredicate(format: "enabled == true AND hittable == true"), evaluatedWith: copy)
        wait(for: [ready], timeout: 10)
        copy.tap()
        XCTAssertEqual(copy.value as? String, "Скопировано")
        previewEvidence("camera-direct-copy")
        let layout = app.buttons["camera.readingOrder"]
        XCTAssertTrue(layout.isEnabled)
        layout.tap()
        let table = app.buttons["Таблица по строкам"]
        XCTAssertTrue(table.waitForExistence(timeout: 10))
        table.tap()
        // A single line is not a table. Keep the text and show fallback.
        XCTAssertTrue(app.staticTexts["Структура не подтверждена. Используется обычный порядок чтения."].waitForExistence(timeout: 15))
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
        verifyMorning(app)
    }

    /// One fresh simulator, one synthetic picture, independent retention choices.
    @MainActor func testCameraHistoryWithoutRenderedImage() {
        continueAfterFailure = false
        for (text, image, expected) in [(true, false, 1), (false, true, 2), (false, false, 2)] {
            let app = cameraFixture("denied", textHistory: text, imageHistory: image)
            let camera = app.segmentedControls.buttons["Камера"]
            XCTAssertTrue(camera.waitForExistence(timeout: 30))
            XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
            let ready = XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:camera)
            XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:30),.completed)
            camera.tap()
            let gallery=app.buttons["Галерея"]
            XCTAssertTrue(gallery.waitForExistence(timeout:60))
            let available=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:gallery)
            XCTAssertEqual(XCTWaiter.wait(for:[available],timeout:30),.completed)
            gallery.tap()
            let photo=app.images.matching(identifier:"PXGGridLayout-Info").firstMatch
            XCTAssertTrue(photo.waitForExistence(timeout:30)); photo.tap()
            verifyMorning(app)
            app.buttons["Готово"].tap()
            app.buttons["camera.close"].tap()
            let history=app.buttons["toolbar.history"]
            XCTAssertTrue(history.waitForExistence(timeout:20)); history.tap()
            let entries=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "history.delete."))
            let count=XCTNSPredicateExpectation(predicate:NSPredicate { _,_ in entries.count == expected },object:nil)
            XCTAssertEqual(XCTWaiter.wait(for:[count],timeout:20),.completed)
            let originals=app.staticTexts.matching(NSPredicate(format:"identifier BEGINSWITH %@", "history.original."))
            XCTAssertEqual(originals.count,1)
            let images=app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "history.image."))
            XCTAssertEqual(images.count,expected - 1)
            print("CAMERA_ARCHIVE_POLICY text=\(text) image=\(image) entries=\(expected) imageRows=\(images.count)")
            app.terminate()
        }
        print("CAMERA_ARCHIVE_POLICY_PASS")
    }

    /// Fresh simulator containing exactly the synthetic kat-dense.png fixture.
    @MainActor func testDensePhotoReadingOrder() {
        let app = cameraFixture("denied", textHistory: false, imageHistory: false)
        let camera=app.segmentedControls.buttons["Камера"]
        XCTAssertTrue(camera.waitForExistence(timeout:30))
        XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout:60))
        let ready=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:camera)
        XCTAssertEqual(XCTWaiter.wait(for:[ready],timeout:30),.completed)
        camera.tap()
        let gallery=app.buttons["Галерея"]
        XCTAssertTrue(gallery.waitForExistence(timeout:60))
        let available=XCTNSPredicateExpectation(predicate:NSPredicate(format:"enabled == true AND hittable == true"),object:gallery)
        XCTAssertEqual(XCTWaiter.wait(for:[available],timeout:30),.completed)
        gallery.tap()
        let photo=app.images.matching(identifier:"PXGGridLayout-Info").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout:30)); photo.tap()
        let text=app.buttons["Текст перевода"]
        expectation(for:NSPredicate(format:"exists == true AND enabled == true"),evaluatedWith:text)
        waitForExpectations(timeout:90)
        text.tap()
        let output=app.staticTexts["camera.translationText"]
        XCTAssertTrue(output.waitForExistence(timeout:10))
        let expected=["Кофе","Чай","Молоко","Вода","Хлеб","Рис","Рис","Кофе","Чай","Хлеб","Молоко","Вода","Кофе","Чай","Молоко","Вода"]
        XCTAssertEqual(output.label.split(whereSeparator: \.isWhitespace).map(String.init),expected)
        let copy=app.buttons["camera.copyTranslation"]
        XCTAssertTrue(copy.isEnabled); copy.tap()
        print("IOS_DENSE_PHOTO_READING_PASS")
    }

    @MainActor func testCameraGalleryWithVox() {
        let app = cameraFixture("denied", imageHistory: false)
        let camera = app.segmentedControls.buttons["Камера"]
        XCTAssertTrue(camera.waitForExistence(timeout: 30))
        // On a fresh install the segmented control can already be in the
        // accessibility tree while model verification still intercepts taps.
        XCTAssertTrue(app.staticTexts["models.preparation"].waitForNonExistence(timeout: 60))
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: camera)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        camera.tap()
        let settings = app.buttons["camera.permissionSettings"]
        let gallery = app.buttons["Галерея"]
        XCTAssertTrue(settings.waitForExistence(timeout: 60))
        settings.tap()
        XCTAssertTrue(XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: 15))
        app.activate()
        XCTAssertTrue(settings.waitForExistence(timeout: 60))
        XCTAssertTrue(gallery.isEnabled)
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        let start = app.buttons["camera.capture"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        XCTAssertTrue(start.isEnabled)
        start.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 60))
        XCTAssertTrue(gallery.isEnabled && gallery.isHittable)
        gallery.tap()
        // The iOS 27.2 picker exposes thumbnails as images after its loading view.
        // The runner adds one synthetic image last on a fresh simulator.
        let morning = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        XCTAssertTrue(morning.waitForExistence(timeout: 30))
        morning.tap()
        verifyMorning(app)
    }
    #endif

    /// Run only with camera access already denied and a prepared translator.
    @MainActor func testCameraPermissionRecovery() throws {
        guard ProcessInfo.processInfo.environment["KAT_CAMERA_DENIED"] == "1" else {
            throw XCTSkip("Requires a dedicated device with camera access denied")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-appInterfaceLanguage", "ru", "-AppleLanguages", "(ru)",
            "-automaticModelLoad", "NO", "-languageSetupCompleted", "YES",
            "-translationSource", "en", "-translationTarget", "ru"]
        app.launch()
        let camera = app.segmentedControls.buttons["Камера"]
        XCTAssertTrue(camera.waitForExistence(timeout: 30))
        camera.tap()
        let settings = app.buttons["camera.permissionSettings"]
        let gallery = app.buttons["Галерея"]
        XCTAssertTrue(settings.waitForExistence(timeout: 60))
        XCTAssertTrue(settings.isHittable && gallery.isEnabled && gallery.isHittable)
        settings.tap()
        XCTAssertTrue(XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: 15))
        app.activate()
        XCTAssertTrue(settings.waitForExistence(timeout: 60))
        XCTAssertTrue(gallery.isEnabled && gallery.isHittable)
        gallery.tap()
        let dismiss = app.buttons.matching(NSPredicate(format: "label IN %@",
            ["Close", "Cancel", "Закрыть", "Отменить", "Отмена"])).firstMatch
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10))
        dismiss.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        XCTAssertTrue(settings.isHittable && gallery.isEnabled)
        app.buttons["camera.close"].tap()
        XCTAssertTrue(camera.waitForExistence(timeout: 10))
    }

    @MainActor func testCameraControlsInBothLandscapeOrientations() throws {
        continueAfterFailure = false
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication(); app.launch()
        XCTAssertTrue(app.segmentedControls.buttons["Камера"].waitForExistence(timeout: 30))
        app.segmentedControls.buttons["Камера"].tap()
        let shutter = app.buttons["camera.capture"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 30))
        expectation(for: NSPredicate(format: "enabled == true AND label == %@", "Снять и перевести"), evaluatedWith: shutter)
        waitForExpectations(timeout: 180)
        for orientation in [UIDeviceOrientation.landscapeLeft, .landscapeRight, .portrait] {
            XCUIDevice.shared.orientation = orientation
            let landscape = orientation != .portrait
            expectation(for: NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return (frame.width > frame.height) == landscape
            }, evaluatedWith: app)
            waitForExpectations(timeout: 10)
            let controls = [shutter, app.buttons["camera.close"], app.buttons["Настройки распознавания"], app.buttons["Выбрать исходный язык"], app.buttons["Выбрать язык перевода"], app.buttons["Галерея"], app.buttons["Увеличение 1 крат"], app.buttons["Увеличение 2 крат"]]
            for control in controls {
                XCTAssertTrue(control.isHittable, control.label)
                XCTAssertTrue(app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1).contains(control.frame), "Outside screen: \(control.label) \(control.frame)")
            }
            for (index, a) in controls.enumerated() {
                for b in controls.dropFirst(index + 1) {
                    XCTAssertFalse(a.frame.insetBy(dx: 2, dy: 2).intersects(b.frame.insetBy(dx: 2, dy: 2)), "Overlapping controls: \(a.label), \(b.label)")
                }
            }
            let hierarchy = XCTAttachment(string: app.debugDescription); hierarchy.name = "Camera geometry \(orientation.rawValue)"; hierarchy.lifetime = .keepAlways; add(hierarchy)
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "Camera orientation \(orientation.rawValue)"; shot.lifetime = .keepAlways; add(shot)
            if landscape {
                shutter.tap()
                let resume = app.buttons["Вернуться к камере"]
                XCTAssertTrue(resume.waitForExistence(timeout: 15))
                for button in [resume, app.buttons["Сохранить"], app.buttons["Поделиться снимком"], app.buttons["Текст перевода"]] {
                    XCTAssertTrue(app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1).contains(button.frame), "Frozen control outside screen: \(button.label)")
                }
                let frozen = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); frozen.name = "Landscape frozen photo \(orientation.rawValue)"; frozen.lifetime = .keepAlways; add(frozen)
                resume.tap()
                expectation(for: NSPredicate(format: "enabled == true AND label == %@", "Снять и перевести"), evaluatedWith: shutter)
                waitForExpectations(timeout: 30)
            }
        }
        app.buttons["camera.close"].tap()
    }

    @MainActor func testTextFieldActionsAndCameraShutterStayOnScreen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-showTechnicalInfo", "YES"]
        defer { app.terminate(); app.launchArguments = []; app.launch() }
        app.launch()
        let text = app.segmentedControls.buttons["Текст"]
        XCTAssertTrue(text.waitForExistence(timeout: 15)); text.tap()
        let sourceCopy = app.buttons["Скопировать оригинал"]
        let sourceSpeech = app.buttons["Озвучить оригинал"]
        let targetCopy = app.buttons["Скопировать перевод"]
        let targetSpeech = app.buttons["Озвучить перевод"]
        XCTAssertTrue(sourceCopy.waitForExistence(timeout: 5))
        XCTAssertTrue(sourceSpeech.isHittable); XCTAssertTrue(targetSpeech.isHittable)
        XCTAssertTrue(sourceCopy.isHittable); XCTAssertTrue(targetCopy.isHittable)
        XCTAssertFalse(sourceCopy.isEnabled); XCTAssertFalse(targetCopy.isEnabled)
        let editor = app.textViews["Текст оригинала"]
        editor.tap(); editor.typeText("Hello")
        XCTAssertTrue(sourceCopy.isEnabled)
        // Keyboard dismissal must not require one of the old below-field action buttons.
        app.swipeDown()
        let textShot = XCTAttachment(screenshot: app.screenshot()); textShot.name = "Text fields"; textShot.lifetime = .keepAlways; add(textShot)
        app.segmentedControls.buttons["Камера"].tap()
        let shutter = app.buttons["camera.capture"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 10))
        let screen = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(shutter.frame.minY, screen.minY)
        XCTAssertLessThanOrEqual(shutter.frame.maxY, screen.maxY)
        let enabled = NSPredicate(format: "enabled == true")
        expectation(for: enabled, evaluatedWith: shutter)
        waitForExpectations(timeout: 60)
        let before = XCTAttachment(screenshot: app.screenshot()); before.name = "Camera ready before hit test"; before.lifetime = .keepAlways; add(before)
        XCTAssertTrue(shutter.isHittable, "Ready shutter must be accessible without scrolling")
        XCTAssertFalse(app.segmentedControls.firstMatch.isHittable)
        app.buttons["Увеличение 2 крат"].tap()
        app.buttons["Увеличение 1 крат"].tap()
        let cameraShot = XCTAttachment(screenshot: app.screenshot()); cameraShot.name = "Camera viewport"; cameraShot.lifetime = .keepAlways; add(cameraShot)
        shutter.tap()
        XCTAssertTrue(app.buttons["Вернуться к камере"].waitForExistence(timeout: 10))
        let frozen = XCTAttachment(screenshot: app.screenshot()); frozen.name = "Frozen photo"; frozen.lifetime = .keepAlways; add(frozen)
        app.buttons["camera.close"].tap()
        XCTAssertTrue(sourceCopy.waitForExistence(timeout: 10))
        app.buttons["Отчёт и измерения"].tap()
        let memory = app.descendants(matching: .any)["diagnostics.memory"].firstMatch
        let memoryExists = memory.waitForExistence(timeout: 8)
        let debug = XCTAttachment(string: app.debugDescription); debug.name = "Diagnostics hierarchy"; debug.lifetime = .keepAlways; add(debug)
        let diagnostic = XCTAttachment(screenshot: app.screenshot()); diagnostic.name = "Resource diagnostics"; diagnostic.lifetime = .keepAlways; add(diagnostic)
        XCTAssertTrue(memoryExists)
        XCTAssertTrue(app.descendants(matching: .any)["diagnostics.storage.free"].firstMatch.exists)
        app.buttons["Готово"].tap()
    }
}

#if !targetEnvironment(simulator)
extension TranslatorUITests {
    /// Use a test phone with English menus. This opens Settings without changing the default.
    @MainActor func testDefaultTranslationDestinationOnDevice() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KAT_DEFAULT_TRANSLATION_GUIDE"] == "1")
        continueAfterFailure = false
        let kat = XCUIApplication()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        kat.launch()
        let open = kat.buttons["settings.open"]
        XCTAssertTrue(open.waitForExistence(timeout: 45))
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: open)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed)
        open.tap()
        let row = kat.buttons["settings.systemTranslation"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 15))
        XCTAssertTrue(settings.navigationBars["Default Apps"].waitForExistence(timeout: 12))
        let translation = settings.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Translation")).firstMatch
        XCTAssertTrue(translation.waitForExistence(timeout: 8))
        translation.tap()
        let choice = settings.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Kat translator")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 8))
        kat.activate()
    }

    /// Opt in on a test phone with English menus, Kat as default and languages installed.
    /// Exercise the system sheet outside Kat without writing to the clipboard.
    @MainActor func testSystemTranslationInSafari() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KAT_PROVIDER_SAFARI_TEST"] == "1")
        continueAfterFailure = false
        let browser = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        browser.open(try XCTUnwrap(URL(string: "https://example.com/")))
        let heading = browser.webViews.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Example Domain")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 15))
        heading.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).press(forDuration: 1)
        let translate = browser.menuItems["Translate"].firstMatch
        if !translate.waitForExistence(timeout: 2), browser.buttons["Next Page"].firstMatch.exists {
            browser.buttons["Next Page"].firstMatch.tap()
        }
        XCTAssertTrue(translate.waitForExistence(timeout: 4))
        translate.tap()

        let source = browser.staticTexts["selection.source"]
        let result = browser.staticTexts["selection.result"]
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        XCTAssertFalse(source.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertFalse(result.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertTrue(browser.buttons["selection.copy"].isHittable)
        XCTAssertFalse(browser.buttons["selection.replace"].exists)
        let close = browser.buttons.matching(NSPredicate(format: "label ==[c] %@", "close"))
        XCTAssertEqual(close.count, 1)
        close.element.tap()
        XCTAssertTrue(result.waitForNonExistence(timeout: 6))
    }
}
#endif

#if targetEnvironment(simulator)
extension TranslatorUITests {
    /// Opt in on a clean simulator with the provider embedded. This persists a decline.
    @MainActor func testDeclineDefaultTranslation() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["KAT_PROVIDER_OFFER_TEST"] == "1")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["-languageSetupCompleted", "YES", "-appInterfaceLanguage", "en",
                                "-AppleLanguages", "(en)", "-automaticModelLoad", "NO"]
        let text = app.segmentedControls.buttons["Text"]
        let prompt = app.staticTexts["systemTranslation.offer"]
        let open = app.buttons["systemTranslation.accept"]
        let decline = app.buttons["systemTranslation.dismiss"]
        let editor = app.textViews["Original text"]

        func launchText() {
            app.launch()
            XCTAssertTrue(text.waitForExistence(timeout: 45))
            let ready = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "enabled == true AND hittable == true"), object: text)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 60), .completed)
            if !text.isSelected {
                XCTAssertFalse(prompt.exists)
                text.tap()
            }
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
        }

        launchText()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        XCTAssertTrue(open.isHittable && decline.isHittable)
        editor.tap()
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 5))
        app.terminate()
        launchText()
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        decline.tap()
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 5))
        app.terminate()
        launchText()
        XCTAssertFalse(prompt.exists || open.exists || decline.exists)
        app.buttons["settings.open"].tap()
        let help = app.buttons["settings.systemTranslation"]
        XCTAssertTrue(help.waitForExistence(timeout: 10))
        XCTAssertTrue(help.isHittable)
        XCTAssertFalse(app.staticTexts["systemTranslation.path"].exists)
    }
}
#endif
