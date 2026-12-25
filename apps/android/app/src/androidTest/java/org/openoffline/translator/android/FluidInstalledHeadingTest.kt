package org.openoffline.translator.android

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

/** Verified installed model is neutral; the real device-test choice remains distinct. */
class FluidInstalledHeadingTest {
    private val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    @Test fun verifiedInstalledModelIsNotPresentedAsRecommendedInAnyLanguage() {
        val inst=InstrumentationRegistry.getInstrumentation()
        assumeTrue(InstrumentationRegistry.getArguments().getString("fluidHeading")=="1")
        assumeTrue(inst.targetContext.packageName.endsWith(".acceptance") && Build.HARDWARE=="ranchu")
        val state=ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(120000){state.packages.restored.value && !state.busy}
        ui.runOnIdle {
            assertNotNull(state.packages.installedPath(FluidExperimentPackage.ID))
            state.mode="voice";state.changeTwoWay(false);state.changeMemorySaving(false)
            state.changeAutomaticLoad(false);state.changeRecognitionPreference("automatic")
            state.chooseLanguage("ru",true);state.chooseLanguage("en",false)
            state.changeInterfaceLanguage("en")
        }
        ui.onNodeWithTag("toolbar.settings").performClick()
        ui.onNodeWithTag("settings.open.speech").performScrollTo().performClick()
        val titles=mapOf("en" to "Fluid Speech Pro · installed","ru" to "Fluid Speech Pro · установлена",
            "es" to "Fluid Speech Pro · instalado","tr" to "Fluid Speech Pro · yüklü")
        for((lang,title) in titles) {
            ui.runOnIdle { state.changeInterfaceLanguage(lang) }
            ui.onNodeWithText(title).assertExists()
            ui.onNodeWithText(fluidRecommendationTitle(org.openoffline.translator.android.packages.PackagePhase.ABSENT,true,lang)).assertDoesNotExist()
            ui.onNodeWithTag("fluid.settings.card").assertExists()
            ui.onNodeWithTag("fluid.settings.download").assertDoesNotExist()
        }
    }
}
