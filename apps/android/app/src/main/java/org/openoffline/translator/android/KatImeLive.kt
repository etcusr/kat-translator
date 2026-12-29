package org.openoffline.translator.android

import org.openoffline.translator.inference.RecordedSpeechSegments

/**
 * The audio thread plans cuts even when the inference worker is behind. Only
 * sample offsets are queued. Unstable drafts are replaceable and never queued.
 */
internal class KatImeSpeechCuts {
    data class Part(val start: Int, val end: Int, val overlap: Boolean, val speech: Boolean, val draft: Boolean = false) {
        // A trailing silence after a forced cut must not replay old words.
        fun hasSignal(samples: FloatArray): Boolean {
            val first = if (overlap) OVERLAP else 0
            val threshold = if (speech) .0001f else .001f
            for (i in first until samples.size) if (kotlin.math.abs(samples[i]) > threshold) return true
            return false
        }
    }

    companion object {
        const val RATE = RecordedSpeechSegments.RATE
        const val MAX = 20 * RATE
        const val OVERLAP = RATE / 2
        private const val MIN = 4 * RATE
        private const val PAUSE = RATE * 3 / 4
        private const val SEARCH_FROM = MAX - 6 * RATE
        private const val MIN_GAP = RATE * 160 / 1000
    }

    private val pending = ArrayDeque<Part>()
    private var start = 0
    private var end = 0
    private var lastSpeech = 0
    private var boundary = 0
    private var lastDraft = 0
    private var overlap = false
    private var finished = false

    private var peak = 0f
    private var gap = 0
    private var lastGapEnd = 0
    private var longestGap = 0
    private var split = 0

    @Synchronized fun frame(position: Int, speech: Boolean, rms: Float = 1f) {
        if (finished) return
        // VAD may bridge short pauses. Remember the centre of the longest
        // low-energy gap near the limit, without buffering any extra PCM.
        peak = maxOf(peak, rms)
        if (peak > 0f && rms <= minOf(.006f, peak / 12)) {
            gap += position - end
            if (gap >= MIN_GAP) lastGapEnd = position
            val recent = minOf(gap, position - start - SEARCH_FROM)
            if (recent >= MIN_GAP && recent >= longestGap) {
                longestGap = recent
                split = position - recent / 2
            }
        } else {
            gap = 0
        }
        end = position
        if (speech) lastSpeech = end
        val quiet = end - lastSpeech
        // VAD can lag the microphone by several frames. If sound has resumed,
        // leave its onset and a little leading silence for the next phrase.
        if (lastSpeech > boundary && end - start >= MIN && quiet >= PAUSE) {
            cutAtPause()
        } else if (end - start >= MAX) {
            when {
                lastSpeech > boundary && quiet >= RATE / 4 -> cutAtPause()
                split != 0 -> cut(false, split)
                else -> cut(true)
            }
        }
    }

    private fun cutAtPause() {
        val resumed = lastGapEnd > lastSpeech && end - lastGapEnd in 1..RATE / 4
        cut(false, if (resumed) lastGapEnd - MIN_GAP / 2 else end)
    }

    private fun cut(forced: Boolean, at: Int = end) {
        pending.addLast(Part(start, at, overlap, lastSpeech > boundary))
        boundary = at
        overlap = forced
        start = if (forced) at - OVERLAP else at
        lastDraft = maxOf(lastDraft, at)
        peak = 0f
        gap = 0
        lastGapEnd = 0
        longestGap = 0
        split = 0
    }

    // Called after the recorder worker has joined. No duplicate overlap-only tail.
    @Synchronized fun finish(samples: Int) {
        if (finished) return
        finished = true
        end = samples
        if (end > boundary) cut(false)
    }

    @Synchronized fun next(): Part? {
        pending.removeFirstOrNull()?.let { return it }
        if (finished || end - lastDraft < RATE || lastSpeech <= lastDraft) return null
        lastDraft = end
        return Part(maxOf(start, end - 8 * RATE), end, false, true, draft = true)
    }
}

