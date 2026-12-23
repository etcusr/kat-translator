package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import java.io.File

/** Synthetic picker inputs on a dedicated offline acceptance emulator. */
class PhotoImportRetryTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context = inst.targetContext
    private val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun failedReplacementKeepsThePhotoAndAllowsAnotherChoice() {
        assumeTrue(Build.HARDWARE == "ranchu" && context.packageName.endsWith(".acceptance"))
        val state = ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(30_000) { state.packages.restored.value && !state.busy }
        assumeTrue(ui.runOnIdle { !state.needsFirstSetup && state.installed && state.planMode == PlanMode.OFFLINE })
        val prior = ui.runOnIdle { state.history }
        fun noWritesOrCamera() {
            assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.CAMERA))
            ui.runOnIdle { assertEquals(prior, state.history) }
        }
        fun input(name: String) = inst.context.assets.open(name).use { it.readBytes() }
        val page = input("kat-brief.png")
        val source = File.createTempFile("synthetic-", ".png", context.cacheDir)
        fun pick(bytes: ByteArray?) {
            if (bytes != null) source.writeBytes(bytes)
            val uri = Uri.fromFile(if (bytes == null) File(source.path + ".absent") else source)
            ui.onNodeWithTag("camera.gallery").assertIsDisplayed().assertIsEnabled()
            ui.runOnIdle { state.loadImage(uri) }
            ui.waitUntil(60_000) { !state.busy }
            noWritesOrCamera()
        }
        fun report(line: String) = inst.sendStatus(0, Bundle().apply { putString("stream", "\n$line\n") })
        try {
            noWritesOrCamera()
            ui.runOnIdle {
                state.changeInterfaceLanguage("en")
                state.setHistory(false)
                state.changeRecordImages(false)
                state.changeTwoWay(false)
                state.chooseLanguage("en", true)
                state.chooseLanguage("ru", false)
                state.selectTranslation("vox")
            }
            ui.onNodeWithTag("mode.camera").performClick()
            pick(page)
            val snapshot = ui.runOnIdle {
                assertNull(state.error)
                assertEquals("OCR: Google ML Kit · on device", state.cameraNotice)
                val targets = input("kat-brief.txt").decodeToString().trim().lines()
                val image = requireNotNull(state.image)
                assertEquals(targets.first(), "${image.width} ${image.height}")
                val words = targets.drop(1).map { it.split(" ", limit = 3).last() }
                val recognized = state.ocrBlocks.map { it.text }
                report("Recognized ${recognized.size} blocks, source line order ${recognized.map { words.indexOf(it) + 1 }}")
                assertEquals(words.sorted(), recognized.sorted())
                assertEquals(words.size, state.translatedBlocks.size)
                assertTrue(state.translatedBlocks.all { it.isNotBlank() })
                Triple(image, state.input, state.output)
            }
            val boxes = ui.runOnIdle { state.ocrBlocks to state.translatedBlocks }
            val targets = input("kat-brief.txt").decodeToString().trim().lines().drop(1)
                .map { it.split(" ", limit = 3).last() }
            report("Page bounds in thousandths " + boxes.first.joinToString(" ") {
                "[${(it.left * 1000).toInt()},${(it.top * 1000).toInt()},${(it.right * 1000).toInt()},${(it.bottom * 1000).toInt()}]"
            })
            val columnText = targets.joinToString("\n") { word ->
                boxes.second[boxes.first.indexOfFirst { it.text == word }]
            }
            ui.onNodeWithTag("camera.text").performClick()
            val sheet = ui.onNodeWithTag("camera.translationText")
            val columns = ui.onNodeWithTag("camera.readingColumns")
            sheet.assertTextEquals(snapshot.third)
            columns.assertIsOff().assertIsDisplayed().performClick().assertIsOn()
            sheet.assertTextEquals(columnText)
            report("Column order enabled, all 17 translations in target order")
            columns.performClick().assertIsOff()
            sheet.assertTextEquals(snapshot.third)
            report("Standard order restored")
            columns.performClick().assertIsOn()
            ui.onNodeWithTag("sheet.close").performClick()
            val message = "Could not open the image. Choose another photo."
            // Truncated PNG and a file that disappeared between selection and decoding.
            for (broken in listOf(page.copyOf(33), null)) {
                pick(broken)
                ui.onNodeWithTag("translation.error").assertIsDisplayed().assertTextEquals(message)
                ui.onNodeWithTag("camera.text").assertIsEnabled().performClick()
                columns.assertIsOn()
                sheet.assertTextEquals(columnText)
                ui.onNodeWithTag("sheet.close").performClick()
                ui.runOnIdle {
                    assertSame(snapshot.first, state.image)
                    assertEquals(snapshot.second, state.input)
                    assertEquals(snapshot.third, state.output)
                    assertEquals(boxes, state.ocrBlocks to state.translatedBlocks)
                }
                report("Replacement failed safely, previous bitmap, OCR and text retained")
            }
            pick(input("kat-columns.png"))
            ui.onNodeWithTag("translation.error").assertDoesNotExist()
            ui.runOnIdle {
                assertNull(state.error)
                assertNotSame(snapshot.first, state.image)
                assertEquals(6, state.translatedBlocks.size)
                assertTrue(state.output.contains("Молоко"))
            }
            ui.onNodeWithTag("camera.text").performClick()
            columns.assertDoesNotExist()
            ui.onNodeWithTag("sheet.close").performClick()
            pick(page)
            ui.onNodeWithTag("camera.text").performClick()
            columns.assertIsOff()
            sheet.assertTextEquals(snapshot.third)
            report("New selections reset the per-photo choice, no history or camera access")
        } finally {
            source.delete()
        }
    }
}
