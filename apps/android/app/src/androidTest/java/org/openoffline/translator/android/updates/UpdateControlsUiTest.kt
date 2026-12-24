package org.openoffline.translator.android.updates

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.android.LocalUiLanguage

/** Real release controls rendered in a separate test-only Compose fixture, without touching live updates. */
@RunWith(AndroidJUnit4::class)
class UpdateControlsUiTest {
    @get:Rule val ui = createComposeRule()

    @Test fun manualCheckNotesDownloadCancelAndInstallAreSeparate() {
        val inst = InstrumentationRegistry.getInstrumentation()
        assumeTrue(android.os.Build.HARDWARE == "ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticAppUpdate") == "1")
        val release = UpdateRelease("0.7.2", 32, 31, 550_000_000, "a".repeat(64),
            mapOf("en" to "Offline performance improvements."))
        var state by mutableStateOf(UpdateState())
        var automatic by mutableStateOf(UpdateCadence.automaticEnabled(null))
        var installTaps = 0
        var confirmTaps = 0
        ui.setContent {
            CompositionLocalProvider(LocalUiLanguage provides "en") {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    UpdateSettingsContent(state, automatic, { automatic = it },
                        { state = UpdateState(UpdatePhase.Available, release) },
                        { state = UpdateState(UpdatePhase.Downloading, release, 275_000_000) },
                        { installTaps++; state = UpdateState(UpdatePhase.AwaitingConfirmation, release, confirmationReady = true) },
                        { confirmTaps++; state = UpdateState(UpdatePhase.Installing, release) },
                        { state = UpdateState(UpdatePhase.Available, release) })
                }
            }
        }
        ui.onNodeWithTag("updates.automatic").assertIsOn()
        ui.onNodeWithTag("updates.automatic").performClick().assertIsOff()
        // Opting out of periodic checks never hides manual checking.
        ui.onNodeWithTag("updates.check").assertExists()
        ui.onNodeWithTag("updates.download").assertDoesNotExist()
        ui.onNodeWithTag("updates.install").assertDoesNotExist()
        ui.onNodeWithTag("updates.check").performScrollTo().performClick()
        ui.onNodeWithText("Offline performance improvements.").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("New version 0.7.2 (32)").assertExists()
        ui.onNodeWithTag("updates.download").performScrollTo().performClick()
        ui.onNodeWithText("Downloading update: 50%").assertExists()
        ui.onNodeWithTag("updates.install").assertDoesNotExist()
        ui.onNodeWithTag("updates.cancel").performScrollTo().performClick()
        ui.runOnIdle { assertEquals(UpdatePhase.Available, state.phase); assertEquals(0, installTaps) }
        ui.runOnIdle { state = UpdateState(UpdatePhase.Ready, release, release.size) }
        ui.onNodeWithTag("updates.install").performScrollTo().performClick()
        ui.runOnIdle { assertEquals(1, installTaps); assertEquals(0, confirmTaps) }
        ui.onNodeWithTag("updates.confirm").performScrollTo().performClick()
        ui.runOnIdle { assertEquals(1, confirmTaps); assertEquals(UpdatePhase.Installing, state.phase) }
        ui.runOnIdle { state = UpdateState(UpdatePhase.Failed, release, failure = UpdateFailure.Integrity) }
        ui.onNodeWithText("The update failed integrity or signature verification. Installation was blocked.").performScrollTo().assertIsDisplayed()
        ui.onNodeWithTag("updates.install").assertDoesNotExist()
    }

    @Test fun offerCardDismissAndDetailsAreExplicitActions() {
        val inst = InstrumentationRegistry.getInstrumentation()
        assumeTrue(android.os.Build.HARDWARE == "ranchu" &&
            inst.targetContext.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticAppUpdate") == "1")
        val first = UpdateRelease("0.7.2", 32, 31, 550_000_000, "a".repeat(64), mapOf("en" to "Updates."))
        var offer by mutableStateOf<UpdateRelease?>(first)
        var details = 0
        var later = 0
        ui.setContent {
            CompositionLocalProvider(LocalUiLanguage provides "en") {
                offer?.let { UpdateOfferContent(it, { details++; offer = null }, { later++; offer = null }) }
            }
        }
        ui.onNodeWithTag("updates.offer").assertIsDisplayed()
        ui.onNodeWithText("Kat 0.7.2 is available").assertExists()
        ui.runOnIdle { assertEquals(0, details); assertEquals(0, later) }
        ui.onNodeWithTag("updates.offer.later").performClick()
        ui.onNodeWithTag("updates.offer").assertDoesNotExist()
        ui.runOnIdle { assertEquals(0, details); assertEquals(1, later); offer = first.copy(version = "0.7.3", versionCode = 33) }
        ui.onNodeWithText("Kat 0.7.3 is available").assertExists()
        ui.onNodeWithTag("updates.offer.details").performClick()
        ui.onNodeWithTag("updates.offer").assertDoesNotExist()
        ui.runOnIdle { assertEquals(1, details); assertEquals(1, later) }
    }

}
