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
        // Avoid boxed offsets and several filtered copies for every recursive split.
        val boundaries = IntArray(text.length + 1)
        var count = 0
        var next = iterator.next()
        while (next != java.text.BreakIterator.DONE) { boundaries[++count] = next; next = iterator.next() }
        require(count > 1) { "A single character exceeds the model context" }
        val middle = count / 2
        val radius = maxOf(1, count / 4)
        val candidates = maxOf(1, middle - radius)..minOf(count - 1, middle + radius)
        fun closer(index: Int, best: Int, anchor: Int = middle) =
            best < 0 || kotlin.math.abs(index - anchor) < kotlin.math.abs(best - anchor)
        fun digit(i: Int): Boolean = i in 0 until count &&
            boundaries[i + 1] - boundaries[i] == Character.charCount(text.codePointAt(boundaries[i])) &&
            Character.isDigit(text.codePointAt(boundaries[i]))
        fun separator(i: Int): Boolean = i in 0 until count &&
            boundaries[i + 1] - boundaries[i] == 1 && text[boundaries[i]] in ".,٫٬:/-−–：．，"
        // Keep signs, dates, times and decimals together, including in scripts
        // without spaces between words. A full stop after a number still ends a sentence.
        fun numericInterior(i: Int): Boolean =
            (digit(i - 1) && digit(i)) ||
            (text[boundaries[i] - 1] in "+−-" && digit(i)) ||
            (separator(i - 1) && digit(i - 2) && digit(i)) ||
            (separator(i) && digit(i - 1) && digit(i + 1))
        var sentence = -1
        var word = -1
        var blockedPoint = -1
        for(i in candidates) {
            val c = text[boundaries[i] - 1]
            when {
                c == '.' && numericInterior(i) -> if(closer(i, blockedPoint)) blockedPoint = i
                c in ".!?\n。！？" -> if(closer(i, sentence)) sentence = i
                c.isWhitespace() -> if(closer(i, word)) word = i
            }
        }
        // Only when a decimal point was the sole apparent sentence boundary,
        // select a nearby complete clause rather than changing more context.
        var cut = sentence
        if(cut < 0 && blockedPoint >= 0) {
            for(i in maxOf(candidates.first, blockedPoint-64)..minOf(candidates.last, blockedPoint+64)) {
                if(text[boundaries[i] - 1] in ";；" && closer(i, cut, blockedPoint)) cut = i
            }
        }
        if(cut < 0) cut = word
        if(cut < 0) {
            // A whole token can fill the central window and still fit in a
            // request by itself. Search outward before falling back to a hard cut.
            for(distance in 0..middle) {
                val left = middle - distance
                val right = middle + distance
                if(left > 0 && !numericInterior(left)) { cut = left; break }
                if(right < count && !numericInterior(right)) { cut = right; break }
            }
            if(cut < 0) cut = middle
        }
        return text.substring(0, boundaries[cut]) to text.substring(boundaries[cut])
    }
}
