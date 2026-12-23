package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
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
import java.io.File

/** Run only on an empty offline acceptance emulator with both history switches initially off. */
class PhotoHistoryLimitsTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context = inst.targetContext
    private val ui = createEmptyComposeRule()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun loweringOneLimitPreservesTheOtherPartOfTheEntry() {
        assumeTrue(Build.HARDWARE == "ranchu" && context.packageName.endsWith(".acceptance") &&
            InstrumentationRegistry.getArguments().getString("syntheticHistory") == "1")
        val archive = File(context.filesDir, "history")
        val created = mutableSetOf<String>()
        fun report(line: String) = inst.sendStatus(0, Bundle().apply { putString("stream", "\n$line\n") })
        fun pngs() = requireNotNull(archive.listFiles()).filter { it.extension == "png" }
        fun launch(block: (TranslatorState) -> Unit) {
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                lateinit var state: TranslatorState
                scenario.onActivity { state = ViewModelProvider(it)[TranslatorState::class.java] }
                ui.waitUntil(30_000) { state.packages.restored.value && !state.busy }
                assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.CAMERA))
                block(state)
            }
        }
        fun limits(state: TranslatorState, text: Int, images: Int, enable: Boolean = false) {
            val prior = ui.runOnIdle { state.history }
            ui.onNodeWithTag("toolbar.settings").performClick()
            ui.onNodeWithTag("settings.open.history").performScrollTo().performClick()
            for ((kind, value) in listOf("text" to text, "image" to images)) {
                val tag = if (kind == "text") "settings.recordText" else "history.recordImages"
                val toggle = ui.onNodeWithTag(tag).performScrollTo()
                if (enable) toggle.assertIsOff().performClick()
                toggle.assertIsOn()
                val count = ui.onNodeWithTag("settings.${kind}Count").performScrollTo()
                count.performTextReplacement(value.toString())
                count.performImeAction()
                count.assertIsNotFocused().assertTextEquals(value.toString())
            }
            ui.onNodeWithTag("sheet.back").performClick()
            ui.runOnIdle { assertEquals("Only prune when leaving Settings", prior, state.history) }
            ui.onNodeWithTag("sheet.close").performClick()
        }
        fun importPage(state: TranslatorState, name: String) {
            val source = File.createTempFile("limits-", ".png", context.cacheDir)
            try {
                val bytes = inst.context.assets.open(name).use { it.readBytes() }
                source.writeBytes(bytes)
                ui.onNodeWithTag("mode.camera").performClick()
                ui.runOnIdle { state.loadImage(Uri.fromFile(source)) }
                ui.waitUntil(60_000) { !state.busy }
                ui.runOnIdle {
                    assertNull(state.error)
                    val entry = state.history.first()
                    assertEquals("camera", entry.kind)
                    assertTrue(entry.translated.isNotBlank())
                    assertNotNull(state.historyFile(entry.image))
                    assertTrue(created.add(entry.id))
                }
                assertArrayEquals(bytes, source.readBytes())
                ui.onNodeWithTag("camera.close").performClick()
            } finally { source.delete() }
        }
        fun verify(state: TranslatorState, text: Int, images: Int) {
            ui.runOnIdle {
                assertEquals(text, state.historyCount)
                assertEquals(images, state.imageCount)
                val rows = state.history
                assertEquals(maxOf(text, images), rows.size)
                assertTrue(rows.all { it.id in created })
                rows.forEachIndexed { i, row ->
                    assertEquals(i < text, row.original.isNotBlank())
                    assertEquals(i < text, row.translated.isNotBlank())
                    assertEquals(i < images, state.historyFile(row.image) != null)
                    if (i >= images) assertNull(row.image)
                }
                assertEquals(images, pngs().size)
            }
            report("Retained text=$text images=$images, references match private PNGs")
        }
        lateinit var retained: File
        lateinit var saved: ByteArray
        launch { state ->
            assumeTrue(ui.runOnIdle {
                state.history.isEmpty() && !state.recordHistory && !state.recordImages &&
                    !state.needsFirstSetup && state.installed && state.planMode == PlanMode.OFFLINE
            } && pngs().isEmpty())
            ui.runOnIdle {
                state.changeInterfaceLanguage("en")
                state.changeTwoWay(false)
                state.chooseLanguage("en", true)
                state.chooseLanguage("ru", false)
                state.selectTranslation("vox")
            }
            limits(state, 2, 2, enable = true)
            importPage(state, "kat-columns.png")
            importPage(state, "kat-columns-tilted.png")
            verify(state, 2, 2)
            retained = ui.runOnIdle { requireNotNull(state.historyFile(state.history.first().image)) }
            saved = retained.readBytes()
            limits(state, 2, 1)
            verify(state, 2, 1)
        }
        launch { state ->
            verify(state, 2, 1)
            assertArrayEquals(saved, retained.readBytes())
            limits(state, 1, 2)
            importPage(state, "kat-columns.png")
            verify(state, 1, 2)
        }
        launch { state ->
            verify(state, 1, 2)
            assertArrayEquals(saved, retained.readBytes())
            ui.onNodeWithTag("toolbar.history").performClick()
            for (entry in ui.runOnIdle { state.history }) {
                assertTrue(entry.id in created)
                ui.onNodeWithTag("history.delete.${entry.id}").performScrollTo().performClick()
                ui.onNodeWithText("Delete").performClick()
            }
            ui.onNodeWithText("No history yet").assertIsDisplayed()
            assertTrue(pngs().isEmpty())
            report("Two fresh Activity launches restored the limits and retained identical PNG bytes. Synthetic rows removed.")
        }
    }
}
