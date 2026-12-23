package org.openoffline.translator.android

import android.Manifest
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import java.io.File

/** Private copies of the synthetic picker inputs. Never reads a gallery or starts a camera. */
class FrozenGalleryLayoutTest {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val context = inst.targetContext
    private val ui = createAndroidComposeRule<MainActivity>()
    @get:Rule val environment = UiTestEnvironment.wrap(ui)

    @Test fun upright() = checkPhoto("kat-columns.png")
    @Test fun tilted() = checkPhoto("kat-columns-tilted.png")
    @Test fun dense() = checkPhoto("kat-dense.png")
    @Test fun heldOut() = checkPhoto("kat-dense-check.png")

    private fun report(line: String) = inst.sendStatus(0, Bundle().apply { putString("stream", "\n$line\n") })

    private fun checkPhoto(name: String) {
        assumeTrue(Build.HARDWARE == "ranchu" && context.packageName.endsWith(".acceptance"))
        assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.CAMERA))
        val state = ui.runOnIdle { ViewModelProvider(ui.activity)[TranslatorState::class.java] }
        ui.waitUntil(30_000) { state.packages.restored.value && !state.busy }
        assumeTrue(ui.runOnIdle { state.setupCompleted && state.installed && state.planMode == PlanMode.OFFLINE })
        val dense = if (name.startsWith("kat-dense")) DensePageCheck(name) else null
        val fixture = File.createTempFile("kat-columns-", ".png", context.cacheDir)
        val expected = mapOf("Coffee" to "Кофе", "Tea" to "Чай", "Milk" to "Молоко",
            "Water" to "Вода", "Bread" to "Хлеб", "Rice" to "Рис")
        val prior = ui.runOnIdle { state.history }
        var export: File? = null
        try {
            inst.context.assets.open(name).use { input -> fixture.outputStream().use { input.copyTo(it) } }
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
            ui.onNodeWithTag("camera.gallery").assertIsDisplayed().assertIsEnabled()
            ui.runOnIdle {
                assertEquals("vox", state.resolvedPairModel)
                state.loadImage(Uri.fromFile(fixture))
            }
            ui.waitUntil(60_000) { !state.busy }
            val source = ui.runOnIdle {
                assertNull(state.error)
                assertEquals("OCR: Google ML Kit · on device", state.cameraNotice)
                val words = state.ocrBlocks.map { it.text }
                if (dense != null) dense.checkOcr(state.ocrBlocks) else {
                    assertEquals(expected.size, words.size)
                    assertEquals(expected.keys, words.toSet())
                }
                report("$name OCR $words")
                if (InstrumentationRegistry.getArguments().getString("denseProof") == "1") {
                    report("$name boxes " + state.ocrBlocks.joinToString(" ") {
                        "${it.text}[${(it.left * 1000).toInt()},${(it.top * 1000).toInt()},${(it.right * 1000).toInt()},${(it.bottom * 1000).toInt()}]"
                    })
                }
                assertEquals(words.map(expected::get), state.translatedBlocks)
                assertEquals(state.translatedBlocks.joinToString("\n"), state.output)
                assertEquals(prior, state.history)
                report("$name VoxNexus ${state.translatedBlocks}")
                state.exportPicture { export = it }
                requireNotNull(state.image)
            }
            ui.waitUntil(20_000) { !state.busy }
            val rendered = requireNotNull(BitmapFactory.decodeFile(requireNotNull(export).path))
            try {
                assertEquals(source.width, rendered.width)
                assertEquals(source.height, rendered.height)
                val blocks = ui.runOnIdle { state.ocrBlocks }
                for (box in blocks) {
                    val xs = (box.left * source.width).toInt() until (box.right * source.width).toInt()
                    val ys = (box.top * source.height).toInt() until (box.bottom * source.height).toInt()
                    assertTrue("Overlay unchanged at ${box.text}", ys.any { y ->
                        xs.any { x -> source.getPixel(x, y) != rendered.getPixel(x, y) }
                    })
                }
                report("$name private export ${rendered.width}x${rendered.height}, ${blocks.size} changed regions")
                dense?.checkResult(ui, source, rendered, ui.runOnIdle { state.translatedBlocks })
            } finally { rendered.recycle() }
            val area = ui.onNodeWithTag("camera.frozen").assertIsDisplayed()
            fun bounds(tag: String) = ui.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot
            val picture = ui.onNodeWithContentDescription("Translated image").fetchSemanticsNode().boundsInRoot
            val top = bounds("language.source").bottom
            val status = bounds("camera.status")
            report("$name fitted image $picture, language bottom=$top, status $status")
            assertTrue("Photo must fit outside the language and status controls",
                picture.top >= top && (picture.bottom <= status.top || picture.right <= status.left))
            if (dense == null) {
                val lines = expected.values.associateWith { label ->
                    val layouts = mutableListOf<TextLayoutResult>()
                    ui.onNodeWithText(label).assertIsDisplayed()
                        .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
                    val result = layouts.single()
                    assertFalse("Clipped label $label in ${result.size}", result.hasVisualOverflow)
                    result.lineCount
                }
                report("$name translated line counts $lines")
                assertTrue("Broken words in the fitted preview: $lines", lines.values.all { it == 1 })
            }
            for (action in listOf("camera.save", "camera.share", "camera.text", "camera.capture", "camera.gallery")) {
                ui.onNodeWithTag(action).assertIsDisplayed().assertIsEnabled().assertHasClickAction()
            }
            val fitted = area.captureToImage()
            area.performTouchInput { doubleClick() }
            val zoomed = area.captureToImage()
            area.performTouchInput { swipe(center, center + Offset(0f, -height * .23f), 300L) }
            val moved = area.captureToImage()
            area.performTouchInput { doubleClick() }
            val reset = area.captureToImage()
            assertFalse("Double tap should zoom", fitted.asAndroidBitmap().sameAs(zoomed.asAndroidBitmap()))
            assertFalse("Pan should move the zoomed view", moved.asAndroidBitmap().sameAs(zoomed.asAndroidBitmap()))
            assertTrue("Double tap restores fit", fitted.asAndroidBitmap().sameAs(reset.asAndroidBitmap()))
            ui.onNodeWithTag("camera.text").performClick()
            val sheet = ui.onNodeWithTag("camera.translationText")
            val words = dense?.expectedWords ?: expected.keys.toList()
            val lines = words.map { expected.getValue(it) }
            val shown = sheet.fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.Text].single().text
            report("$name sheet ${shown.lines()}")
            report("$name expected $lines")
            if (InstrumentationRegistry.getArguments().getString("denseProof") == "1" && dense != null) {
                File(context.cacheDir, "$name-sheet.png").outputStream().use {
                    check(ui.onRoot().captureToImage().asAndroidBitmap().compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it))
                }
            }
            sheet.assertTextEquals(lines.joinToString("\n"))
            ui.runOnIdle {
                assertEquals(state.ocrBlocks.map { expected.getValue(it.text) }, state.translatedBlocks)
                assertEquals(state.translatedBlocks.joinToString("\n"), state.output)
                assertEquals(prior, state.history)
            }
            ui.onNodeWithTag("sheet.close").performClick()
            area.assertIsDisplayed()
            ui.onNodeWithTag("camera.capture").performClick()
            area.assertDoesNotExist()
            ui.onNodeWithTag("camera.gallery").assertIsDisplayed().assertIsEnabled()
            assertEquals(PackageManager.PERMISSION_DENIED, context.checkSelfPermission(Manifest.permission.CAMERA))
            report("$name controls, zoom, pan, reset, text and new photo passed")
        } finally {
            fixture.delete()
            export?.delete()
        }
    }
}
