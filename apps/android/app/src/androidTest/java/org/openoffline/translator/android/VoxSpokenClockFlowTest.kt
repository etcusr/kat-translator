package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createEmptyComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.openoffline.translator.android.packages.DownloadAccess
import org.openoffline.translator.android.packages.DownloadNetworkState

/** Real local Vox, source editing and ordinary Translate control on a disposable emulator. */
class VoxSpokenClockFlowTest {
    private val inst=InstrumentationRegistry.getInstrumentation()
    private val context=inst.targetContext
    private val ui=createEmptyComposeRule()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)

    @Test fun englishClockKeepsOriginalAndCorrectHour() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu" &&
            InstrumentationRegistry.getArguments().getString("syntheticClock")=="1")
        assertEquals(DownloadNetworkState.OFFLINE,DownloadAccess.networkState(context))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state:TranslatorState
            scenario.onActivity { state=ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value && !state.busy }
            ui.runOnIdle {
                assertTrue(state.setupCompleted)
                state.changeTwoWay(false)
                state.chooseLanguage("ru",true)
                state.chooseLanguage("en",false)
                state.selectTranslation("vox")
                state.setHistory(false);state.changeRecordAudio(false);state.changeRecordImages(false)
            }
            ui.onNodeWithTag("mode.text").performClick()
            ui.runOnIdle { state.changeAutomaticSpeech(false) }
            for ((source,time) in listOf(
                "Я буду занят до половины третьего." to "2:30",
                "Том приехал около половины третьего." to "2:30",
                "Том приехал полчетвёртого." to "3:30",
                "Мне надо быть дома не позднее половины третьего." to "2:30",
                "Не приходите раньше половины пятого вечера." to "16:30"
            )) {
                ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
                val previous=ui.runOnIdle { state.output }
                ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
                ui.waitUntil(45_000) { !state.busy && state.output != previous && state.output.isNotBlank() }
                ui.runOnIdle {
                    assertNull(state.error)
                    assertTrue(state.output,state.output.contains(time))
                    assertEquals(source,state.input)
                }
                inst.sendStatus(2,Bundle().apply { putString("stream","\nCLOCK_FLOW_PASS expected=$time sourcePreserved=true\n") })
            }
            ui.runOnIdle { state.swap() }
            for ((source,time) in listOf(
                "Do not arrive before half past four in the afternoon." to "16:30",
                "The bus leaves at half past seven in the evening." to "19:30"
            )) {
                ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
                val previous=ui.runOnIdle { state.output }
                ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
                ui.waitUntil(45_000) { !state.busy && state.output != previous && state.output.isNotBlank() }
                ui.runOnIdle {
                    assertNull(state.error)
                    assertTrue(state.output,state.output.contains(time))
                    assertEquals(source,state.input)
                }
                inst.sendStatus(2,Bundle().apply { putString("stream","\nCLOCK_DAYPART_FLOW_PASS expected=$time sourcePreserved=true\n") })
            }
        }
        for (permission in listOf(Manifest.permission.CAMERA,Manifest.permission.RECORD_AUDIO)) {
            assertEquals(PackageManager.PERMISSION_DENIED,context.checkSelfPermission(permission))
        }
    }
}
