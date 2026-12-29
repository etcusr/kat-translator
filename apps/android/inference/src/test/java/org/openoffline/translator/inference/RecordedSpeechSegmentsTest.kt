package org.openoffline.translator.inference
import org.junit.Test
import org.junit.Assert.*
class RecordedSpeechSegmentsTest {
    @Test fun pausesSplitButNoSampleIsSkipped() {
        val size=65*16000
        val activity=BooleanArray((size+511)/512) { i -> i*512 !in 20*16000..21*16000 && i*512 !in 42*16000..43*16000 }
        val parts=RecordedSpeechSegments.plan(size,activity)
        assertEquals(3,parts.size);assertEquals(0,parts.first().start);assertEquals(size,parts.last().end)
        parts.zipWithNext().forEach { (a,b) -> assertEquals(a.end,b.start);assertFalse(b.overlapsPrevious) }
    }
    @Test fun continuousSpeechIsBoundedAndOverlapsInsteadOfLosingWordAtCut() {
        val size=80*16000
        val parts=RecordedSpeechSegments.plan(size,BooleanArray((size+511)/512) { true })
        assertEquals(size,parts.last().end)
        assertTrue(parts.all { it.end-it.start<=30*16000 })
        parts.zipWithNext().forEach { (a,b) -> assertEquals(8000,a.end-b.start);assertTrue(b.overlapsPrevious) }
    }
    @Test fun leadingAndTrailingSilenceDoNotBecomeEmptySessions() {
        val size=10*16000
        val parts=RecordedSpeechSegments.plan(size,BooleanArray((size+511)/512) { i -> i*512 in 2*16000..6*16000 })
        assertEquals(listOf(RecordedSpeechSegments.Slice(0,size)),parts)
    }
    @Test fun forcedOverlapIsMergedButRepeatedUtterancesRemain() {
        assertEquals("Встреча завтра в Москве",RecordedSpeechSegments.append("Встреча завтра","Завтра в Москве",true))
        assertEquals("да да",RecordedSpeechSegments.append("да","да",false))
    }

    @Test fun overlapMustNotEraseDifferentNumbersOrUnits() {
        for ((left, right) in listOf(
            "12.50" to "1250", "12,50" to "1250", "−5" to "+5", ".5" to "5",
            "9:30" to "930", "10%" to "10", "€20" to "$20", "2/3" to "23",
            "A-12" to "A12"
        )) {
            assertEquals("$right далее", RecordedSpeechSegments.newWords("итого $left", "$right далее", true))
        }
        assertEquals("евро", RecordedSpeechSegments.newWords("Итого 12,50.", "12,50 евро", true))
        assertEquals("спасибо", RecordedSpeechSegments.newWords("Он сказал «Нет!»", "нет, спасибо", true))
    }

    @Test fun aSilentSliceCannotRemoveAnotherUtteranceAfterTheGap() {
        val text = RecordedSpeechSegments.TranscriptBuffer()
        text.add("Скажи нет", false)
        text.add(" ", true)
        text.add("Нет, нельзя", true)
        text.add("нельзя идти", true)
        assertEquals("Скажи нет Нет, нельзя идти", text.toString())
    }

    @Test fun aShortSliceDoesNotBorrowWordsFromEarlierAudio() {
        val text = RecordedSpeechSegments.TranscriptBuffer()
        text.add("До свидания", false)
        text.add("свидания", true)
        text.add("До свидания ещё раз", true)
        assertEquals("До свидания До свидания ещё раз", text.toString())
    }
}
