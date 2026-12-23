package org.openoffline.translator.android

/** Same sentence/word-first recursive partitioning as OfflineCore.TextSegments.
 * Keep every source character, never truncate or split a surrogate pair. */
object TextSegments {
    /** Structural whitespace belongs to the source plan, not an Index request. */
    fun splitForTranslation(text:String,fits:(String)->Boolean):List<String> =
        split(text) { part -> part.isBlank() || fits(part) }

    fun split(text: String, fits: (String) -> Boolean): List<String> {
        if (text.isEmpty()) return emptyList()
        if (fits(text)) return listOf(text)
        val (left, right) = bisect(text)
        return split(left, fits) + split(right, fits)
    }
    fun bisect(text: String): Pair<String, String> {
        val iterator = java.text.BreakIterator.getCharacterInstance(java.util.Locale.ROOT)
        iterator.setText(text)
        val boundaries = mutableListOf<Int>()
        var next = iterator.first()
        while (next != java.text.BreakIterator.DONE) { boundaries.add(next); next = iterator.next() }
        val count = boundaries.size - 1
        require(count > 1) { "A single character exceeds the model context" }
        val middle = count / 2
        val candidates = (1 until count).filter { kotlin.math.abs(it - middle) <= maxOf(1, count / 4) }
        fun digit(i: Int): Boolean = i in 0 until count &&
            boundaries[i + 1] - boundaries[i] == Character.charCount(text.codePointAt(boundaries[i])) &&
            Character.isDigit(text.codePointAt(boundaries[i]))
        fun separator(i: Int): Boolean = i in 0 until count &&
            boundaries[i + 1] - boundaries[i] == 1 && text[boundaries[i]] in ".,"
        // A decimal/grouping separator is not a sentence boundary; protect
        // the numeric token even in the no-space fallback where possible.
        fun numericInterior(i: Int): Boolean =
            (digit(i - 1) && digit(i)) ||
            (separator(i - 1) && digit(i - 2) && digit(i)) ||
            (separator(i) && digit(i - 1) && digit(i + 1))
        val sentences = candidates.filter { text[boundaries[it] - 1] in ".!?\n。！？" && !numericInterior(it) }
        val words = candidates.filter { text[boundaries[it] - 1].isWhitespace() }
        // Only when a decimal point was the sole apparent sentence boundary,
        // select a nearby complete clause rather than changing more context.
        val blockedPoint = if (sentences.isEmpty()) candidates.filter {
            text[boundaries[it] - 1] == '.' && numericInterior(it)
        }.minByOrNull { kotlin.math.abs(it - middle) } else null
        val nearbyClause = blockedPoint?.let { anchor ->
            candidates.filter { kotlin.math.abs(it - anchor) <= 64 && text[boundaries[it] - 1] in ";；" }
                .minByOrNull { kotlin.math.abs(it - anchor) }
        }
        val cut = nearbyClause ?: sentences.ifEmpty { words.ifEmpty { candidates.filter { !numericInterior(it) } } }.minByOrNull { kotlin.math.abs(it - middle) } ?: middle
        return text.substring(0, boundaries[cut]) to text.substring(boundaries[cut])
    }
}
