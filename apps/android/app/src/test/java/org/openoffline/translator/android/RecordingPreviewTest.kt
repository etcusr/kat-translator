package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class RecordingPreviewTest {
    private fun session()=RecordingPreview("ru","en",true,true)
    @Test fun quotedAndNonLatinEndingsCommitWithoutAnExtraPeriod() {
        for(phrase in listOf("Он ответил «Да!»","She said “Go.”","「はい。」","هل أنت جاهز؟","ठीक है।","یہ ٹھیک ہے۔")) {
            val preview=session()
            val range=preview.next(48000,32000)!!
            assertTrue(phrase,preview.commit(range,"$phrase  ","ok","en"))
            assertEquals(phrase,preview.prepared().sourceText)
            assertEquals(phrase,RecordingPreview.sentence(phrase))
        }
    }
    @Test fun ellipsisWaitsForMoreSpeechAndSurvivesFinalFormatting() {
        for(fragment in listOf("Начало...","Начало…","Он сказал «Я...»")) {
            assertFalse(session().accepts(fragment))
            assertEquals(fragment,RecordingPreview.sentence(fragment))
        }
        assertFalse(session().accepts("«Да»"))
        assertFalse(session().accepts("  "))
        assertTrue(session().accepts("Я... вернусь."))
    }
    @Test fun silenceAndMinimumDurationMatchIosBoundary() {
        val s=session()
        assertNull(s.next(32000,24000))
        assertNull(s.next(16000,1))
        assertEquals(0 until 40000,s.next(40000,24000))
        assertNull(s.next(80000,60000)) // Never queue another native request.
    }
    @Test fun onlyCompletedSentenceAdvancesAndNextChunkDoesNotOverlap() {
        val s=session();val a=s.next(48000,32000)!!
        assertFalse(s.commit(a,"unfinished","translation","ru"))
        assertEquals(0,s.prepared().end)
        val b=s.next(96000,80000)!!
        assertEquals(0,b.first)
        assertTrue(s.commit(b,"First sentence.","Первое предложение.","en"))
        assertEquals(96000 until 144000,s.next(144000,128000))
        assertEquals("First sentence.",s.prepared().sourceText)
    }
    @Test fun cancellationRejectsStaleResultAndLongSnapshotFallsBack() {
        val s=session();val range=s.next(48000,32000)!!;s.cancel()
        assertFalse(s.commit(range,"Hello.","Привет.","en"))
        assertTrue(s.prepared().blocks.isEmpty())
        val large=session();assertNull(large.next(500000,480000));assertTrue(large.suspended)
    }
    @Test fun pauseOrBackgroundPreservesCommittedTextWithoutAcceptingLaterWork() {
        val s=session();assertTrue(s.commit(s.next(48000,32000)!!,"Привет!","Hello!","ru"))
        val next=s.next(96000,80000)!!;s.suspend()
        assertFalse(s.commit(next,"Нет.","No.","ru"))
        assertEquals("Hello!",s.prepared().translation)
    }
    @Test fun unpunctuatedRecognizerUsesSilenceBoundaryAndSentenceForm() {
        val s=RecordingPreview("ru","en",false,true,punctuated=false);val a=s.next(48000,32000)!!
        assertTrue(s.commit(a,RecordingPreview.sentence("я бы хотел заселиться"),"I would like to check in.","ru"))
        assertEquals("Я бы хотел заселиться.",s.prepared().sourceText)
        assertEquals("Уже готово!",RecordingPreview.sentence("уже готово!"))
        assertEquals("",RecordingPreview.sentence("  "))
        assertFalse(s.accepts(" "))
    }
}
