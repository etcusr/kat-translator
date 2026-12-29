package org.openoffline.translator.android

import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.TextLayoutResult
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Exercises the controls that previously differed from iOS; preserves user settings. */
@RunWith(AndroidJUnit4::class)
class SettingsParityTest {
    val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    private fun state()=ViewModelProvider(ui.activity)[TranslatorState::class.java]
    private fun screenshot(name:String) {
        ui.waitForIdle()
        val inst=InstrumentationRegistry.getInstrumentation()
        val bitmap=checkNotNull(inst.uiAutomation.takeScreenshot())
        try { File(inst.targetContext.getExternalFilesDir(null),name).outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG,100,it) } }
        finally { bitmap.recycle() }
    }
    // Run at normal width and at 320 dp with 150% text. A complete word may wrap to the next line.
    private fun assertWordsFit(parent: String, label: String) {
        val layouts = mutableListOf<TextLayoutResult>()
        ui.onNode(hasText(label) and hasAnyAncestor(hasTestTag(parent)), useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val layout = layouts.single()
        // Compose may lay out the paragraph at the parent's full width, then size the Text to its lines.
        assertFalse("Truncated label: $label", layout.multiParagraph.didExceedMaxLines)
        for (line in 0 until layout.lineCount) {
            val width = layout.getLineRight(line) - layout.getLineLeft(line)
            assertTrue("Clipped label: $label",
                width <= layout.size.width + 1f && layout.getLineBottom(line) <= layout.size.height + 1f)
            if (line == 0) continue
            val offset = layout.getLineStart(line)
            assertTrue("Broken word in $label at $offset", label[offset - 1].isWhitespace() || label[offset].isWhitespace())
        }
    }

    @Test fun comparableSettingsOptionsUseTheSameTypography() {
        fun layout(tag:String,label:String):TextLayoutResult {
            ui.onNodeWithTag(tag).performScrollTo().assertIsDisplayed()
            val found=mutableListOf<TextLayoutResult>()
            ui.onNode(hasText(label) and hasAnyAncestor(hasTestTag(tag)),useUnmergedTree=true)
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(found) }
            return found.single()
        }
        fun checkRole(tag:String,label:String) {
            val result=layout(tag,label)
            assertEquals("Unexpected font size for $label",KatType.settingsLabel,result.layoutInput.style.fontSize)
            assertWordsFit(tag,label)
        }
        val original=ui.runOnIdle { state().interfaceLanguage }
        try {
            ui.runOnIdle {
                state().changeInterfaceLanguage("en")
                state().mode="text"
                state().source="en";state().target="ru"
                state().changeTwoWay(true);state().changeAutomaticSpeech(true)
            }
            ui.onNodeWithTag("translation.additional").performScrollTo().performClick()
            val a=layout("language.twoWay","Two-way translation")
            val b=layout("language.automaticSpeech","Speak automatically")
            assertEquals(KatType.settingsLabel,a.layoutInput.style.fontSize)
            assertEquals(a.layoutInput.style.fontSize,b.layoutInput.style.fontSize)
            assertEquals(a.layoutInput.style.fontFamily,b.layoutInput.style.fontFamily)
            assertEquals(a.layoutInput.style.fontWeight,b.layoutInput.style.fontWeight)
            ui.onNodeWithTag("text.translate").assertIsDisplayed()
            assertWordsFit("text.translate",ui.runOnIdle { state().text(if(state().installed || state().planEnabled) "Перевести" else "Скачать модели") })
            if (ui.onAllNodesWithTag("text.prepare").fetchSemanticsNodes().isNotEmpty()) {
                ui.onNodeWithTag("text.prepare").assertIsDisplayed()
                assertWordsFit("text.prepare","Prepare model")
            }
            screenshot("options-typography.png")
            ui.onNodeWithTag("toolbar.settings").performClick()
            for ((locale,label) in listOf("en" to "Quick setup","ru" to "Быстрая настройка","es" to "Configuración rápida","tr" to "Hızlı kurulum")) {
                ui.runOnIdle { state().changeInterfaceLanguage(locale) }
                checkRole("settings.open.setup",label)
                val model=ui.runOnIdle { state().text("Модели") }
                checkRole("settings.open.models",model)
            }
            ui.runOnIdle { state().changeInterfaceLanguage("en") }
            ui.onNodeWithTag("settings.open.setup").performScrollTo()
            screenshot("settings-typography-root.png")
            print("SETTINGS_TYPOGRAPHY_ROLE_PASS")
            ui.onNodeWithTag("sheet.close").performClick()
        } finally { ui.runOnIdle { state().changeInterfaceLanguage(original) } }
    }

    @Test fun weakDeviceHidesAccuracySwitchAndRetainsModel() {
        val inst=InstrumentationRegistry.getInstrumentation()
        org.junit.Assume.assumeTrue(android.os.Build.HARDWARE=="ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticWeakQuality")=="1")
        val fixture = ui.runOnIdle { state() }
        ui.waitUntil(60_000) { fixture.packages.restored.value && !fixture.busy && !fixture.probing }
        val original=ui.runOnIdle {
            assertFalse(state().qualitySwitch.visible)
            val previous=state().translationModel
            state().changeTranslationAccuracy(true)
            assertEquals(previous,state().translationModel)
            state().mode="text"
            previous
        }
        ui.waitUntil(20_000) { ui.onAllNodesWithTag("translation.additional").fetchSemanticsNodes().size == 1 }
        ui.onNodeWithTag("translation.additional").performScrollTo().performClick()
        ui.onNodeWithTag("translation.highAccuracy").assertDoesNotExist()
        ui.onNodeWithTag("language.automaticSpeech").assertExists()
        ui.runOnIdle { assertEquals(original,state().translationModel) }
        inst.sendStatus(2,android.os.Bundle().apply { putString("stream","\nWEAK_QUALITY_GATE_UI_PASS\n") })
    }

    @Test fun additionalTranslationOptionsCollapseWithoutChangingSelection() {
        ui.runOnIdle {
            state().mode = "text"
            state().source = "en"
            state().target = "ru"
            state().changeTwoWay(true)
            state().changeAutomaticSpeech(true)
        }
        val original = ui.runOnIdle { state().twoWay to state().automaticSpeech }
        assertEquals(true to true, original)
        val activeDescription = ui.runOnIdle {
            val state = state()
            val active = listOf(state.text("Перевод в обе стороны"), state.text("Автоматически озвучивать")).joinToString(", ")
            state.text("Свёрнуто") + " · " + state.text("Включено: %@", null, active)
        }
        // The asynchronous package restore suppresses the merged semantics tree
        // until the workspace is ready. Test the same interactive node as a user.
        ui.waitUntil(20_000) {
            ui.onAllNodesWithTag("translation.additional").fetchSemanticsNodes().size == 1
        }
        val additional = ui.onNodeWithTag("translation.additional")
        additional.performScrollTo().assertIsDisplayed()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button))
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, activeDescription))
        ui.onNodeWithTag("language.twoWay").assertDoesNotExist()
        ui.onNodeWithTag("language.automaticSpeech").assertDoesNotExist()
        additional.performClick()
        ui.onNodeWithTag("language.twoWay").assertExists()
        ui.onNodeWithTag("language.automaticSpeech").assertExists()
        additional.performScrollTo().performClick()
        ui.onNodeWithTag("language.twoWay").assertDoesNotExist()
        ui.onNodeWithTag("language.automaticSpeech").assertDoesNotExist()
        additional.performClick()
        ui.runOnIdle { assertEquals(original, state().twoWay to state().automaticSpeech) }
    }

    @Test fun onlinePreviewIsReadableButNotACompletedResult() {
        val inst=InstrumentationRegistry.getInstrumentation()
        org.junit.Assume.assumeTrue(android.os.Build.HARDWARE=="ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticOnlinePreview")=="1")
        val fixture=ui.runOnIdle { state() }
        ui.waitUntil(60_000) { fixture.packages.restored.value && !fixture.busy }
        // Test the actual screen with synthetic provisional presentation, never a real
        // account, network or production injection hook.
        val delegate=TranslatorState::class.java.getDeclaredField("onlineTextPreview\$delegate").apply { isAccessible=true }
        @Suppress("UNCHECKED_CAST")
        val preview=delegate.get(fixture) as androidx.compose.runtime.MutableState<String?>
        @Suppress("UNCHECKED_CAST")
        val processing=TranslatorState::class.java.getDeclaredField("busy\$delegate").apply { isAccessible=true }
            .get(fixture) as androidx.compose.runtime.MutableState<Boolean>
        ui.runOnIdle {
            assertEquals(PlanMode.OFFLINE,fixture.planMode)
            fixture.changeInterfaceLanguage("en")
            fixture.mode="text";fixture.source="en";fixture.target="ru"
            fixture.input="First. Second.";fixture.output=""
        }
        var now=0.0
        val receiver=PlanStreamTiming({value->ui.runOnIdle { preview.value=value }}) { now }
        fun delta(value:String) {
            val text="data: "+org.json.JSONObject().put("type","response.output_text.delta")
                .put("delta",value).toString()+"\n"
            val bytes=text.toByteArray(Charsets.UTF_8);receiver.receive(bytes,bytes.size)
        }
        delta("""{"language":"en","blocks":[{"translation":"Первая""")
        ui.runOnIdle { processing.value=true }
        ui.onNodeWithTag("processing.streaming",useUnmergedTree=true).assertExists()
        ui.onNodeWithTag("processing.overlay",useUnmergedTree=true).assertDoesNotExist()
        ui.onNodeWithTag("text.online.preview",useUnmergedTree=true).performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("text.translation.text",useUnmergedTree=true).assertTextEquals("Первая")
        ui.onNodeWithTag("text.copy.target",useUnmergedTree=true).assertIsNotEnabled()
        ui.onNodeWithTag("text.target.expand",useUnmergedTree=true).assertIsNotEnabled()
        ui.onNodeWithTag("text.share.target",useUnmergedTree=true).assertIsNotEnabled()
        ui.onNodeWithTag("text.target.playback",useUnmergedTree=true).assertIsNotEnabled()
        ui.onNodeWithTag("text.clear.target",useUnmergedTree=true).assertIsNotEnabled()
        ui.onNodeWithTag("text.copy.source",useUnmergedTree=true).assertIsEnabled()
        ui.runOnIdle { assertTrue(fixture.output.isEmpty());assertEquals("First. Second.",fixture.input) }
        now=0.2
        delta(""" часть."}]}""")
        ui.onNodeWithTag("text.translation.text",useUnmergedTree=true).assertTextEquals("Первая часть.")
        ui.runOnIdle { preview.value=null;processing.value=false }
        ui.onNodeWithTag("text.online.preview",useUnmergedTree=true).assertDoesNotExist()
        ui.onNodeWithTag("text.copy.target",useUnmergedTree=true).assertIsNotEnabled()
        val answer=org.json.JSONObject().put("language","en").put("blocks",
            org.json.JSONArray().put(org.json.JSONObject().put("translation","Первая часть.")))
        val out=org.json.JSONObject().put("type","message").put("role","assistant").put("content",
            org.json.JSONArray().put(org.json.JSONObject().put("type","output_text").put("text",answer.toString())))
        val complete=org.json.JSONObject().put("type","response.completed").put("response",
            org.json.JSONObject().put("status","completed").put("output",org.json.JSONArray().put(out)))
        val final=PlanWire.parse("data: "+complete.toString()+"\n","First. Second.","en").translations.single()
        ui.runOnIdle { fixture.output=final }
        ui.onNodeWithTag("text.translation.text",useUnmergedTree=true).assertTextEquals("Первая часть.")
        ui.onNodeWithTag("text.copy.target",useUnmergedTree=true).assertIsEnabled()
        ui.onNodeWithTag("text.target.expand",useUnmergedTree=true).assertIsEnabled()
        ui.onNodeWithTag("text.share.target",useUnmergedTree=true).assertIsEnabled()
        inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nANDROID_ONLINE_PREVIEW_UI_PASS\n") })
    }

    @Test fun fastTextProfileDefaultsOnAndPersistsWithoutAccount() {
        val inst=InstrumentationRegistry.getInstrumentation()
        val args=InstrumentationRegistry.getArguments()
        org.junit.Assume.assumeTrue(android.os.Build.HARDWARE=="ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") && args.getString("syntheticFastText")=="1")
        val expected=args.getString("syntheticFastTextExpected") != "0"
        val prefs=inst.targetContext.getSharedPreferences("kat",0)
        if(expected) assertFalse("Fresh fixture must not have a saved profile",prefs.contains("chatGPTFastText"))
        else assertTrue(prefs.contains("chatGPTFastText"))
        fun checkRequest(fast: Boolean) {
            // Same selection and request builder as the production text path,
            // with a synthetic catalog; no actual account or network.
            val catalog="""{"models":[{"slug":"normal","visibility":"list","input_modalities":["text","image"]},{"slug":"gpt-6-luna","visibility":"list","input_modalities":["text"],"supported_reasoning_levels":[{"effort":"low"}]}]}"""
            val selected=PlanWire.select(catalog,false,fast)
            val body=org.json.JSONObject(PlanWire.request(selected.model,"en","ru","Synthetic text",null,reasoningLow=selected.low))
            assertEquals(if(fast) "gpt-6-luna" else "normal",body.getString("model"))
            assertEquals(fast,body.has("reasoning"))
            assertFalse(PlanWire.select(catalog,true,fast).low)
            assertFalse(PlanWire.select("""{"models":[{"slug":"normal","visibility":"list"}]}""",false,fast).low)
        }
        val initial=ui.runOnIdle { state() }
        ui.waitUntil(60_000) { initial.packages.restored.value && !initial.busy }
        ui.runOnIdle {
            assertEquals(expected,state().fastOnlineText)
            assertEquals(PlanMode.OFFLINE,state().planMode)
            checkRequest(state().fastOnlineText)
            state().changeInterfaceLanguage("en")
            state().choosePlan(PlanMode.ONLINE,confirmed=true)
        }
        try {
            ui.onNodeWithTag("toolbar.settings").performClick()
            ui.onNodeWithTag("settings.open.plan").performScrollTo().performClick()
            val toggle=ui.onNodeWithTag("chatgpt.fastText").performScrollTo()
            if(expected) toggle.assertIsOn() else toggle.assertIsOff()
            toggle.performClick()
            if(expected) toggle.assertIsOff() else toggle.assertIsOn()
            ui.runOnIdle {
                assertEquals(!expected,state().fastOnlineText)
                assertTrue(prefs.contains("chatGPTFastText"))
                assertEquals(!expected,prefs.getBoolean("chatGPTFastText",expected))
                checkRequest(state().fastOnlineText)
            }
            inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nANDROID_FAST_TEXT_PROFILE_UI_PASS expected=$expected saved=${!expected}\n") })
        } finally { ui.runOnIdle { state().choosePlan(PlanMode.OFFLINE) } }
    }

    @Test fun onlineToneIsCollapsedAndRetainedOnlyForExplicitOnlineMode() {
        val inst=InstrumentationRegistry.getInstrumentation()
        org.junit.Assume.assumeTrue(android.os.Build.HARDWARE=="ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticTone")=="1")
        val initial=ui.runOnIdle { state() }
        ui.waitUntil(30_000) { initial.packages.restored.value && !initial.busy }
        ui.runOnIdle {
            state().changeInterfaceLanguage("en")
            state().mode="text"
            state().source="en"
            state().target="ru"
            state().choosePlan(PlanMode.OFFLINE)
        }
        val panel=ui.onNodeWithTag("translation.additional")
        panel.performScrollTo().performClick()
        ui.onNodeWithTag("translation.tone").assertDoesNotExist()
        // This is a disposable offline fixture; avoid real account or data submission.
        ui.runOnIdle { state().choosePlan(PlanMode.ONLINE,confirmed=true) }
        val picker=ui.onNodeWithTag("translation.tone")
        picker.performScrollTo().assertIsDisplayed().performClick()
        ui.onNodeWithTag("translation.tone.business").performClick()
        ui.runOnIdle { assertEquals(TranslationTone.BUSINESS,state().effectiveTranslationTone) }
        panel.performScrollTo().performClick()
        picker.assertDoesNotExist()
        panel.assert(SemanticsMatcher("active style announced") {
            it.config.getOrNull(SemanticsProperties.StateDescription)?.contains("Translation style · Business")==true
        })
        ui.runOnIdle { state().choosePlan(PlanMode.AUTOMATIC,confirmed=true) }
        panel.performScrollTo().performClick()
        picker.assertDoesNotExist()
        ui.runOnIdle {
            assertEquals(TranslationTone.NATURAL,state().effectiveTranslationTone)
            assertEquals(TranslationTone.BUSINESS,state().translationTone)
            state().choosePlan(PlanMode.OFFLINE)
        }
        ui.activityRule.scenario.recreate()
        val restored=ui.runOnIdle { state() }
        ui.waitUntil(30_000) { restored.packages.restored.value && !restored.busy }
        ui.runOnIdle {
            assertEquals(TranslationTone.BUSINESS,state().translationTone)
            assertEquals(TranslationTone.NATURAL,state().effectiveTranslationTone)
            state().choosePlan(PlanMode.ONLINE,confirmed=true)
            state().mode="camera"
            state().source="auto"
        }
        val cameraPanel=ui.onNodeWithTag("camera.additional")
        val cameraTone=ui.onNodeWithTag("camera.tone")
        val compact=ui.onAllNodesWithTag("camera.compact.controls").fetchSemanticsNodes().isNotEmpty()
        if(compact)cameraPanel.performScrollTo()
        cameraPanel.assertIsDisplayed().performClick()
        if(compact)cameraTone.performScrollTo()
        cameraTone.assertIsDisplayed().assertTextContains("Business")
        // Camera and voice use the manual source when the text tab uses auto.
        ui.runOnIdle { assertNotEquals("auto",state().currentSource) }
        ui.onNodeWithTag("camera.twoWay").assertExists()
        assertWordsFit("camera.tone","Translation style")
        assertWordsFit("camera.tone","Business")
        screenshot("tone-camera.png")
        ui.runOnIdle {
            state().source="en"
            state().mode="voice"
        }
        ui.waitUntil(30_000) { !restored.busy && ui.onAllNodesWithTag("translation.additional").fetchSemanticsNodes().isNotEmpty() }
        val speechPanel=ui.onNodeWithTag("translation.additional")
        if(ui.onAllNodesWithTag("translation.tone").fetchSemanticsNodes().isEmpty())
            speechPanel.performScrollTo().performClick()
        ui.onNodeWithTag("translation.tone").performScrollTo().assertIsDisplayed()
        ui.runOnIdle {
            assertEquals(TranslationTone.BUSINESS,state().effectiveTranslationTone)
            state().choosePlan(PlanMode.OFFLINE)
        }
        ui.onNodeWithTag("translation.tone").assertDoesNotExist()
        inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nSynthetic online tone UI exercised (text, camera, voice)\n") })
    }

    @Test fun compactCameraKeepsLanguageNamesAndPermissionReachable() {
        val inst=InstrumentationRegistry.getInstrumentation()
        org.junit.Assume.assumeTrue(android.os.Build.HARDWARE=="ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticCompactCamera")=="1")
        val initial=ui.runOnIdle { state() }
        ui.waitUntil(30_000) { initial.packages.restored.value && !initial.busy }
        ui.runOnIdle {
            initial.changeInterfaceLanguage("en")
            initial.mode="text"
            initial.chooseLanguage("vi",true)
            initial.chooseLanguage("ru",false)
            initial.choosePlan(PlanMode.ONLINE,confirmed=true)
            initial.chooseTranslationTone(TranslationTone.BUSINESS)
            initial.mode="camera"
        }
        fun checkTitle(tag:String,label:String) {
            ui.onNodeWithTag(tag).performScrollTo().assertIsDisplayed()
            assertWordsFit(tag,label)
        }
        checkTitle("language.source","Vietnamese")
        checkTitle("language.target","Russian")
        ui.onNodeWithTag("camera.additional").performScrollTo().performClick()
        ui.onNodeWithTag("camera.tone").performScrollTo().assertIsDisplayed()
        checkTitle("language.source","Vietnamese")
        checkTitle("language.target","Russian")
        ui.onNodeWithTag("language.source").assertIsDisplayed()
        ui.onNodeWithTag("language.target").assertIsDisplayed()
        screenshot("camera-compact-languages.png")
        ui.onNodeWithTag("camera.permission").performScrollTo().assertIsDisplayed().assertHasClickAction()
        screenshot("camera-compact-permission.png")
        ui.onNodeWithTag("camera.gallery").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("camera.capture").performScrollTo().assertIsDisplayed()
        assertEquals(android.content.pm.PackageManager.PERMISSION_DENIED,
            inst.targetContext.checkSelfPermission(android.Manifest.permission.CAMERA))
        inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nCompact camera language, permission and capture controls reachable\n") })
    }

    @Test fun ocrAndDownloadsAreDirectSettingsWithoutPermissionPrompts() {
        val inst=InstrumentationRegistry.getInstrumentation()
        org.junit.Assume.assumeTrue(android.os.Build.HARDWARE=="ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticDownloadMenu")=="1")
        val initial=ui.runOnIdle { state() }
        ui.waitUntil(30_000) { initial.packages.restored.value && !initial.busy }
        ui.runOnIdle { initial.changeInterfaceLanguage("en") }
        val consent=ui.runOnIdle { initial.allowCellular }
        val before=initial.packages.states.value
        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.open.ocr").performScrollTo().assertIsDisplayed()
            .assertTextContains("Text recognition").performClick()
        ui.onNodeWithTag("ocr.list").assertIsDisplayed()
        ui.onNodeWithTag("sheet.back").performClick()
        ui.onNodeWithTag("settings.open.downloads").performScrollTo().assertIsDisplayed()
            .assertTextContains("Downloads").performClick()
        ui.onNodeWithTag("downloads.list").assertIsDisplayed()
        ui.onNodeWithTag("downloads.empty").performScrollTo().assertIsDisplayed()
            .assertTextEquals("No active downloads")
        ui.onNodeWithTag("downloads.allowCellular").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("download.notifications").performScrollTo().assertIsDisplayed()
        ui.runOnIdle { assertEquals(consent,initial.allowCellular) }
        assertEquals(before,initial.packages.states.value)
        assertEquals(android.content.pm.PackageManager.PERMISSION_DENIED,
            inst.targetContext.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS))
        assertEquals(android.content.pm.PackageManager.PERMISSION_DENIED,
            inst.targetContext.checkSelfPermission(android.Manifest.permission.CAMERA))
        screenshot("downloads-empty.png")
        ui.onNodeWithTag("sheet.back").performClick()
        ui.onNodeWithTag("settings.open.downloads").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("sheet.close").performClick()
        inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nDirect OCR and downloads settings; no network or permission requested\n") })
    }

    @Test fun quickSetupIsDirectAndCancellationKeepsTheSavedPlan() {
        val original = ui.runOnIdle { state().interfaceLanguage }
        val saved = ui.runOnIdle { state().languageSetup }
        val pair = ui.runOnIdle { state().source to state().target }
        val model = ui.runOnIdle { state().translationModel }
        val labels = mapOf("ru" to "Быстрая настройка", "en" to "Quick setup",
            "es" to "Configuración rápida", "tr" to "Hızlı kurulum")
        try {
            ui.onNodeWithTag("toolbar.settings").performClick()
            for ((locale, label) in labels) {
                ui.runOnIdle { state().changeInterfaceLanguage(locale) }
                ui.onNodeWithTag("settings.open.setup").assertIsDisplayed().assertTextEquals(label)
                    .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button))
                    .assertHasClickAction().performClick()
                ui.waitUntil(90_000) {
                    ui.onAllNodesWithTag("setup.recognition").fetchSemanticsNodes().isNotEmpty()
                }
                ui.onNodeWithTag("models.list").assertDoesNotExist()
                assertWordsFit("sheet.header", UiStrings.text("Ваши языки", language = locale))
                listOf("Память", "Перевод", "Речь").forEachIndexed { index, title ->
                    val tag = "setup.stage.$index"
                    ui.onNodeWithTag(tag).performScrollTo().assertIsDisplayed()
                    assertWordsFit(tag, UiStrings.text(title, language = locale))
                }
                if (locale == "en") {
                    val search = ui.onNodeWithTag("setup.search.primary")
                    val chooseFrench = saved.primaryId != "fr"
                    search.performScrollTo().performClick().performTextReplacement(if (chooseFrench) "French" else "German")
                    val match = ui.onNodeWithTag(if (chooseFrench) "setup.primary.fr" else "setup.primary.de")
                    ui.waitUntil(5_000) { match.isDisplayed() }
                    match.assertIsDisplayed()
                    search.assertIsDisplayed()
                    val keyboardOpen = ui.runOnIdle {
                        ViewCompat.getRootWindowInsets(ui.activity.window.decorView)
                            ?.isVisible(WindowInsetsCompat.Type.ime()) == true
                    }
                    if (keyboardOpen) ui.onNodeWithTag("setup.bytes").assertDoesNotExist()
                    match.performClick()
                    ui.waitUntil(5_000) {
                        ui.onAllNodesWithTag("setup.bytes").fetchSemanticsNodes().isNotEmpty()
                    }
                    ui.onNodeWithTag("setup.bytes").assertIsDisplayed()
                    val next = if (saved.primaryId == "es") "it" else "es"
                    ui.onNodeWithTag("setup.main").performScrollTo().performClick()
                    ui.onNodeWithTag("setup.main.search").performScrollTo().performTextReplacement(next)
                    ui.onNodeWithTag("setup.main.$next").performScrollTo().performClick()
                    ui.onNodeWithTag("setup.main").assertTextContains(if (next == "es") "Spanish" else "Italian")
                    ui.runOnIdle { assertEquals(saved, state().languageSetup) }
                }
                ui.onNodeWithTag("setup.recognition").performScrollTo()
                    .assert(if (saved.recognition) isOn() else isOff()).performClick()
                val dismiss = if (locale == "en" || locale == "es") "sheet.back" else "sheet.close"
                ui.onNodeWithTag(dismiss).assertIsDisplayed().performClick()
                ui.onNodeWithTag("settings.open.setup").assertIsDisplayed()
                ui.runOnIdle {
                    assertEquals(saved, state().languageSetup)
                    assertEquals(pair, state().source to state().target)
                    assertEquals(model, state().translationModel)
                }
            }
            ui.onNodeWithTag("sheet.close").performClick()
            ui.onNodeWithTag("sheet.container").assertDoesNotExist()
        } finally {
            ui.runOnIdle { state().changeInterfaceLanguage(original) }
        }
    }

    @Test fun modelsAreInSettingsInEveryInterfaceLanguage() {
        val original = ui.runOnIdle { state().interfaceLanguage to state().translationModel }
        try {
            for (locale in listOf("ru", "en", "es", "tr")) {
                ui.runOnIdle { state().changeInterfaceLanguage(locale) }
                ui.openModels()
                ui.onNodeWithTag("models.languageSetup").assertIsDisplayed()
                ui.onNodeWithTag("sheet.back").performClick()
                ui.onAllNodesWithTag("settings.open.models").assertCountEquals(1)
                ui.onNodeWithTag("settings.open.voices").performScrollTo().performClick()
                ui.onNodeWithTag("voices.list").assertIsDisplayed()
                ui.onNodeWithTag("sheet.back").performClick()
                ui.onNodeWithTag("settings.interfaceLanguage").performScrollTo().assertIsDisplayed()
                ui.onNodeWithTag("sheet.close").performClick()
                ui.onNodeWithTag("toolbar.models").assertDoesNotExist()
                ui.runOnIdle { assertEquals(original.second, state().translationModel) }
            }
        } finally {
            ui.runOnIdle { state().changeInterfaceLanguage(original.first) }
        }
    }

    @Test fun compactIndexOpensEachSectionAndHelpWithoutChangingMode() {
        val mode = ui.runOnIdle { state().planMode }
        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.chatgpt").assertDoesNotExist()
        ui.onNodeWithTag("settings.recordingSilence").assertDoesNotExist()
        ui.onNodeWithTag("settings.clearHistory").assertDoesNotExist()
        listOf("plan" to "plan", "record" to "record", "speech" to "speech",
            "device" to "memory", "history" to "text").forEach { (page, help) ->
            ui.onNodeWithTag("settings.open.$page").performScrollTo().performClick()
            ui.onNodeWithTag("settings.notes.$help").assertDoesNotExist()
            ui.onNodeWithTag("settings.help.$help").performScrollTo().performClick()
            ui.onNodeWithTag("settings.notes.$help").performScrollTo().assertIsDisplayed()
            ui.onNodeWithTag("settings.help.$help").performScrollTo().performClick()
            ui.onNodeWithTag("settings.notes.$help").assertDoesNotExist()
            ui.onNodeWithTag("sheet.back").performClick()
        }
        ui.onNodeWithTag("settings.open.about").performScrollTo().performClick()
        ui.onNodeWithTag("settings.copyVersion").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("sheet.close").performClick()
        ui.onNodeWithTag("sheet.container").assertDoesNotExist()
        ui.runOnIdle { assertEquals(mode, state().planMode) }
    }

    @Test fun settingsUseExplicitPickersStepperAndConditionalVerification() {
        var language="";var mode="";var minutes=0;var silence=0;var preprocessing=false;var verification=false;var dateRepair=false
        val orientation=ui.activity.requestedOrientation
        ui.runOnIdle {
            language=state().interfaceLanguage;mode=state().recordingMode;minutes=state().recordingMinutes
            silence=state().silenceSeconds
            preprocessing=state().recordingPreprocessing;verification=state().recordingVerification;dateRepair=state().whisperDateTimeRepair
            state().changeInterfaceLanguage("ru")
            ui.activity.requestedOrientation=ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
        try {
            val restored = ui.runOnIdle { state().packages.restored }
            ui.waitUntil(5_000) {
                restored.value && ui.activity.resources.configuration.orientation == android.content.res.Configuration.ORIENTATION_PORTRAIT
            }
            ui.onNodeWithTag("toolbar.settings").performClick()
            ui.onNodeWithTag("sheet.header").assertIsDisplayed()
            screenshot("ui-settings-top.png")
            ui.onNodeWithTag("settings.interfaceLanguage").performScrollTo().performClick()
            listOf("system","ru","en").forEach { ui.onNodeWithTag("settings.interfaceLanguage.$it").assertIsDisplayed() }
            ui.runOnIdle { assertEquals("Opening a picker must not cycle its value","ru",state().interfaceLanguage) }
            ui.onNodeWithTag("settings.interfaceLanguage.en").performClick()
            ui.runOnIdle { assertEquals("en",state().interfaceLanguage) }
            ui.onNodeWithTag("settings.interfaceLanguage").performScrollTo().performClick()
            ui.onNodeWithTag("settings.interfaceLanguage.ru").performClick()
            ui.onNodeWithTag("settings.open.record").performScrollTo().performClick()
            ui.onNodeWithTag("settings.recordingMode").performClick()
            listOf("hold","toggle").forEach { ui.onNodeWithTag("settings.recordingMode.$it").assertIsDisplayed() }
            ui.runOnIdle { assertEquals(mode,state().recordingMode) }
            val next=if(mode=="hold")"toggle" else "hold"
            ui.onNodeWithTag("settings.recordingMode.$next").performClick()
            ui.runOnIdle { assertEquals(next,state().recordingMode) }
            val delta=if(minutes==30)-1 else 1
            ui.onNodeWithTag("recording.limit.stepper.${if(delta==1)"plus" else "minus"}").performScrollTo().performClick()
            ui.runOnIdle { assertEquals(minutes+delta,state().recordingMinutes) }
            val nextSilence=if(silence==7)8 else 7
            ui.onNodeWithTag("settings.recordingSilence").performScrollTo().performSemanticsAction(SemanticsActions.SetProgress) { assertTrue(it(nextSilence.toFloat())) }
            ui.runOnIdle { assertEquals(nextSilence,state().silenceSeconds) }
            ui.onNodeWithTag("sheet.back").performClick()
            ui.onNodeWithTag("settings.open.speech").performScrollTo().performClick()
            ui.onNodeWithTag("settings.whisperDateTimeRepair").performScrollTo().performClick()
            ui.runOnIdle {
                assertEquals(!dateRepair,state().whisperDateTimeRepair)
                assertEquals(!dateRepair,ui.activity.getSharedPreferences("kat",0).getBoolean("whisperDateTimeRepair",dateRepair))
            }
            if(!preprocessing)ui.onNodeWithTag("settings.recordingPreprocessing").performScrollTo().performClick()
            ui.onNodeWithTag("settings.recordingPreviewVerification").performScrollTo().assertIsDisplayed().performClick()
            ui.runOnIdle { assertEquals(!verification,state().recordingVerification) }
            ui.onNodeWithTag("settings.recordingPreprocessing").performScrollTo().performClick()
            ui.onNodeWithTag("settings.recordingPreviewVerification").assertDoesNotExist()
            ui.onNodeWithTag("sheet.back").performClick()
            ui.onNodeWithTag("settings.open.history").performScrollTo().performClick()
            ui.onNodeWithTag("settings.recordText").performScrollTo().assertIsDisplayed()
            var originalCount=0
            ui.runOnIdle { originalCount=state().historyCount }
            val draftCount=if(originalCount==0 || originalCount==10000)0 else originalCount+1
            ui.onNodeWithTag("settings.textCount").performScrollTo().performTextReplacement(draftCount.toString())
            ui.onNodeWithTag("sheet.back").performClick()
            ui.onNodeWithText("Голоса и образцы").performScrollTo().performClick()
            ui.onNodeWithTag("voices.list").assertIsDisplayed()
            ui.onNodeWithTag("sheet.back").performClick()
            ui.onNodeWithTag("settings.open.history").performScrollTo().performClick()
            ui.onNodeWithTag("settings.textCount").performScrollTo().assertTextEquals(draftCount.toString())
            ui.runOnIdle { assertEquals("Settings must save without an Apply button",draftCount,state().historyCount);assertEquals(draftCount,ui.activity.getSharedPreferences("kat",0).getInt("historyCount",-1)) }
            // Restore before closing, when retention cleanup runs.
            // Finish the numeric edit before scrolling. The IME can otherwise cover the audio row.
            val count = ui.onNodeWithTag("settings.textCount")
            count.performTextReplacement(originalCount.toString())
            count.performImeAction()
            count.assertIsNotFocused()
            ui.runOnIdle { assertEquals(originalCount, state().historyCount) }
            ui.onNodeWithTag("history.recordAudio").performScrollTo().assertIsDisplayed()
            ui.onNodeWithTag("history.recordImages").performScrollTo().assertIsDisplayed()
            ui.onNodeWithTag("settings.saveRetention").assertDoesNotExist()
            screenshot("ui-settings-history.png")
            ui.onNodeWithTag("sheet.back").performClick()
            ui.onNodeWithTag("settings.open.about").performScrollTo().performClick()
            ui.onNodeWithTag("settings.copyVersion").performScrollTo().assertIsDisplayed()
            screenshot("ui-settings-about.png")
            ui.onNodeWithTag("sheet.close").performClick()
        } finally {
            ui.runOnIdle {
                state().changeInterfaceLanguage(language);state().changeRecordingMode(mode);state().setRecordingLimit(minutes)
                state().setSilence(silence)
                state().changeRecordingPreprocessing(preprocessing);state().changeRecordingVerification(verification);state().changeWhisperDateTimeRepair(dateRepair)
                ui.activity.requestedOrientation=orientation
            }
        }
    }
}
