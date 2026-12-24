package org.openoffline.translator.android

import android.net.Uri
import android.os.Bundle
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class AutoRouteUiSmokeTest {
    private val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    @Test fun fixedAutoAndDetectionEligibility() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(InstrumentationRegistry.getArguments().getString("autoRouteUi")=="1")
        require(inst.targetContext.packageName.endsWith(".acceptance"))
        lateinit var state:TranslatorState
        ui.runOnIdle {
            state=ViewModelProvider(ui.activity)[TranslatorState::class.java]
            state.mode="voice";state.setHistory(false);state.changeRecordAudio(false)
            state.changeAutomaticSpeech(false);state.changeMemorySaving(true)
            state.changeRecognitionPreference("automatic");state.selectTranslation(AUTO_TRANSLATION)
        }
        ui.waitUntil(180000) {state.packages.restored.value}
        val root=File(inst.targetContext.filesDir,"auto-route-review")
        val rows=JSONArray(File(root,"cases.json").readText())
        val cases=(0 until rows.length()).map{rows.getJSONObject(it)}
        for(lang in listOf("en","ru")) {
            val file=File(root,cases.first { it.getString("language")==lang && it.getString("condition")=="fixture1:standard" }.getString("file"))
            ui.runOnIdle {
                state.mode="text";state.changeTwoWay(false)
                state.chooseLanguage(lang,true);state.chooseLanguage(if(lang=="en")"ru" else "en",false)
                state.mode="voice"
                assertEquals("tinyasr",state.automaticRecognitionPackage?.backend)
                assertTrue(state.canRecord(lang))
                state.changeTwoWay(true)
                assertNull(state.whisperPair);assertNotNull(state.manualPair)
                state.changeTwoWay(false)
            }
            ui.runOnUiThread { state.importAudio(Uri.fromFile(file)) }
            ui.waitUntil(120000) {!state.busy && (state.output.isNotBlank() || state.error!=null)}
            ui.runOnIdle {
                assertNull(state.error,state.error);assertEquals("tinyasr",state.recognitionBackend)
                assertEquals(lang,state.detectedSource);assertTrue(state.input.isNotBlank());assertTrue(state.output.isNotBlank())
                inst.sendStatus(0,Bundle().apply { putString("stream","AUTO_UI source=$lang backend=tinyasr import+translation PASS\n") })
            }
        }
        ui.runOnIdle {
            state.changeRecognitionPreference("whisper");state.changeTwoWay(true)
            assertNotNull(state.whisperPair);assertNull(state.manualPair)
            state.changeTwoWay(false)
            state.selectRecognition("parakeet-v3-int8-20261214")
            assertEquals("parakeet-v3-int8-20261214",state.selectedRecognition())
            state.changeTwoWay(true);assertNull(state.whisperPair);assertNotNull(state.manualPair)
            state.changeTwoWay(false)
            state.changeRecognitionPreference("automatic")
            inst.sendStatus(0,Bundle().apply {putString("stream","AUTO_UI fixed/Tiny, Whisper auto-detect, explicit v3 manual pair PASS\n")})
        }
    }
}
