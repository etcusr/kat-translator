package org.openoffline.translator.android

import android.net.Uri
import android.os.Build
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.openoffline.translator.android.packages.FluidExperimentPackage
import java.io.File

/** Opt-in disposable AVD only, with the verified Fluid package and no faster language-specific recognizer.
 * Optional fluidLong=1 additionally requires exact Q8 and the 64.44s test WAV. */
class FluidProductionFlowTest {
    private val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    @Test fun installedPreviewAdmitsRussianAutoButNeverManualOrUnknownLanguage() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(InstrumentationRegistry.getArguments().getString("fluidProduction")=="1")
        assumeTrue(inst.targetContext.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu")
        lateinit var state:TranslatorState
        ui.runOnIdle {
            state=ViewModelProvider(ui.activity)[TranslatorState::class.java]
            state.mode="voice";state.setHistory(false);state.changeRecordAudio(false)
            state.changeAutomaticSpeech(false);state.changeAutomaticLoad(false)
            state.changeMemorySaving(false);state.changeTwoWay(false)
            state.changeRecognitionPreference("automatic");state.selectTranslation("vox")
        }
        ui.waitUntil(120000) { state.packages.restored.value && !state.busy }
        val model=FluidExperimentPackage.ID
        ui.runOnIdle {
            assertNotNull(state.packages.installedPath(model))
            state.chooseLanguage("ru",true);state.chooseLanguage("en",false)
            assertEquals(model,state.automaticRecognitionPackage?.id)
            state.changeRecognitionPreference("whisper")
            assertEquals("whisper",state.setupRecognizer);assertNull(state.automaticRecognitionPackage)
            state.changeRecognitionPreference("automatic");state.changeTwoWay(true)
            assertNotEquals(model,state.automaticRecognitionPackage?.id)
            state.changeTwoWay(false)
            state.chooseLanguage("en",true);state.chooseLanguage("ru",false)
            assertNotEquals(model,state.automaticRecognitionPackage?.id)
            state.chooseLanguage("ru",true);state.chooseLanguage("en",false)
            assertEquals(model,state.automaticRecognitionPackage?.id)
        }
        val fixture=File(inst.targetContext.cacheDir,"fluid-production-ru.wav")
        inst.context.assets.open("media-asr-ru.fixture").use { input -> fixture.outputStream().use { input.copyTo(it) } }
        try {
            ui.runOnUiThread { state.importAudio(Uri.fromFile(fixture)) }
            ui.waitUntil(120000) { !state.busy && (state.output.isNotBlank() || state.error!=null) }
            ui.runOnIdle {
                assertNull(state.error,state.error);assertEquals(FluidExperimentPackage.BACKEND,state.recognitionBackend)
                assertTrue(state.recognitionRouteNotice.orEmpty().contains("Fluid Speech Pro"))
                assertTrue(state.input,state.input.contains("часов",true));assertTrue(state.output.isNotBlank())
                assertTrue(state.hasOriginalAudio)
            }
            if(InstrumentationRegistry.getArguments().getString("fluidLong")=="1") {
                val long=File(inst.targetContext.getExternalFilesDir(null),"fluid-long-ru.wav")
                assertTrue(long.isFile)
                ui.runOnIdle { assertNotNull(state.packages.installedPath("whisper-large-v3-turbo-q8_0")) }
                ui.runOnUiThread { state.importAudio(Uri.fromFile(long)) }
                ui.waitUntil(240000) { !state.busy && (state.output.isNotBlank() || state.error!=null) }
                ui.runOnIdle {
                    assertNull(state.error,state.error);assertEquals("whisper",state.recognitionBackend)
                    assertTrue(state.recognitionRouteNotice.orEmpty().contains("Whisper"))
                    assertTrue(state.input.isNotBlank());assertTrue(state.output.isNotBlank())
                    assertEquals(model,state.automaticRecognitionPackage?.id)
                }
                inst.sendStatus(0,android.os.Bundle().apply { putString("stream","\nFLUID_AUTO_LONG_WHISPER_PASS\n") })
            }
        }finally { ui.runOnIdle { if(state.busy)state.cancel();state.unload() };fixture.delete() }
    }
}
