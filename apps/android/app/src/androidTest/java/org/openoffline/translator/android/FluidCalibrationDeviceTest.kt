package org.openoffline.translator.android

import android.os.Build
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
        ui.waitUntil(90000) { !state.calibrating && state.currentCalibration!=null }
        ui.runOnIdle {
            val result=state.currentCalibration!!
            println("REAL_CALIBRATION_RESULT "+result)
            assertEquals(setOf(fluid,tiny),result.scores.map{it.id}.toSet())
            assertTrue(result.scores.all{it.expected==4 && it.completed==4 && it.words>0})
            assertNotNull(result.winner);assertEquals(result.winner,state.automaticRecognitionPackage?.id)
            assertEquals(result,RecognitionCalibration(inst.targetContext,state.packages).cached("ru",result.key))
            state.selectRecognition(fluid);assertEquals(fluid,state.selectedRecognition())
            state.changeRecognitionPreference("automatic");assertNull(state.selectedRecognition())
            assertEquals(result.winner,state.automaticRecognitionPackage?.id)
            state.chooseLanguage("uk",true)
        }
        ui.waitUntil(90000) { !state.calibrating && state.currentCalibration!=null }
        ui.runOnIdle {
            val result=state.currentCalibration!!
            println("REAL_CALIBRATION_UK_RESULT "+result)
            assertEquals(setOf(fluid,tiny),result.scores.map{it.id}.toSet())
            assertTrue(result.scores.all{it.expected==4 && it.completed==4 && it.words>0})
            val validator=RecognitionCalibration(inst.targetContext,state.packages)
            assertEquals(result,validator.cached("uk",result.key))
            val models=state.packages.catalog.filter{it.id in setOf(fluid,tiny)}
            assertNull(validator.run("uk",result.key,models,tiny,false,{true},{_,_->}))
            assertNull(validator.run("uk",result.key,models,tiny,false,{false},{_,_->},budget=0L))
            assertEquals(result,validator.cached("uk",result.key))
            if(result.winner!=null)assertEquals(result.winner,state.automaticRecognitionPackage?.id)
            state.changeTwoWay(true);assertNotEquals(fluid,state.automaticRecognitionPackage?.id)
        }
    }
}
