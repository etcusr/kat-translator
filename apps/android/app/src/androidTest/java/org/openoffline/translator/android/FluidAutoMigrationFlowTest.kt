package org.openoffline.translator.android

import android.net.Uri
import android.os.Build
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.openoffline.translator.android.packages.FluidExperimentPackage
import org.openoffline.translator.android.packages.PackagePhase
import java.io.File

/** Owned, offline acceptance emulator with verified TinyASR and a local Fluid archive. */
class FluidAutoMigrationFlowTest {
    private val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    @Test fun automaticMigrationConsentAndGuardedRecognition() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(InstrumentationRegistry.getArguments().getString("fluidMigration")=="1")
        assumeTrue(inst.targetContext.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu")
        val id=FluidExperimentPackage.ID
        val tiny="asr-tinyasr-en-ru-uk-v8"
        val resumed=InstrumentationRegistry.getArguments().getString("fluidResume")=="1"
        val state=ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(120000) { state.packages.restored.value && !state.busy }
        // Keep calibration idle for the independent, provisional static-policy guard test.
        if(resumed)ui.onNodeWithTag("toolbar.settings").performClick()
        ui.runOnIdle {
            RecognitionCalibration(inst.targetContext,state.packages).clear()
            assertNotNull(state.packages.installedPath(tiny))
            if(!resumed)assertNull(state.packages.installedPath(id))
            state.mode="voice";state.setHistory(false);state.changeRecordAudio(false)
            state.changeAutomaticSpeech(false);state.changeAutomaticLoad(false)
            state.changeMemorySaving(false);state.changeTwoWay(false)
            state.changeRecognitionPreference("automatic");state.selectTranslation("vox")
            state.chooseLanguage("ru",true);state.chooseLanguage("en",false)
            if(!resumed)assertEquals(tiny,state.automaticRecognitionPackage?.id)
        }
        if(!resumed) {
        // Primary voice view offers discovery without navigating dozens of model rows.
        ui.onNodeWithTag("fluid.voice.card").assertExists()
        ui.onNodeWithTag("fluid.voice.download").performScrollTo().performClick()
        ui.onNodeWithTag("download.confirm.cancel").assertIsDisplayed().performClick()
        ui.runOnIdle { assertNull(state.packages.installedPath(id));assertFalse(state.packages.states.value[id]?.busy==true) }
        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.open.speech").performScrollTo().performClick()
        ui.onNodeWithTag("fluid.settings.download").assertExists()
        ui.onNodeWithTag("sheet.close").performClick()
        // Actual package worker/import verification while existing Auto preference stays untouched.
        val archive=File(inst.targetContext.getExternalFilesDir(null),"fluid-experiment.tar.bz2")
        assertTrue(archive.isFile)
        ui.runOnIdle { state.importPackage(id,Uri.fromFile(archive)){true} }
        ui.waitUntil(420000) { state.packages.states.value[id]?.phase in setOf(PackagePhase.INSTALLED,PackagePhase.ERROR) }
        }
        ui.runOnIdle {
            assertEquals(state.packages.states.value[id]?.message,PackagePhase.INSTALLED,state.packages.states.value[id]?.phase)
            assertEquals("automatic",state.recognitionPreference);assertNull(state.selectedRecognition())
            assertNotNull(state.packages.installedPath(tiny));assertEquals(id,state.automaticRecognitionPackage?.id)
        }
        val files=inst.targetContext.getExternalFilesDir(null)!!
        fun run(name:String,engine:String,notice:String,check:(String)->Boolean) {
            val file=File(files,name)
            assertTrue(file.isFile)
            ui.runOnUiThread { state.importAudio(Uri.fromFile(file)) }
            ui.waitUntil(180000) { !state.busy && (state.output.isNotBlank() || state.error!=null) }
            ui.runOnIdle {
                assertNull(state.error,state.error);assertEquals(engine,state.recognitionBackend)
                assertTrue(state.recognitionRouteNotice.orEmpty(),state.recognitionRouteNotice.orEmpty().contains(notice,true))
                assertTrue(state.input,check(state.input));assertTrue(state.output.isNotBlank())
            }
        }
        run("fluid-good-ru.wav",FluidExperimentPackage.BACKEND,"Fluid Speech"){it.contains("часов",true)}
        ui.runOnUiThread { state.importAudio(Uri.fromFile(File(files,"fluid-noisy-no-ru.wav"))) }
        ui.waitUntil(180000) { !state.busy && (state.output.isNotBlank() || state.error!=null) }
        ui.runOnIdle {
            println("QUIET_GUARD_RESULT backend="+state.recognitionBackend+" input="+state.input+" error="+state.error)
            if(state.error==null) {
                assertEquals("tinyasr",state.recognitionBackend);assertTrue(state.input,state.input.contains("нет",true))
                assertTrue(state.recognitionRouteNotice.orEmpty().contains("Fluid",true))
            } else {
                assertEquals(FluidExperimentPackage.BACKEND,state.recognitionBackend)
                assertTrue(state.output.isBlank());assertNotNull(state.error)
            }
        }
        run("fluid-unknown-ru.wav","tinyasr","Fluid"){it.contains("энергия",true)}
        run("fluid-long-ru.wav","tinyasr","30"){it.isNotBlank()}
        ui.runOnIdle { state.selectRecognition(id) }
        ui.runOnUiThread { state.importAudio(Uri.fromFile(File(files,"fluid-noisy-no-ru.wav"))) }
        ui.waitUntil(120000) { !state.busy && state.error!=null }
        ui.runOnIdle {
            assertEquals(FluidExperimentPackage.BACKEND,state.recognitionBackend)
            assertTrue(state.input,state.input.contains("yeah",true))
            assertTrue(state.output.isBlank());assertNotNull(state.error)
        }
        ui.runOnIdle {
            state.changeRecognitionPreference("tinyasr");assertEquals("tinyasr",state.setupRecognizer)
            state.changeRecognitionPreference("automatic");assertEquals(id,state.automaticRecognitionPackage?.id)
            state.changeTwoWay(true);assertNotEquals(id,state.automaticRecognitionPackage?.id)
            state.changeTwoWay(false);state.chooseLanguage("en",true);state.chooseLanguage("ru",false)
            assertNotEquals(id,state.automaticRecognitionPackage?.id)
        }
    }
}
