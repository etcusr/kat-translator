package org.openoffline.translator.android

import android.os.Bundle
import android.os.SystemClock
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Run on the provisioned acceptance build after setup. Does not enable networking or recording. */
@RunWith(AndroidJUnit4::class)
class DeviceProfileTest {
    @get:Rule val compose=createEmptyComposeRule()
    @Test fun visibleStagesAndCachedSelection() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("dialogFixtures")=="1")
        var saved:Float?=null
        repeat(2) { iteration ->
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                lateinit var state: TranslatorState
                scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
                assertFalse(compose.runOnIdle { state.probing })
                compose.waitUntil(60000) { !state.busy && state.packages.restored.value }
                if(iteration==1) {
                    assertEquals(saved,compose.runOnIdle { state.deviceProjectionGflops })
                    return@use
                }
                val choice=compose.runOnIdle { state.recognitionPreference to state.translationModel }
                compose.openModels()
                compose.onNodeWithTag("models.languageSetup").performClick()
                compose.onNodeWithTag("setup.stage.2").assertIsDisplayed().performClick()
                val begin=SystemClock.elapsedRealtime()
                compose.onNodeWithTag("setup.probe").assertIsDisplayed().performClick()
                compose.onNodeWithTag("setup.stage.status").assertIsDisplayed()
                val observed=linkedSetOf<DeviceStage>()
                compose.waitUntil(20000) {
                    observed.add(state.deviceStage)
                    !state.probing
                }
                val elapsed=SystemClock.elapsedRealtime()-begin
                compose.onNodeWithTag("setup.recommendation").assertIsDisplayed()
                compose.runOnIdle { assertFalse("warmup hides the wizard", state.busy) }
                compose.runOnIdle {
                    assertEquals(DeviceStage.entries.toList(),observed.toList())
                    assertEquals(choice,state.recognitionPreference to state.translationModel)
                    assertFalse(state.probeIncomplete)
                    assertTrue(state.deviceProjectionGflops>=0)
                    saved=state.deviceProjectionGflops
                }
                inst.sendStatus(0,Bundle().apply {
                    putString("stream","\nKAT,profile,$elapsed,$saved,${observed.joinToString("+")}\n")
                })
            }
        }
    }
}
