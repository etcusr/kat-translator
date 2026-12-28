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
    }

    private val pending = ArrayDeque<Part>()
    private var start = 0
    private var end = 0
    private var lastSpeech = 0
    private var boundary = 0
    private var lastDraft = 0
    private var overlap = false
    private var finished = false

    @Synchronized fun frame(position: Int, speech: Boolean) {
        if (finished) return
        end = position
        if (speech) lastSpeech = end
        val quiet = end - lastSpeech
        // VAD only chooses boundaries. Keep the samples on both sides.
        if (lastSpeech > boundary && end - start >= MIN && quiet >= PAUSE) {
            cut(false)
        } else if (end - start >= MAX) {
            // With no positive VAD result there is no trustworthy pause.
            cut(lastSpeech <= boundary || quiet < RATE / 4)
        }
    }

    private fun cut(forced: Boolean) {
        pending.addLast(Part(start, end, overlap, lastSpeech > boundary))
        boundary = end
        overlap = forced
        start = if (forced) end - OVERLAP else end
        lastDraft = end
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
    var translationFailed = false
        private set
    val original get() = source.toString()
    val translation get() = target.toString().takeIf { !translationFailed && it.isNotBlank() }

    fun accept(raw: String, overlap: Boolean): String {
        val words = RecordedSpeechSegments.newWords(previous, raw, overlap)
        if (words.isEmpty()) return ""
        val sentence = RecordingPreview.sentence(words)
        if (source.isNotEmpty()) source.append(' ')
        source.append(sentence)
        previous = sentence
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
