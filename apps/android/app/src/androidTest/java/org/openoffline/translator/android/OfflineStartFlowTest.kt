package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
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

/** Synthetic transport changes exercise the actual dialog without starting any connection. */
@RunWith(AndroidJUnit4::class)
class DownloadConfirmationTest {
    @get:Rule val ui = createComposeRule()

    @Test fun reconnectNeedsATapAndMeteredConsentDoesNotCarryAcrossNetworks() {
        val network = mutableStateOf(DownloadNetworkState.OFFLINE)
        val downloads = mutableListOf<Boolean>()
        var settings = 0
        var refresh = 0
        ui.setContent {
            DownloadConfirmation(network.value, 1024, false,
                openSettings = { settings++; false }, refresh = { refresh++ },
                dismiss = {}, download = { downloads.add(it) })
        }
        ui.onNodeWithTag("download.confirm.cellular").assertDoesNotExist()
        ui.onNodeWithTag("download.confirm.start").assertDoesNotExist()
        ui.onNodeWithTag("download.confirm.network").assertTextEquals("Network settings").performClick()
        ui.onNodeWithTag("download.confirm.network").assertTextEquals("Check again").performClick()
        ui.runOnIdle {
            assertEquals(1, settings)
            assertEquals(1, refresh)
            network.value = DownloadNetworkState.CELLULAR
        }
        ui.onNodeWithTag("download.confirm.start").assertIsNotEnabled()
        ui.onNodeWithTag("download.confirm.cellular").assertIsOff().performClick()
        ui.onNodeWithTag("download.confirm.start").assertIsEnabled()
        ui.runOnIdle { network.value = DownloadNetworkState.UNKNOWN }
        ui.onNodeWithTag("download.confirm.start").assertDoesNotExist()
        ui.runOnIdle { network.value = DownloadNetworkState.EXPENSIVE }
        ui.onNodeWithTag("download.confirm.cellular").assertIsOff()
        ui.onNodeWithTag("download.confirm.start").assertIsNotEnabled()
        ui.runOnIdle { network.value = DownloadNetworkState.WIFI }
        ui.onNodeWithTag("download.confirm.cellular").assertDoesNotExist()
        ui.onNodeWithText("Download without unmetered Wi-Fi").assertDoesNotExist()
        ui.runOnIdle { assertTrue(downloads.isEmpty()) }
        ui.onNodeWithTag("download.confirm.start").assertIsEnabled().performClick()
        ui.runOnIdle { assertEquals(listOf(false), downloads) }
    }
}

/** Opt in only on a disconnected acceptance emulator with packages missing from the setup plan. */
@RunWith(AndroidJUnit4::class)
class OfflineStartFlowTest {
    private val ui = createEmptyComposeRule()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun offlineDownloadCanBeCancelledAndRetriedWithoutPermissions() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        assumeTrue(context.packageName.endsWith(".acceptance"))
        assumeTrue(InstrumentationRegistry.getArguments().getString("offlineSetup") == "1")
        assertEquals(DownloadNetworkState.OFFLINE, DownloadAccess.networkState(context))
        val cellular = DownloadAccess.allowCellular(context)
        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            lateinit var state: TranslatorState
            scenario.onActivity { state = ViewModelProvider(it)[TranslatorState::class.java] }
            ui.waitUntil(60_000) { state.packages.restored.value }
            if (ui.runOnIdle { state.setupCompleted || !state.needsFirstSetup }) {
                ui.onNodeWithTag("toolbar.settings").performClick()
                ui.onNodeWithTag("settings.open.setup").performClick()
            }
            ui.waitUntil(90_000) { ui.onAllNodesWithTag("setup.download").fetchSemanticsNodes().isNotEmpty() }
            val plan = ui.runOnIdle { state.languageSetup }
            val model = ui.runOnIdle { state.resolvedPairModel }
            repeat(2) { attempt ->
                assertEquals(DownloadNetworkState.OFFLINE, DownloadAccess.networkState(context))
                ui.onNodeWithTag("setup.download").assertIsEnabled().performClick()
                ui.onNodeWithTag("download.confirm.network").assertIsDisplayed()
                if (attempt == 0) scenario.recreate()
                ui.onNodeWithTag("download.confirm.bytes").assertIsDisplayed()
                ui.onNodeWithTag("download.confirm.start").assertDoesNotExist()
                ui.onNodeWithTag("download.confirm.cellular").assertDoesNotExist()
                ui.onNodeWithTag("download.confirm.cancel").performClick()
                ui.onNodeWithTag("setup.download").assertIsDisplayed().assertIsEnabled()
                ui.runOnIdle {
                    assertEquals(plan, state.languageSetup)
                    assertEquals(model, state.resolvedPairModel)
                    assertFalse(state.packages.states.value.values.any { it.busy })
                }
                assertEquals(cellular, DownloadAccess.allowCellular(context))
                for (permission in listOf(Manifest.permission.CAMERA, Manifest.permission.RECORD_AUDIO,
                    Manifest.permission.POST_NOTIFICATIONS)) {
                    assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(permission))
                }
            }
        }
    }
}
