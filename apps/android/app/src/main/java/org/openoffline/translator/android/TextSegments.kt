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
        val lower = maxOf(1, middle - radius)
        val upper = minOf(count - 1, middle + radius)
        fun digit(i: Int): Boolean = i in 0 until count &&
            boundaries[i + 1] - boundaries[i] == Character.charCount(text.codePointAt(boundaries[i])) &&
            Character.isDigit(text.codePointAt(boundaries[i]))
        fun separator(i: Int): Boolean = i in 0 until count &&
            boundaries[i + 1] - boundaries[i] == 1 && text[boundaries[i]] in ".,٫٬:/-−‑–：．，'’\u2009\u00a0\u202f"
        fun prefix(i: Int): Boolean = i in 0 until count &&
            (text[boundaries[i]] in "+−-＋－" ||
                Character.getType(text.codePointAt(boundaries[i])) == Character.CURRENCY_SYMBOL.toInt())
        fun numericInterior(i: Int): Boolean {
            if (digit(i - 1)) return digit(i) || (separator(i) && digit(i + 1)) ||
                text[boundaries[i]] in "%‰％"
            if (digit(i)) return prefix(i - 1) || (separator(i - 1) && digit(i - 2))
            return prefix(i - 1) && prefix(i) && digit(i + 1)
        }
        fun word(i: Int) = text[boundaries[i] - 1].isWhitespace() && !numericInterior(i)
        fun nearest(distance: Int, valid: (Int) -> Boolean): Int? {
            for (delta in 0..distance) {
                val left = middle - delta
                if (left > 0 && valid(left)) return left
                val right = middle + delta
                if (delta > 0 && right < count && valid(right)) return right
            }
            return null
        }
        fun boundary(): Int {
            // Periods and question marks inside URLs or email are not sentence ends.
            nearest(radius) { i ->
                val c = text[boundaries[i] - 1]
                c in "\n\r\u2028\u2029。！？" || (c in ".!?" && text[boundaries[i]].isWhitespace())
            }?.let { return it }
            val point = nearest(radius) { i -> text[boundaries[i] - 1] == '.' && numericInterior(i) }
            if (point != null) {
                for (delta in 0..64) {
                    val left = point - delta
                    val right = point + delta
                    if (left >= lower && text[boundaries[left] - 1] in ";；") return left
                    if (right <= upper && text[boundaries[right] - 1] in ";；") return right
                }
            }
            nearest(radius, ::word)?.let { return it }
            if (text[boundaries[upper]].isWhitespace() && !numericInterior(upper)) return upper
            // When the whole central window is inside one token, move outside
            // the window before resorting to a hard cut inside the token.
            if (numericInterior(middle) || (lower - 1..upper).any { text[boundaries[it]] in ".@:/?" })
                nearest(middle, ::word)?.let { return it }
            return nearest(middle) { !numericInterior(it) } ?: middle
        }
        val cut = boundary()
        return text.substring(0, boundaries[cut]) to text.substring(boundaries[cut])
    }
}
