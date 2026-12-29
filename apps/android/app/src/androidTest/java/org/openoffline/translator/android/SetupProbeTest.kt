package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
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
import org.openoffline.translator.inference.IndexEngine

/** Offline English AOSP acceptance image with bundled Vox and no usable GPU benchmark. */
class SetupProbeTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context = inst.targetContext
    private val ui = createEmptyComposeRule()
    @get:Rule val rule = UiTestEnvironment.wrap(ui)

    private fun assertNoGrants() {
        listOf(Manifest.permission.RECORD_AUDIO, Manifest.permission.CAMERA, Manifest.permission.POST_NOTIFICATIONS)
            .forEach { assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(it)) }
    }

    /** A disposable English AOSP profile with only bundled models, past first launch. */
    @Test fun explicitPrimarySurvivesRelaunchAutoAndMissingPair() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE == "ranchu" &&
            InstrumentationRegistry.getArguments().getString("setupPrimary") == "1")
        val prefs = context.getSharedPreferences("kat", 0)
        val keys = listOf("setup.primary", "setup.extraPrimaries", "setup.targets", "setup.recognition", "setup.speech")
        check(prefs.getBoolean("setup.completed", false) && keys.none { prefs.contains(it) })
        assertEquals(DownloadNetworkState.OFFLINE, DownloadAccess.networkState(context))
        fun launch(block: (TranslatorState) -> Unit) {
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                lateinit var state: TranslatorState
                scenario.onActivity { state = ViewModelProvider(it)[TranslatorState::class.java] }
                ui.waitUntil(60_000) { state.packages.restored.value && !state.probing && !state.busy }
                ui.runOnIdle { state.mode = "text" }
                block(state)
            }
        }
        fun openSetup(expected: String) {
            ui.onNodeWithTag("toolbar.settings").performClick()
            ui.onNodeWithTag("settings.open.setup").performScrollTo().performClick()
            ui.onNodeWithTag("setup.main").performScrollTo().assertTextContains(expected)
        }
        try {
            launch { state ->
                ui.runOnIdle {
                    assertEquals("en", state.languageSetup.primaryId)
                    assertEquals(listOf("ru"), state.languageSetup.targetIds)
                }
                openSetup("English")
                ui.onNodeWithTag("setup.main").performClick()
                ui.onNodeWithTag("setup.main.search").performScrollTo().performClick().performTextReplacement("ru")
                ui.waitUntil(5_000) { ui.onNodeWithTag("setup.main.ru").isDisplayed() }
                ui.onNodeWithTag("setup.main.ru").performClick()
                ui.waitUntil(5_000) { ui.onNodeWithTag("setup.save").isDisplayed() }
                assertFalse(prefs.contains("setup.primary"))
                ui.onNodeWithTag("setup.save").assertIsEnabled().performClick()
                ui.onNodeWithTag("sheet.close").performClick()
                ui.runOnIdle {
                    assertEquals("ru", state.languageSetup.primaryId)
                    assertEquals(listOf("en"), state.languageSetup.targetIds)
                    assertEquals(state.languageSetup, readLanguageSetup(prefs))
                    assertEquals("ru" to "en", state.source to state.target)
                    assertFalse(state.packages.states.value.values.any { it.busy })
                    state.chooseLanguage("auto", true)
                    state.chooseLanguage("fi", false)
                }
            }
            launch { state ->
                ui.runOnIdle {
                    assertEquals("auto" to "fi", state.source to state.target)
                    assertEquals("ru", state.languageSetup.primaryId)
                }
                openSetup("Russian")
                ui.onNodeWithTag("sheet.back").performClick()
                ui.onNodeWithTag("sheet.close").performClick()
                ui.runOnIdle {
                    assertEquals("auto" to "fi", state.source to state.target)
                    state.chooseLanguage("es", true)
                    assertNull(state.resolvedPairModel)
                }
                ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
                ui.onNodeWithTag("setup.main").performScrollTo().assertTextContains("Russian")
                ui.onNodeWithTag("sheet.close").performClick()
                ui.runOnIdle {
                    assertEquals("es" to "fi", state.source to state.target)
                    assertEquals("ru", readLanguageSetup(prefs).primaryId)
                    assertEquals(listOf("en"), state.languageSetup.targetIds)
                    assertFalse(state.packages.states.value.values.any { it.busy })
                }
            }
            assertNoGrants()
            inst.sendStatus(0, Bundle().apply { putString("stream", "\nKAT_PRIMARY_SAVED_OFFLINE_PASS\n") })
        } finally {
            val editor = prefs.edit()
            keys.forEach { editor.remove(it) }
            check(editor.commit())
        }
    }

    @Test fun retryKeepsDraftAndLaterAllowsOfflineText() {
        assumeTrue(context.packageName.endsWith(".acceptance") && Build.HARDWARE == "ranchu" &&
            InstrumentationRegistry.getArguments().getString("setupProbe") == "1")
        assertNoGrants()
        assertEquals(DownloadNetworkState.OFFLINE, DownloadAccess.networkState(context))
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state: TranslatorState
            scenario.onActivity { state = ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(30_000) { state.packages.restored.value && !state.probing && !state.busy }
            val saved = ui.runOnIdle { state.languageSetup }
            val model = ui.runOnIdle { state.translationModel }
            val pair = ui.runOnIdle { state.source to state.target }
            val first = ui.runOnIdle { !state.setupCompleted && state.needsFirstSetup }
            if (!first) {
                ui.onNodeWithTag("toolbar.settings").performClick()
                ui.onNodeWithTag("settings.open.setup").performScrollTo().performClick()
            }
            ui.onNodeWithTag("setup.probe").assertIsEnabled().performClick()
            ui.waitUntil(30_000) { !state.probing }
            val thermal = context.getSystemService(PowerManager::class.java).currentThermalStatus
            val gpu = IndexEngine.gpuName().isNotBlank()
            ui.runOnIdle {
                inst.sendStatus(0, Bundle().apply {
                    putString("stream", "\nfirst=$first memoryGBps=${state.deviceBandwidth} " +
                        "gpuGBps=${state.deviceGpuGbps} gpuDetected=$gpu speechGFLOPs=${state.deviceProjectionGflops} " +
                        "thermal=$thermal partial=${state.probeIncomplete}\n")
                })
                assertEquals(PlanMode.OFFLINE, state.planMode)
                assertEquals("vox", state.resolvedPairModel)
                assertTrue(state.probeIncomplete)
                assertTrue(state.deviceBandwidth > 0 && state.deviceGpuGbps <= 0 && state.deviceProjectionGflops >= 0)
            }

            val warning = ui.onNodeWithTag("setup.probe.warning")
            val reason = "Couldn’t estimate translation speed."
            val hint = "You can tap Later. The Text tab works offline with your current languages."
            warning.assertTextEquals("$reason $hint")
            // A pinned but missing Index is a route, not an installed model.
            ui.runOnIdle {
                state.selectTranslation("index")
                assertFalse(state.installed)
            }
            warning.assertTextEquals(reason)
            ui.runOnIdle { state.selectTranslation(model) }
            warning.assertTextEquals("$reason $hint")

            val primary = ui.onNodeWithTag("setup.search.primary")
            val targets = ui.onNodeWithTag("setup.search.targets")
            primary.performScrollTo().performTextReplacement("French")
            ui.onNodeWithTag("setup.primary.fr").performScrollTo().performClick()
            targets.performScrollTo().performTextReplacement("Spanish")
            ui.onNodeWithTag("setup.target.es").performScrollTo().performClick()
            val recognition = ui.onNodeWithTag("setup.recognition")
            recognition.performScrollTo().performClick()
            ui.onNodeWithTag("setup.probe").performScrollTo().performClick()
            ui.onNodeWithTag("setup.stage.status").assertIsDisplayed()
            ui.waitUntil(30_000) { !state.probing }
            ui.onNodeWithTag("setup.probe").assertIsEnabled()
            warning.assertIsDisplayed().assertTextEquals("$reason $hint")
            primary.assertTextContains("French")
            targets.assertTextContains("Spanish")
            ui.onNodeWithTag("setup.primary.fr").assertTextContains("✓")
            ui.onNodeWithTag("setup.target.es").assertTextContains("✓")
            recognition.assert(if (saved.recognition) isOff() else isOn())
            ui.onNodeWithTag("sheet.close").assertTextEquals("Later").performClick()
            if (!first) {
                ui.onNodeWithTag("settings.open.setup").assertIsDisplayed()
                ui.onNodeWithTag("sheet.close").performClick()
            }
            ui.onNodeWithTag("sheet.container").assertDoesNotExist()
            ui.runOnIdle {
                assertEquals(saved, state.languageSetup)
                assertEquals(pair, state.source to state.target)
                assertEquals(model, state.translationModel)
                assertFalse(state.packages.states.value.values.any { it.busy })
                state.setHistory(false)
            }
            ui.onNodeWithTag("mode.text").performClick()
            if (ui.runOnIdle { state.target == "en" }) ui.onNodeWithTag("language.swap").performClick()
            ui.onNodeWithTag("text.source.input").performTextReplacement("Coffee costs five dollars.")
            ui.onNodeWithTag("text.translate").assertIsEnabled().performClick()
            ui.waitUntil(60_000) { !state.busy }
            ui.onNodeWithTag("text.translation.text").assertTextEquals("Кофе стоит пять долларов.")
            assertNoGrants()
        }
    }
}
