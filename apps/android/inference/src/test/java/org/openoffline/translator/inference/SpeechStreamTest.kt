package org.openoffline.translator.inference
import org.junit.Assert.*
import org.junit.Test
class SpeechStreamTest {
    @Test fun partialAndBlockedWritesResumeFromTheUnconsumedSuffix() {
        for (gain in listOf(null, 3.0)) {
            val source = FloatArray(4099) { (it % 249 - 120) / 350f }
            val original = source.copyOf()
            val actual = FloatArray(source.size)
            var copied = 0
            var calls = 0
            var firstBuffer: FloatArray? = null
            writeSpeechBlocks(source, gain, { false }) { block, offset, length ->
                if (firstBuffer == null) firstBuffer = block
                assertSame(firstBuffer, block)
                if (gain == null) assertSame(source, block)
                else {
                    assertNotSame(source, block)
                    assertEquals(copied % 2048, offset)
                }
                val accepted = if (++calls % 3 == 0) 0 else minOf(length, 311)
                block.copyInto(actual, copied, offset, offset + accepted)
                copied += accepted
                accepted
            }
            assertEquals(source.size, copied)
            assertArrayEquals(original, source, 0f)
            val expected = if (gain == null) original else FloatArray(original.size) {
                SpeechLoudness.adjusted(original[it], gain)
            }
            assertArrayEquals(expected, actual, 0f)
        }
    }

    @Test fun interruptedAndFailedWritesDoNotRetryPendingOutput() {
        val samples = FloatArray(4096) { .1f }
        var calls = 0
        writeSpeechBlocks(samples, 2.0, { calls > 0 }) { _, _, _ -> calls++; 0 }
        assertEquals(1, calls)
        for (invalid in listOf(-1, 2049)) {
            assertThrows(IllegalStateException::class.java) {
                writeSpeechBlocks(samples, null, { false }) { _, _, _ -> invalid }
            }
        }
    }

    @Test fun silentLeadInDoesNotDisableNormalizationOfAllFollowingSpeech() {
        val stream=StreamingSpeechLoudness()
        val silence=FloatArray(16000)
        val opening=requireNotNull(stream.accept(SpeechAudio(silence,16000)))
        assertArrayEquals(silence,opening.samples,0f)
        val first=FloatArray(8000) { .04f }
        val second=FloatArray(8000) { -.04f }
        assertNull(stream.accept(SpeechAudio(first,16000)))
        val speech=requireNotNull(stream.accept(SpeechAudio(second,16000)))
        assertArrayEquals(FloatArray(8000) { .04f },first,0f)
        assertArrayEquals(FloatArray(8000) { -.04f },second,0f)
        assertArrayEquals(SpeechLoudness.normalize(SpeechAudio(first+second,16000)).samples,speech.samples,0f)
        val next=requireNotNull(stream.accept(SpeechAudio(FloatArray(128) { .08f },16000)))
        assertEquals(.32f,next.samples[0],.00001f)
        assertNull(stream.finish())
    }

    @Test fun shortFinalSpeechAfterSilenceIsNormalizedAndDeliveredOnlyOnce() {
        val stream=StreamingSpeechLoudness()
        repeat(2) {
            val quiet=FloatArray(12800) { .0001f }
            assertArrayEquals(quiet,requireNotNull(stream.accept(SpeechAudio(quiet,16000))).samples,0f)
        }
        val tail=SpeechAudio(FloatArray(1200) { .05f },16000)
        assertNull(stream.accept(tail))
        assertArrayEquals(SpeechLoudness.normalize(tail).samples,requireNotNull(stream.finish()).samples,0f)
        assertNull(stream.finish())
    }

    @Test fun failedWriterReleasesTheQueueAndRejectsLateSynthesis() {
        val stream=SpeechStream()
        stream.offer(floatArrayOf(.1f))
        stream.offer(floatArrayOf(.2f))
        val failure=IllegalStateException("Output unavailable")
        val thrown=assertThrows(IllegalStateException::class.java) {
            stream.drain { throw failure }
        }
        assertSame(failure,thrown)
        assertTrue(stream.stopped.get())
        assertFalse(stream.offer(floatArrayOf(.3f)))
        assertNull(stream.take())
    }

