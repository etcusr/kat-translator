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

    @Test fun silentSliceBreaksOverlapsWithoutLosingTheUnfinishedTail() {
        val t = KatImeTranscript()
        assertEquals("Нет.", t.accept("Нет.", false))
        assertEquals("", t.accept("", true))
        assertEquals("Нет, нельзя.", t.accept("Нет, нельзя.", true))
        assertEquals("", t.accept("Позвони мне…", false))
        assertEquals("", t.accept(" ", false))
        assertEquals("Позвони мне… Позвони мне завтра.", t.accept("Позвони мне завтра.", true))
        assertEquals("Нет. Нет, нельзя. Позвони мне… Позвони мне завтра.", t.original)
        assertFalse(t.hasTail)
    }

    @Test fun incompleteAmountCannotSwallowADifferentValueOnTheNextCut() {
        val t = KatImeTranscript()
        assertEquals("", t.accept("Цена 12.50…", false))
        assertEquals("Цена 12.50 1250 рублей.", t.accept("1250 рублей.", true))
        assertEquals("Цена 12.50 1250 рублей.", t.original)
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

    @Test fun uncertainSpeechKeepsTheOriginalAndWithdrawsTheWholeSuggestion() {
        val t = KatImeTranscript()
        t.accept("Сначала.", false)
        t.translated("First.")
        t.accept("Нет <unk>…", false, uncertain = true)
        assertTrue(t.reviewRequired)
        assertTrue(t.translationFailed)
        assertNull(t.translation)
        t.accept("Продолжение.", false)
        t.translated("A later translation.")
        assertEquals("Сначала. Нет <unk>… Продолжение.", t.original)
        assertNull(t.translation)
    }

    @Test fun trailingDraftNeverSplitsAPriceVersionOrUrlAtAPeriod() {
        for (ending in listOf("Цена 12.50…", "Версия 4.2...", "Сайт kat.example…")) {
            val t = KatImeTranscript()
            val complete = "Он ответил «Хорошо!»"
            assertEquals(complete, t.accept("$complete $ending", false))
            assertEquals("$complete $ending", t.original)
            assertEquals(ending, t.flush())
            assertEquals("", t.flush())
        }
    }

    @Test fun delayedVadLeavesTheBeginningOfTheNextWordInTheNextBlock() {
        // At 291.744 s VAD had just reported 768 ms of silence, but two
        // frames of the next word were already in the microphone buffer.
        val cuts = KatImeSpeechCuts()
        val base = 4_582_400
        val lastSpeech = 4_655_616 - base
        val onset = 4_666_880 - base
        val stop = 4_667_904 - base
        for (end in 512..stop step 512) {
            val quiet = end > lastSpeech && end <= onset
            cuts.frame(end, end <= lastSpeech, if (quiet) .00004f else .14f)
        }
        cuts.finish(stop)
        val work = drain(cuts)
        assertEquals(2, work.size)
        assertTrue(work.first().end in lastSpeech..onset)
        assertEquals(work.first().end, work.last().start)
        assertFalse(work.last().overlap)
        assertEquals(stop, work.last().end)
    }

    @Test fun preferTheLongestRecentPcmGapWhenVadNeverReportsSilence() {
        val cuts = KatImeSpeechCuts()
        for (end in 512..KatImeSpeechCuts.MAX step 512) {
            val quiet = end in 16 * rate..17 * rate || end in 19 * rate..19 * rate + rate / 3
            cuts.frame(end, true, if (quiet) .0002f else .09f)
        }
        cuts.finish(KatImeSpeechCuts.MAX)
        val work = drain(cuts)
        assertEquals(2, work.size)
        assertEquals(16.5, work.first().end.toDouble() / rate, .04)
        assertEquals(work.first().end, work.last().start)
        assertFalse(work.last().overlap)
        assertEquals(KatImeSpeechCuts.MAX, work.last().end)
    }

    @Test fun unfinishedEchoIsTranslatedOnceWithItsPunctuation() {
        for (forced in listOf(false, true)) {
            val t = KatImeTranscript()
            val first = "Мама читает интересную книгу."
            val second = "Позвони мне, когда будешь дома."
            assertEquals(first, t.accept("$first Позвони мне...", false))
            assertEquals("$first Позвони мне...", t.original)
            t.translated("Mom is reading an interesting book.")
            assertEquals(second, t.accept(second, forced))
            t.translated("Call me when you're home.")
            assertEquals("$first $second", t.original)
            assertEquals("Mom is reading an interesting book. Call me when you're home.", t.translation)
            assertEquals("", t.flush())
        }
    }

    @Test fun forcedCutCanContinueOneSentenceAndStopFlushesOnlyOnce() {
        val t = KatImeTranscript()
        assertEquals("", t.accept("Завтра начинается…", false))
        assertTrue(t.hasTail)
        assertEquals("Завтра начинается учебный год.", t.accept("учебный год.", true))
        assertFalse(t.hasTail)
        assertEquals("", t.accept("В следующий раз...", false))
        assertEquals("", t.accept("", false))
        assertEquals("В следующий раз...", t.flush())
        assertFalse(t.hasTail)
        assertEquals("", t.flush())
        assertEquals("Завтра начинается учебный год. В следующий раз...", t.original)
    }

    @Test fun preserveRepeatedSentencesAndSingleWordHesitations() {
        val t = KatImeTranscript()
        val phrase = "На вокзале нас ждали друзья."
        assertEquals(phrase, t.accept(phrase, false))
        assertEquals(phrase, t.accept(phrase, false))
        assertEquals("", t.accept("Я…", false))
        assertEquals("Я… я здесь.", t.accept("я здесь.", false))
        assertEquals("$phrase $phrase Я… я здесь.", t.original)
    }

    @Test fun fiveQuietFramesAreEnoughForATightGapBeforeTheLimit() {
        val cuts = KatImeSpeechCuts()
        for (frame in 1..625) {
            cuts.frame(frame * 512, true, if (frame in 591..595) .0001f else .17f)
        }
        cuts.finish(KatImeSpeechCuts.MAX)
        val work = drain(cuts)
        assertEquals(2, work.size)
        assertEquals(590 * 512 + 5 * 256, work.first().end)
        assertEquals(work.first().end, work.last().start)
        assertFalse(work.last().overlap)
    }

    @Test fun forcedCutResumesAWordWithTheOriginalCase() {
        val t = KatImeTranscript()
        assertEquals("", t.accept("Завтра начинается...", false))
        assertEquals("Завтра начинается учебный год.", t.accept("Начинается учебный год.", true))
        assertEquals("Завтра начинается учебный год.", t.original)
    }

    @Test fun onlyAnActualOverlapCanReplaceACompleteRepeatedPhrase() {
        val paused = KatImeTranscript()
        paused.accept("Позвони мне…", false)
        val repeated = "Позвони мне. Я дома."
        assertEquals("Позвони мне… $repeated", paused.accept(repeated, false))
        val forced = KatImeTranscript()
        forced.accept("Позвони мне…", false)
        assertEquals("Позвони мне.", forced.accept("Позвони мне.", true))
        assertEquals("", forced.flush())
    }
}