/** Only the single inference worker mutates the transcript. A translation is
 * offered for insertion only if all of its source blocks have a translation. */
internal class KatImeTranscript {
    private val source = StringBuilder()
    private val target = StringBuilder()
    private var previous = ""
    private var unfinished = ""
    var translationFailed = false
        private set
    var reviewRequired = false
        private set
    val hasTail get() = unfinished.isNotEmpty()
    val original get() = if (hasTail) "$source $unfinished".trimStart() else source.toString()
    val translation get() = target.toString().takeIf { !translationFailed && it.isNotBlank() }

    fun accept(raw: String, overlap: Boolean, uncertain: Boolean = false): String {
        if (uncertain) {
            // A single unverified block invalidates the whole suggested reply.
            reviewRequired = true
            translationFailed = true
            target.clear()
        }
        if (raw.isBlank()) {
            // An empty final slice separates the next overlap from earlier words.
            previous = ""
            return ""
        }
        val resuming = hasTail
        val words = when {
            resuming && previous.isBlank() -> "$unfinished ${raw.trim()}"
            resuming -> resume(raw.trim(), overlap)
            else -> RecordedSpeechSegments.newWords(previous, raw, overlap)
        }
        previous = raw
        unfinished = ""
        // A recognizer can finish an incomplete phrase with an ellipsis.
        // Show it now but wait one block before translating it. Never defer
        // a whole string of unfinished blocks or change completed sentences.
        if (words.endsWith("...") || words.endsWith("…")) {
            val split = completedPrefix(words.trimEnd('.', '…'))
            if (split > 0 || !resuming) {
                unfinished = words.substring(split).trim()
                return commit(words.take(split))
            }
        }
        return commit(words)
    }

    /** A dot inside a price, version or address cannot end the translated prefix.
     * Keep any closing quote with the sentence that preceded the unfinished tail. */
    private fun completedPrefix(text: String): Int {
        for (i in text.indices.reversed()) {
            val mark = text[i]
            if (mark !in ".!?。！？؟۔।॥") continue
            var end = i + 1
            while (end < text.length && text[end] in ")]}»\"'”’」』）】") end++
            if (mark == '.' && (text.getOrNull(i - 1) == '.' ||
                    end < text.length && !text[end].isWhitespace())) continue
            return end
        }
        return 0
    }

    private fun resume(next: String, overlap: Boolean): String {
        val prefix = unfinished.trimEnd('.', '…').trimEnd()
        val left = prefix.split(Regex("\\s+"))
        val right = next.split(Regex("\\s+"))
        val shared = RecordedSpeechSegments.sharedWords(left, right)
        if (shared == 0) return if (overlap) "$prefix $next" else "$unfinished $next"
        // Across an ordinary pause only collapse an unmistakable continuation.
        // Repeated complete sentences and single-word hesitations are intentional.
        val last = right[shared - 1]
        if (!overlap && (shared < 2 || shared == right.size || RecordingPreview.completeSentence(last))) {
            return "$unfinished $next"
        }
        // Keep the original casing and the recognition of the complete ending.
        val punctuation = last.takeLastWhile { it in ".,;:!?…。，；：！？؟۔।॥" }
        val rest = right.drop(shared).joinToString(" ")
        return "$prefix$punctuation $rest".trimEnd()
    }

    /** Stop can coincide with a cut, or be followed only by silence. */
    fun flush(): String = commit(unfinished.also { unfinished = "" })

    private fun commit(words: String): String {
        if (words.isBlank()) return ""
        val sentence = RecordingPreview.sentence(words)
        if (source.isNotEmpty()) source.append(' ')
        source.append(sentence)
        return sentence
    }

    fun translated(answer: String?) {
        if (answer.isNullOrBlank()) {
            translationFailed = true
        } else if (!translationFailed) {
            if (target.isNotEmpty()) target.append(' ')
            target.append(answer.trim())
        }
    }
}
