package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Debug
import android.os.Process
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
import org.openoffline.translator.android.packages.DownloadAccess
import org.openoffline.translator.android.packages.DownloadNetworkState
import org.openoffline.translator.android.packages.PackageCatalog

/** Each phase runs in a separate process on a dedicated emulator. Persist choices via the UI. */
@RunWith(AndroidJUnit4::class)
class ColdOfflineModelTest {
    @get:Rule val ui = createEmptyComposeRule()
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private lateinit var state: TranslatorState
    private fun report(line: String) = instrumentation.sendStatus(0, Bundle().apply {
        putString("stream", "\nOffline model $line\n")
    })

    @Test fun explicitSelectionAndTextInBothDirections() {
        val phase = InstrumentationRegistry.getArguments().getString("memoryTrial")
        assumeTrue(phase in setOf("set-normal", "normal", "set-saving", "saving", "toggle", "manual"))
        val context = instrumentation.targetContext
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE == "ranchu")
        assertEquals(DownloadNetworkState.OFFLINE, DownloadAccess.networkState(context))
        val launch = requireNotNull(context.packageManager.getLaunchIntentForPackage(context.packageName))
        ActivityScenario.launch<MainActivity>(launch).use { scenario ->
            scenario.onActivity { state = ViewModelProvider(it)[TranslatorState::class.java] }
            val packages = state.packages
            try {
                ui.waitUntil(5_000) { packages.restored.value }
                ui.onNodeWithTag("toolbar.settings").assertIsDisplayed()
            } finally {
                report("phase=$phase restored=${packages.restored.value} restoreMs=${(packages.restorationSeconds * 1000).toLong()} " +
                    "full=${packages.startupFullVerifications} cached=${packages.startupCachedPackages} " +
                    "processToCheckMs=${SystemClock.elapsedRealtime() - Process.getStartElapsedRealtime()}")
            }
            assertNotNull(packages.installedPath(PackageCatalog.VOX_ID))
            ui.waitUntil(30_000) { !state.probing && !state.busy }
            ui.runOnIdle {
                assertTrue("Dismiss first setup before this test", state.setupCompleted)
                assertFalse(state.planEnabled)
                assertTrue(state.twoWay)
                assertEquals(setOf("en", "ru"), setOf(state.source, state.target))
            }
            when (phase) {
                "set-normal", "set-saving" -> configure(phase == "set-saving")
                "toggle" -> toggleDuringSaving()
                "manual" -> manualPreparation()
                else -> compare(phase == "saving")
            }
            for (permission in listOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO, Manifest.permission.POST_NOTIFICATIONS)) {
                assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
            }
        }
    }

    private fun deviceSettings() {
        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.open.device").performScrollTo().performClick()
    }

    private fun configure(saving: Boolean) {
        ui.openModels()
        val selection = "model.select." + PackageCatalog.VOX_ID
        ui.onNodeWithTag("models.list").performScrollToNode(hasTestTag(selection))
        ui.onNodeWithTag(selection).performClick().assertIsSelected()
        ui.onNodeWithTag("sheet.close").performClick()
        deviceSettings()
        if (ui.runOnIdle { state.memorySaving != saving }) ui.onNodeWithTag("settings.memorySaving").performClick()
        if (ui.runOnIdle { !state.automaticLoad }) ui.onNodeWithTag("settings.automaticModelLoad").performClick()
        ui.onNodeWithTag("sheet.close").performClick()
        ui.runOnIdle { assertSelection(saving) }
        report("configured manual VoxNexus saving=$saving automaticLoad=true")
    }

    private fun assertSelection(saving: Boolean) {
        assertEquals("vox", state.translationModel)
        assertEquals("vox", state.resolvedPairModel)
        assertTrue(state.automaticLoad)
        assertEquals(saving, state.memorySaving)
    }

    private fun toggleDuringSaving() {
        ui.runOnIdle { assertSelection(true) }
        ui.onNodeWithTag("mode.text").performClick()
        ui.runOnIdle { assertFalse(state.automaticSpeech); assertEquals(0, state.voxLoadCount) }
        deviceSettings()
        val automatic = ui.onNodeWithTag("settings.automaticModelLoad")
        automatic.assertIsOn().performClick().assertIsOff().performClick()
        ui.waitUntil(30_000) { !state.busy }
        ui.runOnIdle {
            report("automatic off/on while saving, loads before Translate=${state.voxLoadCount} ready=${state.modelReady}")
            assertSelection(true)
            assertEquals("Enabling automatic load while saving must not load and discard the model", 0, state.voxLoadCount)
            assertFalse(state.modelReady)
        }
    }

    private fun manualPreparation() {
        ui.runOnIdle { assertSelection(true) }
        deviceSettings()
        ui.onNodeWithTag("settings.automaticModelLoad").assertIsOn().performClick()
        ui.onNodeWithTag("settings.memorySaving").assertIsOn().performClick()
        ui.onNodeWithTag("sheet.close").performClick()
        ui.onNodeWithTag("mode.text").performClick()
        ui.onNodeWithTag("text.prepare").assertDoesNotExist()
        ui.onNodeWithTag("text.source.input").performTextReplacement("Coffee costs five dollars.")
        ui.onNodeWithTag("text.translate").performClick()
        ui.waitUntil(30_000) { !state.busy && state.modelReady }
        ui.runOnIdle { assertEquals(1, state.voxLoadCount) }
        deviceSettings()
        ui.onNodeWithTag("settings.memorySaving").assertIsOff().performClick()
        ui.waitUntil(5_000) { !state.modelReady }
        ui.onNodeWithTag("settings.automaticModelLoad").assertIsOff().performClick()
        ui.onNodeWithTag("sheet.close").performClick()
        ui.onNodeWithTag("text.prepare").assertDoesNotExist()
        ui.onNodeWithTag("text.translate").assertIsDisplayed()
        ui.runOnIdle {
            assertSelection(true)
            assertEquals(1, state.voxLoadCount)
            assertFalse(state.modelReady)
        }
        report("lazy translation retained VoxNexus once; saving released it; no Prepare button")
    }

    private fun compare(saving: Boolean) {
        ui.runOnIdle { assertSelection(saving) }
        val memoryAtStart = Debug.getPss()
        ui.onNodeWithTag("mode.text").performClick()
        ui.waitUntil(30_000) { !state.busy && (saving || state.modelReady || state.error != null) }
        ui.runOnIdle {
            assertFalse("Keep audio off", state.automaticSpeech)
            assertNull(state.error)
            assertEquals(if (saving) 0 else 1, state.voxLoadCount)
            assertEquals(!saving, state.modelReady)
        }
        ui.onNodeWithTag("text.prepare").assertDoesNotExist()
        report("saving=$saving idlePssKiB=$memoryAtStart textPssKiB=${Debug.getPss()} beforeTranslateLoads=${state.voxLoadCount}")
        val en = "Coffee costs five dollars."
        val ru = "Кофе стоит пять долларов."
        listOf(en to ru, ru to en, en to ru, ru to en).forEachIndexed { index, (source, expected) ->
            ui.onNodeWithTag("text.source.input").performScrollTo().performTextReplacement(source)
            val previous = ui.runOnIdle { state.output }
            val button = ui.onNodeWithTag("text.translate")
            button.assertIsDisplayed().assertIsEnabled()
            val start = SystemClock.elapsedRealtime()
            button.performClick()
            ui.runOnIdle {
                assertTrue("Translate tap did not start a new request", state.busy || previous != state.output || state.error != null)
            }
            ui.waitUntil(30_000) { !state.busy }
            val elapsed = SystemClock.elapsedRealtime() - start
            ui.runOnIdle {
                assertNull(state.error)
                assertEquals(expected, state.output)
                assertSelection(saving)
                assertEquals(!saving, state.modelReady)
                assertEquals(if (saving) index + 1 else 1, state.voxLoadCount)
                val field = TranslatorState::class.java.getDeclaredField("translationResources").apply { isAccessible = true }
                val resources = field.get(state) as TranslationResources<*, *>
                assertEquals(!saving, resources.vox != null)
                assertEquals(!saving, resources.voxLease != null)
                assertNull(resources.index)
                assertNull(resources.indexLease)
            }
            report("saving=$saving request=${index + 1} direction=${if (index % 2 == 0) "en-ru" else "ru-en"} " +
                "tapToResultMs=$elapsed loads=${state.voxLoadCount} retained=${state.modelReady} pssKiB=${Debug.getPss()}")
        }
    }
}
