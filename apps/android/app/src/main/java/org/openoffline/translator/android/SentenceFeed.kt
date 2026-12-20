package org.openoffline.translator.android

import java.text.BreakIterator
import java.util.Locale
import java.util.concurrent.LinkedBlockingQueue

/** Hands finished sentences of a growing translation to speech while the model keeps writing.
 * Offered text is a prefix of the final output (greedy decoding only appends), so the spoken
 * pieces concatenate to the final translation. A sentence ends at terminal punctuation, optional
 * closing quotes/brackets and whitespace; pieces shorter than [minimum] wait for more text. */
internal class SentenceFeed(private val minimum: Int = 12) {
    private val queue = LinkedBlockingQueue<String>()
    private val end = String(charArrayOf('\u0000'))
    private var spoken = 0
    private var done = false

    @Synchronized fun offer(partial: String) {
        if (done || partial.length <= spoken) return
        val boundary = lastBoundary(partial, spoken)
        if (boundary < 0 || partial.substring(spoken, boundary).isBlank() || boundary - spoken < minimum) return
        emit(partial.substring(spoken, boundary)); spoken = boundary
    }

    /** Speaks whatever the final text adds after the already offered sentences, then ends the utterance. */
    @Synchronized fun finish(final: String) {
        if (done) return
        if (final.length > spoken) emit(final.substring(spoken))
        done = true; queue.add(end)
    }

    @Synchronized fun abort() { if (!done) { done = true; queue.clear(); queue.add(end) } }

    /** Blocks until the next sentence exists; ends after [finish] or [abort]. */
    fun sentences(): Sequence<String> = generateSequence { queue.take().takeUnless { it === end } }

    private fun emit(text: String) { if (text.isNotBlank()) queue.add(text.trim()) }

    companion object {
        private const val TERMINAL = ".!?…。！？"
        private const val CLOSING = ")]»\"'”’"
        /** A complete response with a long enough opening to cover the next synthesis.
         * Streaming translations already have their own sentence queue. */
        fun openingSentences(text: String, language: String): List<String>? {
            if (text.length !in 16..90) return null
            val sentences = BreakIterator.getSentenceInstance(Locale.forLanguageTag(language))
            sentences.setText(text)
            val cut = sentences.next()
            if (cut !in 1 until text.length) return null
            val first = text.substring(0, cut).trim()
            val rest = text.substring(cut).trim()
            if (first.length < 12 || rest.length !in 4..first.length || first.last() !in ".!?。！？।") return null
            if (first.last() == '.') {
                val word = first.takeLastWhile { !it.isWhitespace() }
                if (word.length <= 2 || (word.length == 3 && word.first().isUpperCase()) ||
                    '.' in word.dropLast(1) || rest.first().isLowerCase()) return null
            }
            return listOf(first, rest)
        }

        /** A single update (including the last Vox result) may contain a whole paragraph.
         * Use the locale's sentence boundaries without changing any source characters. */
        fun supertonicParts(text: String, language: String, opening: Boolean = true): List<String> {
            if (text.length <= 90) return listOf(text)
            val iterator = BreakIterator.getSentenceInstance(Locale.forLanguageTag(language))
            // Some Java sentence iterators miss Arabic question marks and danda.
            // These one-code-unit substitutions are only for locating boundaries.
            iterator.setText(text.replace('؟', '?').replace('।', '!'))
            val parts = mutableListOf<String>()
            var start = 0
            val minimum = if (language == "ja") 12 else 28
            var previous = 0
            var end = iterator.next()
            while (end != BreakIterator.DONE && end < text.length) {
                val sentence = text.substring(previous, end).trimEnd()
                val closing = sentence.trimEnd { it in CLOSING || it in "」』）" }
                val word = closing.takeLastWhile { !it.isWhitespace() }
                val abbreviation = closing.endsWith('.') && (word.length <= 2 ||
                    (word.length == 3 && word.first().isUpperCase()) || '.' in word.dropLast(1) ||
                    text[end].isLowerCase())
                if (end - start >= minimum && text.length - end >= 4 &&
                    closing.lastOrNull()?.let { it in ".!?。！？؟।" } == true && !abbreviation) {
                    parts += text.substring(start, end)
                    start = end
                }
                previous = end
                end = iterator.next()
            }
            parts += text.substring(start)
            // A short opening can drain before the next, longer sentence is rendered.
            // Keep the first two together if the second is over 20% longer.
            if (opening && parts.size >= 2 && parts[1].length * 5 > parts[0].length * 6) {
                val second = parts.removeAt(1)
                parts[0] += second
            }
            return parts
        }

        internal fun lastBoundary(text: String, from: Int): Int {
            var result = -1
            for (index in from until text.length) {
                val c = text[index]
                if (c !in TERMINAL) continue
                var next = index + 1
                while (next < text.length && text[next] in CLOSING) next++
                // CJK full stops need no following space; others require one, which also skips decimals.
                if (next < text.length && (c in "。！？" || text[next].isWhitespace())) result = next
            }
            return result
        }
    }
}
