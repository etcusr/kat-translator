package org.openoffline.translator.android

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import org.openoffline.translator.inference.OcrBlock
import java.io.File
import kotlin.math.ceil
import kotlin.math.floor

/** A translated label can use the gap before the next column and half of each vertical gap. */
internal data class PhotoSpace(val top: Float, val right: Float, val bottom: Float)

internal fun photoSpaces(blocks: List<OcrBlock>): List<PhotoSpace> {
    // Dense normalized OCR pages: find the nearest valid gap in sorted order,
    // rather than scanning every box twice per label. Preserve the existing
    // algorithm for small or malformed input, including its edge semantics.
    if (blocks.size <= 64 || blocks.any { it.left !in 0f..1f || it.right !in 0f..1f ||
            it.top !in 0f..1f || it.bottom !in 0f..1f || it.left >= it.right || it.top >= it.bottom }) {
        return photoSpacesLinearScan(blocks)
    }
    val boxes = blocks.toTypedArray()
    val byLeft = boxes.indices.sortedBy { boxes[it].left }.toIntArray()
    val byTop = boxes.indices.sortedBy { boxes[it].top }.toIntArray()
    val byBottom = boxes.indices.sortedBy { boxes[it].bottom }.toIntArray()
    // First index whose ordered predicate is false, or size if none.
    fun boundary(order: IntArray, before: (OcrBlock) -> Boolean): Int {
        var low = 0
        var high = order.size
        while (low < high) {
            val mid = (low + high) ushr 1
            if (before(boxes[order[mid]])) low = mid + 1 else high = mid
        }
        return low
    }
    val ends = FloatArray(boxes.size) { i ->
        val box = boxes[i]
        var next = 1f
        var at = boundary(byLeft) { it.left <= box.left }
        while (at < byLeft.size) {
            val other = boxes[byLeft[at++]]
            if (other.top < box.bottom && other.bottom > box.top) {
                next = other.left
                break
            }
        }
        maxOf(box.right, next)
    }
    return boxes.mapIndexed { i, box ->
        fun overlaps(j: Int) = boxes[j].left < ends[i] && ends[j] > box.left
        var top = 0f
        var bottom = 1f
        var above = boundary(byBottom) { it.bottom <= box.top } - 1
        while (above >= 0) {
            val j = byBottom[above--]
            if (overlaps(j)) {
                top = (boxes[j].bottom + box.top) / 2
                break
            }
        }
        var below = boundary(byTop) { it.top < box.bottom }
        while (below < byTop.size) {
            val j = byTop[below++]
            if (overlaps(j)) {
                bottom = (boxes[j].top + box.bottom) / 2
                break
            }
        }
        PhotoSpace(top, ends[i], bottom)
    }
}

private fun photoSpacesLinearScan(blocks: List<OcrBlock>): List<PhotoSpace> {
    val ends = blocks.map { box ->
        val next = blocks.asSequence().filter {
            it.left > box.left && it.top < box.bottom && it.bottom > box.top
        }.minOfOrNull { it.left } ?: 1f
        maxOf(box.right, next)
    }
    return blocks.mapIndexed { i, box ->
        // Check expanded widths too. Adjacent rows can start in different columns.
        var top = 0f
        var bottom = 1f
        blocks.forEachIndexed { j, other ->
            if (other.left < ends[i] && ends[j] > box.left) {
                if (other.bottom <= box.top) top = maxOf(top, (other.bottom + box.top) / 2)
                if (other.top >= box.bottom) bottom = minOf(bottom, (other.top + box.bottom) / 2)
            }
        }
        PhotoSpace(top, ends[i], bottom)
    }
}

internal fun singlePhotoWord(text: String) = text.none { it.isWhitespace() } && text.length <= 32

/** Keep the entire translation within its assigned region, including the final line. */
internal fun fitPhotoText(text: String, width: Int, height: Int, preferred: Float): StaticLayout {
    val oneWord = singlePhotoWord(text)
    fun measure(size: Float): StaticLayout {
        val paint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.BLACK
            textSize = size
        }
        val needed = ceil(Layout.getDesiredWidth(text, paint)).toInt().coerceIn(1, width)
        return StaticLayout.Builder.obtain(text, 0, text.length, paint, needed).setIncludePad(false).build()
    }
    fun fits(layout: StaticLayout) = layout.height <= height && (!oneWord || layout.lineCount == 1) &&
        (0 until layout.lineCount).all { layout.getLineWidth(it) <= width + .5f }
    val full = measure(preferred)
    if (fits(full)) return full
    var low = 1f
    var high = preferred
    var best = measure(low)
    repeat(8) {
        val mid = (low + high) / 2
        val trial = measure(mid)
        if (fits(trial)) {
            low = mid
            best = trial
        } else high = mid
    }
    return best
}

internal fun renderPhoto(bitmap: Bitmap, blocks: List<OcrBlock>, translations: List<String>): Bitmap {
    val output = bitmap.copy(Bitmap.Config.ARGB_8888, true)
    val canvas = Canvas(output)
    val white = Paint().apply { color = Color.WHITE }
    val spaces = photoSpaces(blocks)
    val w = bitmap.width
    val h = bitmap.height
    blocks.zip(translations).forEachIndexed { i, (box, text) ->
        if (text.isBlank()) return@forEachIndexed
        val x = floor(box.left * w).toInt().coerceIn(0, w - 1)
        val y = floor(box.top * h).toInt().coerceIn(0, h - 1)
        val sourceWidth = ceil(box.right * w).toInt() - x
        val sourceHeight = ceil(box.bottom * h).toInt() - y
        val space = spaces[i]
        // Line boxes can include a little of a surrounding border. Reserve a fraction of the
        // source line height at the paper edge, leaving at least one pixel for tiny boxes.
        val padding = (sourceHeight / 10).coerceIn(1, 6)
        val width = (floor(space.right * w).toInt() - x - padding).coerceIn(1, w - x)
        val top = maxOf(ceil(space.top * h).toInt(), padding).coerceIn(0, y)
        val bottom = minOf(floor(space.bottom * h).toInt(), h - padding).coerceIn(y + 1, h)
        val layout = fitPhotoText(text, width, bottom - top, maxOf(12f, sourceHeight * .7f))
        val start = minOf(y, bottom - layout.height).coerceAtLeast(top)
        val right = x + maxOf(sourceWidth, layout.width)
        val end = maxOf(y + sourceHeight, start + layout.height)
        val left = (x - padding).coerceIn(minOf(x, padding), x)
        canvas.save()
        canvas.clipRect(left, top, x + width, bottom)
        canvas.drawRect(left.toFloat(), (start - padding).toFloat(),
            (right + padding).toFloat(), (end + padding).toFloat(), white)
        canvas.translate(x.toFloat(), start.toFloat())
        // Even at the minimum text size a very short box can contain several explicit lines.
        val scale = minOf(1f, (bottom - start).toFloat() / layout.height)
        canvas.scale(scale, scale)
        layout.draw(canvas)
        canvas.restore()
    }
    return output
}

/** Only render a private history PNG when the user has enabled image retention. */
internal fun writePhotoArchive(enabled: Boolean, render: (() -> Bitmap)?, destination: () -> File): String? {
    if (!enabled || render == null) return null
    val rendered = render()
    try {
        val file = destination()
        try {
            file.outputStream().use { out -> check(rendered.compress(Bitmap.CompressFormat.PNG, 100, out)) }
            return file.name
        } catch (failure: Exception) {
            if (file.isFile) file.delete()
            throw failure
        }
    } finally { rendered.recycle() }
}
