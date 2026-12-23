package org.openoffline.translator.android

import android.net.Uri
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Synthetic offline file; no microphone, network or speech playback. */
@RunWith(AndroidJUnit4::class)
class VoiceImportDirectionRetryTest {
    val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)

    @Test fun completedImportCanBeRetriedInOtherDirectionWithoutReselectingFile() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(InstrumentationRegistry.getArguments().getString("syntheticImportRetry")=="1")
        val fixture=File(inst.targetContext.cacheDir,"import-direction-retry.wav")
        inst.context.assets.open("media-asr-en.fixture").use { input -> fixture.outputStream().use { input.copyTo(it) } }
        lateinit var state:TranslatorState
        var initialized=false
        try {
            ui.runOnIdle { state=ViewModelProvider(ui.activity)[TranslatorState::class.java];initialized=true }
            ui.waitUntil(240_000) { state.packages.restored.value && !state.busy }
            ui.runOnIdle {
                assertNotNull(state.packages.installedPath("whisper-large-v3-turbo-q8_0"))
                state.mode="voice"
                state.setHistory(false);state.changeRecordAudio(false);state.changeRecordImages(false)
                state.changeAutomaticSpeech(false)
                state.selectTranslation("vox")
                state.chooseLanguage("en",true);state.chooseLanguage("ru",false)
                state.changeTwoWay(true)
                state.changeRecognitionPreference("whisper")
                state.selectRecognition("whisper-large-v3-turbo-q8_0")
            }
            ui.waitUntil(240_000) { !state.busy }
            ui.runOnIdle {
                assertNotNull(state.whisperPair)
                state.importAudio(Uri.fromFile(fixture))
            }
            ui.waitUntil(480_000) { !state.busy }
            ui.runOnIdle {
                assertNull(state.error)
                assertTrue(state.hasOriginalAudio)
                assertTrue(state.input,state.input.isNotBlank())
                assertTrue(state.output,state.output.isNotBlank())
                assertEquals("en",state.resultSource)
                assertEquals("ru",state.resultTarget)
                assertEquals("ru",state.importedRetrySource)
            }
            // Removing the synthetic input proves that the action uses the already-open recording.
            assertTrue(fixture.delete())
            ui.onNodeWithTag("voice.retryImportedAudio").performScrollTo().assertIsDisplayed().performClick()
            ui.waitUntil(480_000) { !state.busy }
            ui.runOnIdle {
                assertNull(state.error)
                assertTrue(state.input,state.input.isNotBlank())
                assertTrue(state.output,state.output.isNotBlank())
                assertEquals("ru",state.resultSource)
                assertEquals("en",state.resultTarget)
                assertEquals("en",state.source)
                assertEquals("ru",state.target)
                assertTrue(state.twoWay)
                assertTrue(state.hasOriginalAudio)
                assertNull(state.importedRetrySource)
            }
            ui.onNodeWithTag("voice.retryImportedAudio").assertDoesNotExist()
            inst.sendStatus(0,android.os.Bundle().apply {
                putString("stream","\nANDROID_IMPORT_RETRY_PASS selectedPairPreserved=true reopenedFile=false\n")
            })
        } finally {
            if(initialized)ui.runOnIdle { if(state.busy)state.cancel();state.stopPlayback() }
            fixture.delete()
        }
    }
}
