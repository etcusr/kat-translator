package org.openoffline.translator.android

import android.graphics.Bitmap
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import java.io.File

/** Drive the same controls as Voice from synthetic RMS and VAD results. Never start the recorder. */
class RecordingFeedbackTest {
    @get:Rule val ui = createComposeRule()
    private val activity = mutableStateOf<MicrophoneActivity?>(MicrophoneActivity.quiet)
    private val paused = mutableStateOf(false)
    private val actions = mutableListOf<String>()

    private fun mount(language: String, scale: Float) {
        ui.setContent {
            CompositionLocalProvider(LocalUiLanguage provides language,
                LocalDensity provides Density(LocalDensity.current.density, fontScale = scale)) {
                MaterialTheme(colorScheme = darkColorScheme(primary = KatAccent)) {
                    Column(Modifier.width(320.dp).background(Color.Black).testTag("stage")
                        .verticalScroll(rememberScrollState()).padding(20.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        Box(Modifier.size(144.dp).testTag("record")
                            .recordingButtonSemantics(tr("Остановить запись"), paused.value, activity.value) {
                                actions += "stop"
                            }) {
                            RecordingButtonFace(true, paused.value, activity.value, Modifier.matchParentSize())
                        }
                        RecordingActions(paused.value, {
                            paused.value = !paused.value
                            activity.value = MicrophoneActivity.quiet
                            actions += if (paused.value) "pause" else "resume"
                        }, { actions += "translate" }, { actions += "cancel" })
                    }
                }
            }
        }
    }

    private fun save(name: String) {
        if (InstrumentationRegistry.getArguments().getString("renderMeter") != "true") return
        val dir = File(InstrumentationRegistry.getInstrumentation().targetContext.cacheDir, "meter").apply { mkdirs() }
        val frame = ui.onNodeWithTag("stage").captureToImage().asAndroidBitmap()
        File(dir, "$name.png").outputStream().use { check(frame.compress(Bitmap.CompressFormat.PNG, 100, it)) }
    }

    @Test fun russianLargeType() = checkLargeType("ru", "Пауза", "Продолжить", "Перевести", "Отмена")
    @Test fun spanishLargeType() = checkLargeType("es", "Pausa", "Reanudar", "Traducir", "Cancelar")
    @Test fun turkishLargeType() = checkLargeType("tr", "Duraklat", "Devam et", "Çevir", "İptal")

    private fun checkLargeType(language: String, pause: String, resume: String, translate: String, cancel: String) {
        val signal = generateSequence(MicrophoneActivity.quiet) { it.sample(.045f, true, 10) }
        activity.value = signal.elementAt(MicrophoneActivity.BAR_COUNT)
        mount(language, 2f)
        fun buttonBounds(vararg labels: String) = labels.map { label ->
            val layouts = mutableListOf<TextLayoutResult>()
            ui.onNodeWithText(label, useUnmergedTree = true)
                .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
            val text = layouts.single()
            assertTrue("$label at 320 dp: ${text.size}, ${text.lineCount} lines",
                text.lineCount == 1 && !text.isLineEllipsized(0) && text.getLineEnd(0, visibleEnd = true) == label.length)
            ui.onNodeWithText(label).assertIsDisplayed().assertIsEnabled().assertHasClickAction()
                .assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp).fetchSemanticsNode().boundsInRoot
        }
        if (language == "ru") save("active")
        val active = buttonBounds(pause, translate, cancel)
        ui.onNodeWithText(pause).performTouchInput { click() }
        if (language == "ru") save("paused")
        assertEquals("Pause should not move the other buttons", active, buttonBounds(resume, translate, cancel))
        ui.onNodeWithText(resume).performTouchInput { click() }
        ui.onNodeWithText(translate).performTouchInput { click() }
        ui.onNodeWithText(cancel).performTouchInput { click() }
        ui.runOnIdle { assertEquals(listOf("pause", "resume", "translate", "cancel"), actions) }
    }

    @Test fun accessibleStateFollowsVadNotLoudnessAndClearsOnResume() {
        mount("en", 1f)
        val button = ui.onNodeWithTag("record").assertContentDescriptionEquals("Stop recording")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button)).assertHasClickAction()
        fun state(description: String) {
            button.assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, description))
        }
        fun sample(rms: Float, speech: Boolean, age: Long = 10) {
            ui.runOnIdle { activity.value = activity.value!!.sample(rms, speech, age) }
        }
        val row = listOf("Pause", "Translate", "Cancel").map {
            ui.onNodeWithText(it).assertIsDisplayed().fetchSemanticsNode().boundsInRoot.top
        }
        assertEquals("English labels fit a single row at the default font size", 1, row.distinct().size)
        state("Quiet")
        sample(.08f, false)
        state("Sound detected")
        sample(.002f, true)
        state("Speech detected")
        sample(.045f, true)
        state("Speech detected")
        ui.onNodeWithText("Pause").performClick()
        state("Recording paused")
        ui.onNodeWithText("Resume").performClick()
        state("Quiet")
        sample(.045f, true)
        state("Speech detected")
        sample(.045f, true, 350)
        state("Quiet")
        button.performSemanticsAction(SemanticsActions.OnClick)
        ui.runOnIdle { activity.value = null }
        button.assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.StateDescription))
        ui.runOnIdle { assertEquals(listOf("pause", "resume", "stop"), actions) }
    }
}
