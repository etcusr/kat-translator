package org.openoffline.translator.android

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.openoffline.translator.inference.OcrBlock

class PictureOverlayTest {
    @get:Rule val ui = createComposeRule()

    @Test fun narrowLastWordMatchesAnUnconstrainedReferencePixelForPixel() {
        fun box(y: Int, width: Int) = OcrBlock("Milk", 36 / 512f, y / 512f, (36 + width) / 512f, (y + 40) / 512f)
        val photo = Bitmap.createBitmap(512, 512, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
        val result = renderPhoto(photo, listOf(box(112, 184), box(466, 54)), listOf("Молоко", "Молоко"))
        val reference = Bitmap.createBitmap(result, 36, 112, 210, 42)
        val bottom = Bitmap.createBitmap(result, 36, 466, 210, 42)
        assertTrue((0 until 42).any { y -> (0 until 210).any { x -> reference.getPixel(x, y) != Color.WHITE } })
        assertTrue(reference.sameAs(bottom))
    }

    @Test fun denseHundredBlockExportKeepsEachLabelInsideItsCell() {
        val photo = Bitmap.createBitmap(1000, 1000, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
        val original = photo.copy(Bitmap.Config.ARGB_8888, false)
        val blocks = List(100) { i ->
            val x = i % 10 * 100 + 10
            val y = i / 10 * 100 + 10
            OcrBlock("Label $i", x / 1000f, y / 1000f, (x + 70) / 1000f, (y + 35) / 1000f)
        }
        val texts = List(blocks.size) { "Text $it" }
        val rendered = renderPhoto(photo, blocks, texts)
        val again = renderPhoto(photo, blocks, texts)
        try {
            assertTrue(photo.sameAs(original))
            assertTrue(rendered.sameAs(again))
            assertEquals(1000, rendered.width)
            assertEquals(1000, rendered.height)
            for (i in blocks.indices) {
                val x = i % 10 * 100
                val y = i / 10 * 100
                assertTrue("Missing label $i", (y until y + 100).any { row ->
                    (x until x + 100).any { column -> rendered.getPixel(column, row) != Color.WHITE }
                })
            }
        } finally {
            again.recycle(); rendered.recycle(); original.recycle(); photo.recycle()
        }
    }

    @Test fun finalLineFitsBelowAForcedBreak() {
        val paragraph = "Coffee and milk\nWater and tea"
        val result = fitPhotoText(paragraph, 150, 52, 38f)
        assertTrue(result.lineCount >= 2)
        assertEquals(paragraph.length, result.getLineEnd(result.lineCount - 1))
        assertTrue(result.height <= 52)
        for (i in 0 until result.lineCount) assertTrue(result.getLineWidth(i) <= 150.5f)
    }

    @Test fun translatedRegionsHideSourceInkAndStayInTheirColumn() {
        fun paper(marked: Boolean) = Bitmap.createBitmap(600, 400, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.WHITE)
            if (marked) Canvas(this).drawRect(62f, 82f, 208f, 198f, Paint().apply { color = Color.BLACK })
        }
        val blocks = listOf(OcrBlock("A", .1f, .2f, .35f, .5f), OcrBlock("B", .6f, .2f, .9f, .5f))
        val photo = mutableStateOf(paper(true))
        ui.setContent {
            ZoomablePicture(photo.value, blocks, listOf("A long translation", "Right"),
                Modifier.size(180.dp, 120.dp).testTag("photo"))
        }
        val area = ui.onNodeWithTag("photo")
        val ink = area.captureToImage()
        ui.runOnIdle { photo.value = paper(false) }
        val blank = area.captureToImage()
        assertTrue("Source ink is still visible", ink.asAndroidBitmap().sameAs(blank.asAndroidBitmap()))
        val first = ui.onNodeWithText("A long translation").fetchSemanticsNode().boundsInRoot
        val other = ui.onNodeWithText("Right").fetchSemanticsNode().boundsInRoot
        val bounds = area.fetchSemanticsNode().boundsInRoot
        assertTrue(first.width > .25f * bounds.width)
        assertTrue(first.right <= other.left)
        assertTrue(other.right <= bounds.right)
    }

    @Test fun shortRightToLeftTranslationFitsTheMeasuredWidth() {
        val photo = Bitmap.createBitmap(600, 400, Bitmap.Config.ARGB_8888)
        val word = "مرحبا"
        ui.setContent {
            ZoomablePicture(photo, listOf(OcrBlock("Hello", .1f, .2f, .3f, .5f)), listOf(word),
                Modifier.size(180.dp, 120.dp))
        }
        val layouts = mutableListOf<TextLayoutResult>()
        ui.onNodeWithText(word).assertIsDisplayed()
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val result = layouts.single()
        assertEquals(1, result.lineCount)
        assertFalse(result.hasVisualOverflow)
        assertTrue(result.getLineLeft(0) >= 0f && result.getLineRight(0) <= result.size.width)
    }
}
