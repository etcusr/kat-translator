package org.openoffline.translator.android

import java.text.Normalizer
import java.util.Locale

/** Preserve only an explicitly spelled, unambiguous Vietnamese street name. */
internal object VoxVietnameseStreet {
    private const val word = """(?=\p{Lu})\p{IsLatin}[\p{IsLatin}\p{M}]{1,39}"""
    private const val name = """($word(?:\h+$word){1,3})"""
    private const val russianCue = """(?iu:улиц[аеуы]|улицей|ул\.)"""
    private const val vietnameseCue = """(?iu:đường)"""
    private val sourcePattern = Regex("""(?<![\p{L}\p{M}])$russianCue\h+$name(?=\h*(?:[,.;!?]|$))""")
    private val targetPattern = Regex("""(?<![\p{L}\p{M}])$vietnameseCue\h+$name(?=\h*(?:[,.;!?]|$))""")
    private val sourceCues = Regex("""(?<![\p{L}\p{M}])$russianCue(?![\p{L}\p{M}])""")
    private val targetCues = Regex("""(?<![\p{L}\p{M}])$vietnameseCue(?![\p{L}\p{M}])""")
    private val vietnameseMark = Regex("[\\u1EA0-\\u1EF9ĂăĐđƠơƯư]")
    private val latin = Regex("""\p{IsLatin}""")
    private val marks = Regex("""\p{M}""")

    private fun folded(word: String) =
        marks.replace(Normalizer.normalize(word.lowercase(Locale.ROOT), Normalizer.Form.NFD), "").replace('đ', 'd')

    private fun distance(a: String, b: String): Int {
        var row = IntArray(b.length + 1) { it }
        for ((i, c) in a.withIndex()) {
            val next = IntArray(b.length + 1)
            next[0] = i + 1
            for ((j, d) in b.withIndex())
                next[j + 1] = minOf(next[j] + 1, row[j + 1] + 1, row[j] + if (c == d) 0 else 1)
            row = next
        }
        return row.last()
    }

    fun restore(answer: String, original: String, source: String, target: String, completeInput: Boolean = true): String {
        if (source != "ru" || target != "vi" || !completeInput ||
            sourceCues.findAll(original).count() != 1 || targetCues.findAll(answer).count() != 1) return answer
        val sourceName = sourcePattern.findAll(original).singleOrNull()?.groups?.get(1) ?: return answer
        val targetName = targetPattern.findAll(answer).singleOrNull()?.groups?.get(1) ?: return answer
        val given = sourceName.value
        val generated = targetName.value
        if (given == generated || !vietnameseMark.containsMatchIn(Normalizer.normalize(given, Normalizer.Form.NFC)) ||
            latin.containsMatchIn(original.removeRange(sourceName.range))) return answer
        val a = given.split(Regex("""\h+""")).map(::folded)
        val b = generated.split(Regex("""\h+""")).map(::folded)
        if (a.size != b.size || a.dropLast(1) != b.dropLast(1) ||
            a.last().take(2) != b.last().take(2) || distance(a.last(), b.last()) > 3) return answer
        return answer.replaceRange(targetName.range, given)
    }
}
