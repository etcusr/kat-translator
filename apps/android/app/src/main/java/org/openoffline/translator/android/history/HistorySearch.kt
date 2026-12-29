package org.openoffline.translator.android.history

import org.openoffline.translator.android.TranslationEntry

internal object HistorySearch {
    const val PREVIEW = 320
    private val spaces = Regex("[\\p{Z}\\s]+")

    data class Hit(val entry: TranslationEntry, val original: Int, val translation: Int)

    /** Keep offsets instead of making a second copy of every matching transcript. */
    fun find(rows: List<TranslationEntry>, query: String, checkActive: () -> Unit = {}): List<Hit> {
        val terms = query.split(spaces).filter(String::isNotEmpty).distinct()
        return rows.mapNotNull { row ->
            checkActive()
            var source = -1
            var target = -1
            for (term in terms) {
                val a = row.original.indexOf(term, ignoreCase = true)
                val b = if (a == -1 || target == -1) row.translated.indexOf(term, ignoreCase = true) else -1
                if (a == -1 && b == -1) return@mapNotNull null
                if (source == -1) source = a
                if (target == -1) target = b
            }
            Hit(row, source, target)
        }
    }

    fun preview(text: String, match: Int): String {
        if (text.length <= PREVIEW) return text
        var start = (match - PREVIEW / 4).coerceIn(0, text.length - PREVIEW)
        var end = start + PREVIEW
        if (start > 0 && text[start].isLowSurrogate()) start--
        if (end < text.length && text[end].isLowSurrogate()) end++
        return (if (start > 0) "…" else "") + text.substring(start, end) + (if (end < text.length) "…" else "")
    }
}