    @Test fun normalDrainDoesNotReportCancellation() {
        val stream=SpeechStream()
        stream.offer(floatArrayOf(.1f))
        stream.offer(floatArrayOf(.2f))
        stream.finish()
        val output=mutableListOf<Float>()
        stream.drain { output+=it.single() }
        assertEquals(listOf(.1f,.2f),output)
        assertFalse(stream.stopped.get())
    }

    @Test fun openingPcmMatchesFullNormalizationWithoutChangingTheSynthesisBuffer() {
        for(size in listOf(128,12800,48000)) {
            val original=FloatArray(size) { if(it%2==0).06f else -.05f }
            val input=SpeechAudio(original.copyOf(),16000)
            val stream=StreamingSpeechLoudness()
            val output=requireNotNull(stream.accept(input) ?: stream.finish())
            assertArrayEquals(original,input.samples,0f)
            assertArrayEquals(SpeechLoudness.normalize(input).samples,output.samples,0f)
            assertNull(stream.finish())
        }
    }

    @Test fun orderedDrainNeverReplaysAndRejectsLateFragments() {
        val q=SpeechStream();q.offer(floatArrayOf(1f,2f));q.offer(floatArrayOf(3f));q.finish()
        assertArrayEquals(floatArrayOf(1f,2f),q.take(),0f);assertArrayEquals(floatArrayOf(3f),q.take(),0f)
        assertNull(q.take());assertNull(q.take());assertFalse(q.offer(floatArrayOf(4f)))
    }
    @Test fun stopDropsQueuedAndWakesConsumer() {
        val q=SpeechStream();q.offer(floatArrayOf(1f));q.stop()
        assertFalse(q.offer(floatArrayOf(2f)));assertNull(q.take())
        val waiting=SpeechStream();val t=Thread { assertNull(waiting.take()) };t.start();waiting.stop();t.join(1000);assertFalse(t.isAlive)
    }
    @Test fun fixedLoudnessDoesNotJumpAtSentenceBoundary() {
        val n=StreamingSpeechLoudness()
        val first=requireNotNull(n.accept(SpeechAudio(FloatArray(16000) { .04f },16000)))
        val second=requireNotNull(n.accept(SpeechAudio(FloatArray(800) { .08f },16000)))
        assertEquals(16000,first.samples.size);assertEquals(800,second.samples.size)
        assertEquals(2f,second.samples[0]/first.samples[0],.00001f)
        assertTrue(second.samples.all { it.isFinite() && kotlin.math.abs(it)<=.89f })
    }
    @Test fun shortOpeningWaitsForRepresentativeGainAndFlushesOnce() {
        val n=StreamingSpeechLoudness()
        assertNull(n.accept(SpeechAudio(FloatArray(800) { .01f },16000)))
        val combined=requireNotNull(n.accept(SpeechAudio(FloatArray(16000) { .1f },16000)))
        assertEquals(16800,combined.samples.size);assertNull(n.finish())
        val short=StreamingSpeechLoudness()
        assertNull(short.accept(SpeechAudio(FloatArray(128) { .1f },16000)))
        assertEquals(128,requireNotNull(short.finish()).samples.size);assertNull(short.finish())
    }
    @Test fun openingBufferDeliversEveryChunkOnceAndFlushesShortUtterance() {
        val b=SpeechStartBuffer();val a=SpeechAudio(FloatArray(16000),16000)
        repeat(3) { assertTrue(b.accept(a).isEmpty()) }
        assertEquals(4,b.accept(a).size);assertEquals(1,b.accept(a).size)
        assertTrue(b.finish().isEmpty())
        val short=SpeechStartBuffer();assertTrue(short.accept(a).isEmpty())
        assertEquals(listOf(a),short.finish());assertTrue(short.finish().isEmpty())
    }
}
