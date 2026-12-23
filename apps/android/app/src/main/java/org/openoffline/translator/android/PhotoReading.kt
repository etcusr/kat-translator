package org.openoffline.translator.android

import org.openoffline.translator.inference.OcrBlock

/**
 * Project only an unambiguous sequence of adjacent two-cell rows into the text sheet.
 * OCR sorts by top, so a few pixels of baseline variation can put the second cell first.
 * Never rearrange paragraphs, individual characters, or the blocks used to draw the photo.
 */
internal fun photoSheetText(blocks: List<OcrBlock>, translations: List<String>, output: String): String {
    if (blocks.size < 6 || blocks.size % 2 != 0 || translations.size != blocks.size ||
        blocks.any { it.text.isBlank() || !singlePhotoWord(it.text) || it.left >= it.right || it.top >= it.bottom } ||
        output != translations.joinToString("\n")) return output

    val rtl = sourceIsRtl(blocks) ?: return output
    val left = mutableListOf<Int>()
    val right = mutableListOf<Int>()
    var previousBottom = 0f
    for (i in blocks.indices step 2) {
        val a = blocks[i]
        val b = blocks[i + 1]
        val top = minOf(a.top, b.top)
        val overlap = minOf(a.bottom, b.bottom) - maxOf(a.top, b.top)
        if (top < previousBottom || overlap < maxOf(a.bottom - a.top, b.bottom - b.top) / 2) return output
        previousBottom = maxOf(a.bottom, b.bottom)
        left += if (a.left < b.left) i else i + 1
        right += if (a.left < b.left) i + 1 else i
    }

    // Both columns must have a common gutter and align at one edge. Use the same
    // page-relative alignment tolerance as OcrLayout's paragraph grouping.
    fun aligned(indices: List<Int>): Boolean {
        val starts = indices.map { blocks[it].left }
        val ends = indices.map { blocks[it].right }
        return minOf(starts.max() - starts.min(), ends.max() - ends.min()) < .025f
    }
    if (left.maxOf { blocks[it].right } >= right.minOf { blocks[it].left } ||
        !aligned(left) || !aligned(right)) return output

    return left.indices.joinToString("\n") { row ->
        val first = if (rtl) right[row] else left[row]
        val second = if (rtl) left[row] else right[row]
        translations[first] + "\n" + translations[second]
    }
}

/** Only strong source letters establish direction. Numbers do not vote. */
private fun sourceIsRtl(blocks: List<OcrBlock>): Boolean? {
    var rtl: Boolean? = null
    for (block in blocks) {
        var offset = 0
        while (offset < block.text.length) {
            val code = block.text.codePointAt(offset)
            offset += Character.charCount(code)
            val direction = when (Character.getDirectionality(code)) {
                Character.DIRECTIONALITY_LEFT_TO_RIGHT -> false
                Character.DIRECTIONALITY_RIGHT_TO_LEFT, Character.DIRECTIONALITY_RIGHT_TO_LEFT_ARABIC -> true
                else -> continue
            }
            if (rtl != null && rtl != direction) return null
            rtl = direction
        }
    }
    return rtl
}

/**
 * Offer a manual column view for a single heading above two separate runs of prose.
 * A gap alone cannot distinguish parallel paragraphs from a table. Never apply it by default.
 */
internal fun photoColumnText(blocks: List<OcrBlock>, translations: List<String>, output: String): String? {
    if (blocks.size !in 7..256 || blocks.size != translations.size ||
        translations.any { it.isBlank() } || output != translations.joinToString("\n")) return null
    if (blocks.any { it.text.isBlank() || it.left !in 0f..1f || it.right !in 0f..1f ||
            it.top !in 0f..1f || it.bottom !in 0f..1f || it.left >= it.right || it.top >= it.bottom }) return null
    val heading = blocks.first()
    val body = blocks.indices.drop(1)
    if (heading.right - heading.left < .5f || body.any { blocks[it].top < heading.bottom }) return null
    val rtl = sourceIsRtl(blocks) ?: return null

    // Follow ImageTextLayout.columnOrder for the body. Require a single clear gutter
    // at least 8% of the page width, with at least three lines on each side.
    val across = body.sortedBy { blocks[it].left }
    var edge = blocks[across.first()].right
    var split = 0
    for (i in 1 until across.size) {
        val box = blocks[across[i]]
        if (box.left - edge >= .08f) {
            if (split != 0 || i < 3 || across.size - i < 3) return null
            if (heading.left >= edge || heading.right <= box.left) return null
            split = i
        }
        edge = maxOf(edge, box.right)
    }
    if (split == 0) return null
    val left = across.take(split).sortedBy { blocks[it].top }
    val right = across.drop(split).sortedBy { blocks[it].top }
    for (side in listOf(left, right)) {
        if (side.count { blocks[it].text.any(Char::isWhitespace) } < 3) return null
        if (side.zipWithNext().any { (a, b) -> blocks[a].bottom > blocks[b].top }) return null
    }
    val overlap = minOf(blocks[left.last()].bottom, blocks[right.last()].bottom) -
        maxOf(blocks[left.first()].top, blocks[right.first()].top)
    val heights = body.map { blocks[it].bottom - blocks[it].top }.sorted()
    if (overlap < 2 * heights[heights.size / 2]) return null
    val ordered = if (rtl) right + left else left + right
    val result = (listOf(0) + ordered).joinToString("\n") { translations[it] }
    return result.takeUnless { it == output }
}
