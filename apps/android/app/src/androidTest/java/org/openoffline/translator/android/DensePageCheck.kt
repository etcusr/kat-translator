package org.openoffline.translator.android

import android.graphics.Bitmap
import android.graphics.Color
import android.os.Bundle
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.ComposeTestRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.openoffline.translator.inference.OcrBlock
import java.io.File
import kotlin.math.abs

/** The synthetic pages include one source word per slot, plus a colored guard at both edges. */
internal class DensePageCheck(private val name: String) {
    private val inst = InstrumentationRegistry.getInstrumentation()
    private val rows = inst.context.assets.open(name.removeSuffix(".png") + ".txt").bufferedReader()
        .useLines { lines -> lines.map { it.split(" ") }.toList() }
    private val width = rows.first()[0].toInt()
    private val height = rows.first()[1].toInt()
    private val step = rows.first()[2].toInt()
    private val slots = rows.drop(1)
    // Targets were written in row order before recognition, independent of ML Kit's block order.
    val expectedWords = slots.map { it.first() }
    private fun report(line: String) = inst.sendStatus(0, Bundle().apply { putString("stream", "\n$name $line\n") })

    fun checkOcr(blocks: List<OcrBlock>) {
        report("ML Kit ${blocks.size} blocks")
        blocks.sortedByDescending { it.bottom }.take(2).forEach {
            report("last ${it.text} box=${it.left * width},${it.top * height},${it.right * width},${it.bottom * height}")
        }
        assertEquals(slots.size, blocks.size)
        slots.forEach { (word, x, baseline) ->
            val matches = blocks.filter { abs(it.left * width - x.toInt()) < 16 &&
                abs(it.bottom * height - baseline.toInt()) < step / 3 }
            assertEquals("source at $x,$baseline", listOf(word), matches.map { it.text })
        }
    }

    fun checkResult(ui: ComposeTestRule, original: Bitmap, export: Bitmap, labels: List<String>) {
        assertEquals(width, export.width)
        assertEquals(height, export.height)
        val changedEdges = listOf(0, 1, 2, height-3, height-2, height-1).sumOf { y ->
            (0 until width).count { x -> export.getPixel(x,y) != original.getPixel(x,y) }
        }
        val ink = slots.map { (_, left, baseline) ->
            val x = left.toInt()
            val y = baseline.toInt()
            val xs = if (x < width / 2) 0 until width / 2 else width / 2 until width
            val ys = y - step * 3 / 4 until minOf(height - 3, y + step / 4)
            ys.sumOf { row -> xs.count { col -> Color.red(export.getPixel(col, row)) < 120 } }
        }
        report("PNG ${width}x$height changed edge pixels=$changedEdges ink per target=$ink")
        val photo = ui.onNodeWithContentDescription("Translated image").fetchSemanticsNode().boundsInRoot
        val nodes = labels.distinct().flatMap { text ->
            val all = ui.onAllNodesWithText(text)
            all.assertCountEquals(labels.count { it == text })
            List(labels.count { it == text }) { all[it] }
        }
        val boxes = nodes.map {
            val node = it.fetchSemanticsNode()
            Rect(node.positionInRoot, androidx.compose.ui.geometry.Size(node.size.width.toFloat(), node.size.height.toFloat()))
        }
        val outside = boxes.count { it.isEmpty || it.top < photo.top - 1 || it.bottom > photo.bottom + 1 ||
            it.left < photo.left - 1 || it.right > photo.right + 1 }
        val overlaps = boxes.indices.sumOf { i -> (0 until i).count { boxes[i].overlaps(boxes[it]) } }
        val broken = nodes.count { node ->
            val results = mutableListOf<TextLayoutResult>()
            node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
            results.single().let { it.hasVisualOverflow || it.lineCount != 1 }
        }
        report("preview $photo outside=$outside overlaps=$overlaps clipped or wrapped=$broken")
        if (InstrumentationRegistry.getArguments().getString("denseProof") == "1") {
            fun save(bitmap: Bitmap, suffix: String) {
                File(inst.targetContext.cacheDir, "$name-$suffix.png").outputStream().use {
                    check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it))
                }
            }
            save(export, "export")
            save(ui.onRoot().captureToImage().asAndroidBitmap(), "preview")
        }
        assertEquals("PNG touched top or bottom marker", 0, changedEdges)
        assertTrue("Missing ink in a slot", ink.all { it > 0 })
        assertTrue("Fitted image collapsed: $photo", photo.width >= 200 && photo.height >= 200)
        assertEquals(0, outside)
        assertEquals(0, overlaps)
        assertEquals(0, broken)
        ui.onNodeWithTag("camera.original").assertIsDisplayed().performClick()
        ui.onNodeWithContentDescription("Original").assertIsDisplayed()
        ui.onNodeWithTag("camera.save").assertIsNotEnabled()
        ui.onNodeWithTag("camera.share").assertIsNotEnabled()
        labels.distinct().forEach { ui.onNodeWithText(it).assertDoesNotExist() }
        ui.onNodeWithTag("camera.original").performClick()
        ui.onNodeWithContentDescription("Translated image").assertIsDisplayed()
        nodes.forEach { it.assertIsDisplayed() }
        report("original and translation toggled")
    }
}
