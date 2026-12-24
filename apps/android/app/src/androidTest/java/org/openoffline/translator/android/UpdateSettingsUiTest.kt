package org.openoffline.translator.android

import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class UpdateSettingsUiTest {
    private val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun updaterOnlyAppearsInDirectAppAndDefaultCheckIsOn() {
        val inst = InstrumentationRegistry.getInstrumentation()
        assumeTrue(android.os.Build.HARDWARE == "ranchu" && InstrumentationRegistry.getArguments().getString("syntheticAppUpdate") == "1")
        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.open.about").performScrollTo().performClick()
        if (inst.targetContext.packageName.endsWith(".acceptance")) {
            ui.onNodeWithTag("updates.check").assertDoesNotExist()
        } else {
            ui.onNodeWithTag("updates.check").performScrollTo().assertIsDisplayed()
            ui.onNodeWithTag("updates.automatic").performScrollTo().assertIsOn()
            ui.onNodeWithTag("updates.install").assertDoesNotExist()
        }
        // No network access or real installation is initiated here.
    }
}
