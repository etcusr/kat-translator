package org.openoffline.translator.android

import android.os.Build
import androidx.compose.ui.test.*
import androidx.lifecycle.Lifecycle
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.openoffline.translator.android.packages.FluidExperimentPackage

/** Real local speech and exact verified model packages on the disposable acceptance AVD. */
class FluidCalibrationDeviceTest {
    private val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    @Test fun calibratesInstalledModelsAndPreservesManualOverride() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(InstrumentationRegistry.getArguments().getString("fluidCalibration")=="1")
        assumeTrue(inst.targetContext.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu")
        val state=ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        // A synthetic decision oracle on actual ART (not a speech benchmark).
        val slightlySlower=CalibrationPolicy.Score("higher-quality",1,100,0,4,4,500,100)
        val slightlyFaster=CalibrationPolicy.Score("faster",2,100,0,4,4,300,100)
        assertEquals("higher-quality",CalibrationPolicy.choose(listOf(slightlyFaster,slightlySlower),"faster"))
        println("ART_QUALITY_FIRST_ORACLE PASS")
        val fluid=FluidExperimentPackage.ID
        val tiny="asr-tinyasr-en-ru-uk-v8"
        ui.waitUntil(120000){state.packages.restored.value && !state.busy}
        ui.runOnIdle {
            assertNotNull(state.packages.installedPath(tiny));assertNotNull(state.packages.installedPath(fluid))
            state.mode="voice";state.changeTwoWay(false);state.changeMemorySaving(false)
            state.changeAutomaticLoad(false);state.changeRecognitionPreference("automatic")
            state.chooseLanguage("ru",true);state.chooseLanguage("en",false)
        }
        fun openSetup() {
            ui.onNodeWithTag("toolbar.settings").performClick()
            ui.onNodeWithTag("settings.open.setup").performScrollTo().performClick()
        }
        fun closeSetup() {
            ui.onNodeWithTag("sheet.close").performClick()
            if(ui.onAllNodesWithTag("settings.open.setup").fetchSemanticsNodes().isNotEmpty())
                ui.onNodeWithTag("sheet.close").performClick()
        }
        fun assertNoMainTest() {
            ui.onNodeWithTag("voice.recognitionCurrent").assertDoesNotExist()
            ui.onNodeWithTag("fluid.voice.card").assertDoesNotExist()
            ui.onNodeWithTag("setup.recognition.calibration").assertDoesNotExist()
            ui.runOnIdle{assertFalse(state.calibrating)}
        }
        // Beyond the previous 2.5s main-workspace debounce, no real trial.
        Thread.sleep(3500)
        assertNoMainTest()
        ui.runOnIdle {
            assertEquals(0,state.calibrationRuns)
            val chosen=state.automaticRecognitionPackage?.id
            state.changeTwoWay(true);assertEquals(chosen,state.automaticRecognitionPackage?.id)
            state.changeTwoWay(false);assertEquals(chosen,state.automaticRecognitionPackage?.id)
            state.startRecognitionTestsInSetup(listOf("ru")) // no setup ownership
            assertEquals(0,state.calibrationRuns)
        }
        Thread.sleep(3500)
        ui.runOnIdle {assertEquals(0,state.calibrationRuns)}
        openSetup()
        ui.onNodeWithTag("setup.recognition.calibration").assertIsEnabled().performClick()
        ui.waitUntil(120000) { !state.calibrating && state.savedCalibration("ru")!=null }
        val ru=ui.runOnIdle {
            val result=state.savedCalibration("ru")!!
            println("REAL_CALIBRATION_RESULT "+result)
            assertEquals(setOf(fluid,tiny),result.scores.map{it.id}.toSet())
            assertTrue(result.scores.all{it.expected==4 && it.completed==4 && it.words>0})
            assertNotNull(result.winner);assertEquals(result.winner,state.automaticRecognitionPackage?.id)
            assertEquals(result,RecognitionCalibration(inst.targetContext,state.packages).cached("ru",result.key))
            result
        }
        closeSetup()
        assertNoMainTest()
        ui.runOnIdle {
            state.changeTwoWay(true);assertEquals(ru.winner,state.automaticRecognitionPackage?.id)
            assertNotNull(state.manualPair)
            state.selectRecognition(fluid);assertEquals(fluid,state.selectedRecognition())
            state.changeTwoWay(false);state.changeTwoWay(true);assertEquals(fluid,state.selectedRecognition())
            state.changeRecognitionPreference("automatic");assertNull(state.selectedRecognition())
            assertEquals(ru.winner,state.automaticRecognitionPackage?.id)
            // Text Auto is retained when Voice displays its last fixed source. It must not bypass the saved ASR profile.
            state.mode="text";state.chooseLanguage("auto",true)
            assertEquals("auto",state.currentSource)
            state.mode="voice";assertEquals("ru",state.currentSource)
            assertEquals("auto",state.source)
            assertEquals(ru.winner,state.automaticRecognitionPackage?.id)
            assertEquals(1,state.calibrationRuns)
        }
        ui.onNodeWithTag("voice.record.ru").assertExists()
        ui.onNodeWithTag("voice.record.en").assertExists()
        val files=inst.targetContext.getExternalFilesDir(null)!!
        val ruFile=java.io.File(files,"fluid-good-ru.wav")
        require(ruFile.isFile)
        val enFile=java.io.File(files,"auto-quick-en.wav")
        inst.context.assets.open("media-asr-en.fixture").use { input->enFile.outputStream().use { input.copyTo(it) } }
        fun recognize(file:java.io.File,lang:String,to:String) {
            ui.runOnIdle{state.chooseLanguage(lang,true);state.chooseLanguage(to,false)}
            ui.runOnUiThread{state.importAudio(android.net.Uri.fromFile(file))}
            ui.waitUntil(120000){!state.busy && (state.output.isNotBlank() || state.error!=null)}
            ui.runOnIdle{assertNull(state.error,state.error);assertTrue(state.input.isNotBlank());assertTrue(state.output.isNotBlank());assertEquals(lang,state.detectedSource)}
        }
        recognize(ruFile,"ru","en");recognize(enFile,"en","ru")
        ui.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        ui.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        Thread.sleep(3500)
        ui.runOnIdle{assertEquals(1,state.calibrationRuns);assertFalse(state.calibrating);assertEquals(ru,state.savedCalibration("ru"))}
        for(locale in listOf("en","ru","es","tr")) {
            ui.runOnIdle{state.changeInterfaceLanguage(locale);state.chooseLanguage("ru",true);state.chooseLanguage("en",false)}
            assertNoMainTest()
            openSetup()
            ui.onNodeWithTag("setup.recognition.calibration").assertIsEnabled()
            closeSetup()
        }
        ui.runOnIdle{assertEquals(1,state.calibrationRuns);assertNull(state.selectedRecognition());state.changeInterfaceLanguage("en")}
        enFile.delete()
    }
}
