package org.openoffline.translator.android

import android.net.Uri
import android.os.Build
import android.os.SystemClock
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import java.io.File

/** Owned emulator only, exact verified packages, no microphone or account. */
class AutoReadyLifecycleTest {
    private val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    @Test fun installedModelsRemainUsableAfterReleaseAndReturn() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(InstrumentationRegistry.getArguments().getString("autoReady")=="1")
        require(inst.targetContext.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu")
        lateinit var state:TranslatorState
        ui.runOnIdle {state=ViewModelProvider(ui.activity)[TranslatorState::class.java]}
        ui.waitUntil(60_000){state.packages.restored.value && !state.busy}
        ui.runOnIdle {
            state.markSetupCompleted();state.mode="voice";state.setHistory(false);state.changeRecordAudio(false)
            state.changeAutomaticSpeech(false);state.changeMemorySaving(false);state.selectTranslation("vox")
            state.changeTwoWay(false);state.chooseLanguage("ru",true);state.chooseLanguage("en",false)
            state.selectRecognition("asr-tinyasr-en-ru-uk-v8");state.changeAutomaticLoad(true)
        }
        ui.waitUntil(90_000){!state.busy && state.voiceReady}
        ui.onNodeWithTag("voice.record").assertExists()
        ui.onNodeWithTag("voice.prepare").assertDoesNotExist()
        val before=ui.runOnIdle{state.recognitionLoads}
        repeat(2) {
            ui.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
            val deadline=SystemClock.elapsedRealtime()+20_000
            while((state.recognitionRuntime!=null || state.modelReady) && SystemClock.elapsedRealtime()<deadline) Thread.sleep(100)
            assertNull(state.recognitionRuntime);assertFalse(state.modelReady)
            ui.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
            ui.waitUntil(90_000){!state.busy && state.voiceReady}
            ui.runOnIdle{assertEquals(before+it+1,state.recognitionLoads);assertNull(state.error)}
            ui.onNodeWithTag("voice.record").assertExists()
            ui.onNodeWithTag("voice.prepare").assertDoesNotExist()
        }
        ui.runOnIdle {state.trimMemory(releaseTranslation=true)}
        ui.waitUntil(20_000){state.recognitionRuntime==null && !state.modelReady}
        Thread.sleep(1000)
        ui.runOnIdle{assertNull(state.recognitionRuntime);assertFalse(state.modelReady)}
        ui.onNodeWithTag("voice.record").assertExists()
        val fixture=File(inst.targetContext.getExternalFilesDir(null),"auto-ready.wav")
        require(fixture.isFile)
        ui.runOnIdle {state.changeAutomaticLoad(false);state.changeMemorySaving(true)}
        ui.runOnUiThread {state.importAudio(Uri.fromFile(fixture))}
        ui.waitUntil(90_000){!state.busy && (state.output.isNotBlank() || state.error!=null)}
        ui.runOnIdle {
            assertNull(state.error,state.error);assertEquals("tinyasr",state.recognitionBackend)
            assertTrue(state.input,state.input.isNotBlank());assertTrue(state.output,state.output.isNotBlank())
            assertFalse(state.modelReady);state.mode="text";state.input="Coffee costs five dollars."
        }
        ui.onNodeWithTag("text.prepare").assertDoesNotExist()
        ui.onNodeWithTag("text.translate").performClick()
        ui.waitUntil(90_000){!state.busy && (state.output.isNotBlank() || state.error!=null)}
        ui.runOnIdle{assertNull(state.error,state.error);assertTrue(state.output,state.output.isNotBlank());assertFalse(state.modelReady)}
        // A verified optional synthesized voice also loads on demand after background.
        ui.runOnIdle {
            state.chooseLanguage("ru",true);state.chooseLanguage("en",false)
            state.selectVoice("en","sherpa-onnx-supertonic-3-tts-int8-2026-05-11")
            state.input="Привет мир.";state.translate()
        }
        ui.waitUntil(90_000){!state.busy && (state.output.isNotBlank() || state.error!=null)}
        ui.runOnIdle{assertNull(state.error,state.error)}
        ui.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        ui.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        ui.runOnIdle{state.readText(false)}
        ui.waitUntil(45_000){!state.busy}
        ui.runOnIdle {
            assertNull(state.error,state.error);assertNotNull(state.speechRuntimeTiming)
            state.stopPlayback()
        }
    }
}
