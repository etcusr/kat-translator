package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class KatImeLiveTest {
    private val rate = KatImeSpeechCuts.RATE

    /** Feed 512-sample frames, including a final short AudioRecord read. */
    private fun feed(cuts: KatImeSpeechCuts, start: Int, end: Int, speech: (Int) -> Boolean) {
        var pos = start
        while (pos < end) {
            pos = minOf(end, pos + 512)
            cuts.frame(pos, speech(pos))
        }
    }

    private fun drain(cuts: KatImeSpeechCuts) = generateSequence { cuts.next() }.toList()

    @Test fun liveCutBeforeStopAndShortTailExactlyOnce() {
        val cuts = KatImeSpeechCuts()
        feed(cuts, 0, rate * 4) { it < rate * 3 }
        val live = requireNotNull(cuts.next())
        assertFalse(live.draft)
        assertFalse(live.overlap)
        assertEquals(0, live.start)
        assertEquals(rate * 4, live.end)
        assertNull(cuts.next())
        val total = live.end + 710
        feed(cuts, live.end, total) { true }
        cuts.finish(total)
        cuts.finish(total)
        val tail = drain(cuts).single()
        assertFalse(tail.draft)
        assertEquals(live.end, tail.start)
        assertEquals(total, tail.end)
        assertNull(cuts.next())
    }

    @Test fun unstablePreviewsDoNotConsumeAudioOrBuildABacklog() {
        val cuts = KatImeSpeechCuts()
        feed(cuts, 0, rate) { true }
        assertTrue(requireNotNull(cuts.next()).draft)
        feed(cuts, rate, 16 * rate) { true }
        val latest = requireNotNull(cuts.next())
        assertTrue(latest.draft)
        assertEquals(8 * rate, latest.start)
        assertNull(cuts.next())
        cuts.finish(16 * rate)
        val final = drain(cuts).single()
        assertEquals(0, final.start)
        assertEquals(16 * rate, final.end)
        assertFalse(final.draft)
    }

    @Test fun fastStopAtForcedBoundaryDoesNotEmitOverlapByItself() {
        val cuts = KatImeSpeechCuts()
        feed(cuts, 0, KatImeSpeechCuts.MAX) { true }
        cuts.finish(KatImeSpeechCuts.MAX)
        val only = drain(cuts).single()
        assertEquals(0, only.start)
        assertEquals(KatImeSpeechCuts.MAX, only.end)
    }

    @Test fun pausesAndContinuousSpeechBothCoverAllTenMinutesWithASlowWorker() {
        val duration = 600 * rate
        for (continuous in listOf(false, true)) {
            val cuts = KatImeSpeechCuts()
            feed(cuts, 0, duration) { continuous || it % (7 * rate) <= 5 * rate }
            // No consumer ran during recording. Only sample offsets waited.
            cuts.finish(duration)
            val work = drain(cuts)
            assertTrue(work.size in 30..151)
            var cursor = 0
            for (p in work) {
                assertFalse(p.draft)
                assertEquals(cursor - (if (p.overlap) KatImeSpeechCuts.OVERLAP else 0), p.start)
                assertTrue(p.end > cursor)
                assertTrue(p.end - p.start <= KatImeSpeechCuts.MAX + 512)
                cursor = p.end
            }
            assertEquals(duration, cursor)
            assertEquals(continuous, work.drop(1).all { it.overlap })
        }
    }

    @Test fun pauseBoundariesKeepDeliberateRepetitionsAndForcedOverlapsDoNotRetranslate() {
        val t = KatImeTranscript()
        assertEquals("Наш поезд в Москву.", t.accept("наш поезд в Москву", false))
        t.translated("Our train to Moscow.")
        assertEquals("Уже здесь.", t.accept("в Москву уже здесь", true))
        t.translated("It's already here.")
        assertEquals("", t.accept("здесь", true))
        assertEquals("Здесь.", t.accept("здесь", false))
        t.translated("Here.")
        assertEquals("Наш поезд в Москву. Уже здесь. Здесь.", t.original)
        assertEquals("Our train to Moscow. It's already here. Here.", t.translation)
    }

    @Test fun anUncertainDetectorStillCoversTheRecording() {
        val cuts = KatImeSpeechCuts()
        val end = 43 * rate
        feed(cuts, 0, end) { false }
        cuts.finish(end)
        val work = drain(cuts)
        assertEquals(3, work.size)
        assertTrue(work.drop(1).all { it.overlap })
        assertEquals(end, work.last().end)
        assertTrue(work.last().hasSignal(FloatArray(work.last().end - work.last().start) { .02f }))
    }

    @Test fun overlapOnlyAudioIsNotTranscribedTwice() {
        val part = KatImeSpeechCuts.Part(500, 500 + KatImeSpeechCuts.OVERLAP + 1, overlap = true, speech = false)
        val audio = FloatArray(part.end - part.start) { if (it < KatImeSpeechCuts.OVERLAP) .12f else 0f }
        assertFalse(part.hasSignal(audio))
        audio[audio.lastIndex] = .2f
        assertTrue(part.hasSignal(audio))
    }

    @Test fun missingTranslationDoesNotOfferAnIncompleteReply() {
        val t = KatImeTranscript()
        t.accept("один", false)
        t.translated("One.")
        t.accept("два", false)
        t.translated(null)
        t.accept("три", false)
        assertEquals("Один. Два. Три.", t.original)
        assertTrue(t.translationFailed)
        assertNull(t.translation)
    }
}
