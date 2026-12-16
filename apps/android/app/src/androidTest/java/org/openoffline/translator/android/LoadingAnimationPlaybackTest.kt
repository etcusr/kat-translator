package org.openoffline.translator.android
import android.graphics.Bitmap
import androidx.activity.compose.setContent
import androidx.compose.ui.graphics.asAndroidBitmap
import java.io.File
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.lifecycle.ViewModelProvider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
@RunWith(AndroidJUnit4::class)
class LoadingAnimationPlaybackTest {
    val ui=createAndroidComposeRule<MainActivity>()
    @get:Rule val environment=UiTestEnvironment.wrap(ui)
    @Test fun initialCheckHasAMarkAndStatusWithoutBlockingTranslation() {
        val state=ViewModelProvider(ui.activity)[TranslatorState::class.java]
        val checking=androidx.compose.runtime.mutableStateOf(true)
        ui.mainClock.autoAdvance=false
        try {
            ui.runOnUiThread { ui.activity.setContent {
                MaterialTheme(colorScheme=darkColorScheme()) { Processing(state,checkingPackages=checking.value) }
            } }
            ui.mainClock.advanceTimeBy(100)
            ui.onNodeWithTag("models.mark").assertIsDisplayed()
            ui.onNodeWithTag("processing.status").assertIsDisplayed()
            ui.onNodeWithTag("processing.cancel").assertDoesNotExist()
            ui.onNodeWithTag("models.firstVerificationHint").assertDoesNotExist()
            val picture=ui.onNodeWithTag("processing.overlay").captureToImage().asAndroidBitmap()
            File(ui.activity.getExternalFilesDir(null),"kat-brand.png").outputStream().use {
                picture.compress(Bitmap.CompressFormat.PNG,100,it)
            }
            ui.runOnUiThread { checking.value=false }
            ui.mainClock.advanceTimeBy(100)
            ui.onNodeWithTag("processing.cancel").assertHasClickAction()
            ui.onNodeWithTag("models.mark").assertDoesNotExist()
        } finally { ui.mainClock.autoAdvance=true }
    }
    @Test fun processingShowsStatusAndCancelWithoutClips() {
        val state=ViewModelProvider(ui.activity)[TranslatorState::class.java]
        ui.runOnUiThread { ui.activity.setContent { MaterialTheme(colorScheme=darkColorScheme()) { Processing(state,checkingPackages=false) } } }
        ui.onNodeWithTag("processing.animation").assertDoesNotExist()
        ui.onNodeWithTag("processing.status").assertExists()
        ui.onNodeWithTag("processing.cancel").assertHasClickAction()
        assertFalse(ui.activity.assets.list("")!!.any { it.endsWith(".mp4") || it=="loading-animations.json" })
    }
}
