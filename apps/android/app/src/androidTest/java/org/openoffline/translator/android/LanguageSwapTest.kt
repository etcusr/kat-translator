package org.openoffline.translator.android

import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.ExternalResource
import org.junit.rules.RuleChain
import org.junit.runner.RunWith
import org.openoffline.translator.android.packages.RecognitionRouting
import java.io.File

/** Real installed speech and translation packages. No microphone, network or translation history. */
@RunWith(AndroidJUnit4::class)
class LanguageSwapTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(RuleChain.outerRule(object : ExternalResource() {
        override fun before() {
            assumeTrue(inst.targetContext.packageName.endsWith(".acceptance"))
            val prefs = inst.targetContext.getSharedPreferences("kat", 0)
            assumeTrue(prefs.getString("chatgpt.mode", "OFFLINE") == "OFFLINE")
            check(prefs.edit().putString("source", "ru").putString("target", "en")
                .putString("manualSource", "ru").putBoolean("dialog.twoWay", false)
                .putBoolean("automaticModelLoad", true).putBoolean("memorySaving", false)
                .putString("recognitionPreference", "automatic").remove("recognitionModel")
                .putBoolean("setup.asrPolicy", true).putString("translationModel", AUTO_TRANSLATION)
                .remove("unfinishedAutomaticModelLoad").commit())
        }
    }).around(ui))

    private fun report(message: String) {
        inst.sendStatus(0, Bundle().apply { putString("stream", "\nKAT_SWAP $message\n") })
    }

    private fun prepared(): TranslatorState {
        val state = ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(60_000) { state.packages.restored.value && !state.busy && (state.voiceReady || state.error != null) }
        ui.runOnIdle {
            assertNull(state.error)
            assertTrue(state.voiceReady)
            assertTrue(state.recognitionLoads > 0)
            assertTrue(state.automaticRecognitionPackage?.supports("en") == true)
        }
        return state
    }

    @Test fun chooseFromListsWithAutomaticLoadingOff() {
        val state = prepared()
        val loads = ui.runOnIdle { state.changeAutomaticLoad(false); state.recognitionLoads }
        for ((side, expected) in listOf("source" to "en", "target" to "ru")) {
            ui.onNodeWithTag("language.$side").performClick()
            ui.onNodeWithTag("language.list").performScrollToNode(hasTestTag("language.row.en"))
            ui.onNodeWithTag("language.row.en").performClick()
            ui.runOnIdle {
                assertEquals(expected, state.currentSource)
                assertFalse(state.busy)
                assertTrue(state.voiceReady)
                assertEquals(loads, state.recognitionLoads)
            }
            ui.onNodeWithTag("voice.prepare").assertDoesNotExist()
            ui.onNodeWithTag("voice.record").assertIsDisplayed()
        }
        // Real memory pressure must still revoke readiness, even for the same pair.
        ui.runOnIdle { state.trimMemory() }
        ui.waitUntil(10_000) { state.recognitionRuntime == null }
        ui.onNodeWithTag("language.swap").performClick()
        ui.runOnIdle { assertFalse(state.voiceReady) }
        ui.onNodeWithTag("voice.record").assertDoesNotExist()
    }

    @Test fun savingMemoryKeepsTheSharedPackButNotADifferentPack() {
        val state = prepared()
        ui.runOnIdle {
            state.changeAutomaticLoad(false)
            state.changeMemorySaving(true)
            state.changeRecognitionPreference("tinyasr")
            state.prepare()
        }
        ui.waitUntil(30_000) { !state.busy }
        val loads = ui.runOnIdle {
            assertNull(state.error)
            assertFalse(state.modelReady)
            assertTrue(state.voiceReady)
            state.recognitionLoads
        }
        ui.onNodeWithTag("language.swap").performClick()
        ui.onNodeWithTag("voice.prepare").assertDoesNotExist()
        ui.onNodeWithTag("voice.record").assertIsDisplayed()
        ui.runOnIdle {
            assertEquals(loads, state.recognitionLoads)
            assertFalse(state.modelReady)
            state.chooseLanguage("fr", true)
            assertFalse(state.recognitionReady)
            assertFalse(state.voiceReady)
        }
        ui.waitUntil(10_000) { state.recognitionRuntime == null }
    }

    @Test fun explicitWhisperSurvivesDirectionChange() {
        val state = prepared()
        assumeTrue(state.packages.installedPath(RecognitionRouting.requiredId("auto")) != null)
        ui.runOnIdle { state.changeRecognitionPreference("whisper") }
        ui.waitUntil(60_000) { !state.busy && (state.voiceReady || state.error != null) }
        val loads = ui.runOnIdle { assertNull(state.error); state.recognitionLoads }
        ui.onNodeWithTag("language.swap").performClick()
        ui.runOnIdle {
            assertEquals("en", state.currentSource)
            assertTrue(state.voiceReady)
            assertFalse(state.preparingModel)
            assertEquals(loads, state.recognitionLoads)
            report("Whisper runtime=${state.recognitionRuntime} reloads=${state.recognitionLoads - loads}")
        }
    }

    @Test fun recordedFixturesUseTheNewDirectionWithoutAnotherLoad() {
        val state = prepared()
        val loads = ui.runOnIdle {
            state.setHistory(false)
            state.changeRecordAudio(false)
            state.changeAutomaticSpeech(false)
            state.recognitionLoads
        }
        for (from in listOf("en", "ru")) {
            val to = if (from == "ru") "en" else "ru"
            ui.onNodeWithTag("language.swap").performClick()
            ui.onNodeWithTag("voice.record").assertIsDisplayed()
            val clip = File.createTempFile("swap-$from-", ".wav", inst.targetContext.cacheDir)
            try {
                inst.context.assets.open("media-asr-$from.fixture").use { input ->
                    clip.outputStream().use { input.copyTo(it) }
                }
                ui.runOnIdle { state.importAudio(Uri.fromFile(clip)) }
                ui.waitUntil(60_000) { !state.busy }
                ui.runOnIdle {
                    assertNull(state.error)
                    assertEquals(from, state.resultSource)
                    assertEquals(to, state.resultTarget)
                    assertTrue(state.input.isNotBlank())
                    assertTrue(state.output.isNotBlank())
                    assertTrue(state.output.any { if (to == "ru") it in 'А'..'я' else it in 'a'..'z' })
                    report("fixture $from->$to backend=${state.recognitionBackend} ready=${state.voiceReady} reloads=${state.recognitionLoads - loads}")
                    assertEquals(loads, state.recognitionLoads)
                }
            } finally { clip.delete() }
        }
    }

    @Test fun repeatedSwapsReuseLoadedSpeechAndKeepMicrophone() {
        val state = prepared()
        val runtime = ui.runOnIdle { state.recognitionRuntime }
        val loads = ui.runOnIdle { state.recognitionLoads }
        val initialPreparation = ui.runOnIdle { state.preparationSeconds }
        report("initial mt=${state.effectiveModel} asr=$runtime loads=$loads")
        val times = mutableListOf<Long>()
        repeat(4) { turn ->
            val start = SystemClock.elapsedRealtime()
            ui.onNodeWithTag("language.swap").performClick()
            ui.waitUntil(30_000) { !state.busy && (state.voiceReady || state.error != null) }
            times += SystemClock.elapsedRealtime() - start
            ui.runOnIdle {
                assertNull(state.error)
                assertEquals(if (turn % 2 == 0) "en" else "ru", state.currentSource)
                assertEquals(if (turn % 2 == 0) "ru" else "en", state.target)
                assertTrue(state.voiceReady)
                assertEquals(runtime, state.recognitionRuntime)
            }
            ui.onNodeWithTag("voice.record").assertIsDisplayed()
            ui.onNodeWithTag("voice.prepare").assertDoesNotExist()
        }
        report("four swaps ms=$times reloads=${state.recognitionLoads - loads}")
        assertEquals(loads, state.recognitionLoads)
        assertEquals(initialPreparation, state.preparationSeconds)
        ui.runOnIdle {
            state.trimMemory()
            state.tryAutomaticPrepare()
            assertFalse(state.busy)
            assertFalse(state.recognitionReady)
        }
    }
}
