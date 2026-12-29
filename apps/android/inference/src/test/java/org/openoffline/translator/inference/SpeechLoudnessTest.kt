package org.openoffline.translator.inference

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.abs

class SpeechLoudnessTest {
    @Test fun exportPreservesEverySignedPcm16ValueAndClampsOutOfRangeSamples() {
        val samples = FloatArray(65536) { (it - 32768) / 32768f } + floatArrayOf(-2f, 1f, 2f)
        val file = java.io.File.createTempFile("pcm-roundtrip", ".wav")
        try {
            SpeechPlayer.writeWav(file, SpeechAudio(samples, 16000))
            val wav = java.nio.ByteBuffer.wrap(file.readBytes()).order(java.nio.ByteOrder.LITTLE_ENDIAN)
            assertEquals(44 + samples.size * 2, wav.remaining())
            assertEquals(wav.remaining() - 8, wav.getInt(4))
            assertEquals(samples.size * 2, wav.getInt(40))
            wav.position(44)
            for (value in -32768..32767) assertEquals(value, wav.short.toInt())
            assertEquals(-32768, wav.short.toInt())
            assertEquals(32767, wav.short.toInt())
            assertEquals(32767, wav.short.toInt())
            assertFalse(wav.hasRemaining())
        } finally { file.delete() }
    }

    @Test fun recordingGainChecksCancellationBetweenAnalysisWindows() {
        val samples = FloatArray(16000) { .02f }
        var checks = 0
        assertNull(SpeechLoudness.recordingGain(samples,16000) { ++checks == 3 })
        assertEquals(3, checks)
        assertEquals(SpeechLoudness.recordingGain(samples,16000),
            SpeechLoudness.recordingGain(samples,16000) { false })
    }

    @Test fun leadingPaddingLeavesGuardAndPreservesAllSpeechAndLaterPauses() {
        val speech = floatArrayOf(.0015f, .01f, -.3f) + FloatArray(1100) + floatArrayOf(-.002f, .3f)
        val source = FloatArray(517) { .0004f } + speech
        val raw = SpeechAudio(source.copyOf(), 16000)
        assertSame(raw, SpeechLoudness.trimLeadingSilence(raw))
        val input = SpeechAudio(FloatArray(8000) + source, 16000)
        val output = SpeechLoudness.trimLeadingSilence(input)
        val guard = output.samples.size - speech.size
        assertTrue(guard in 1280 until 1600)
        assertArrayEquals(speech, output.samples.copyOfRange(guard, output.samples.size), 0f)
        assertEquals(input.sampleRate, output.sampleRate)
        assertArrayEquals(FloatArray(8000) + source, input.samples, 0f)
        val quiet = SpeechAudio(FloatArray(8000) { .0002f }, 16000)
        assertSame(quiet, SpeechLoudness.trimLeadingSilence(quiet))
    }

    @Test fun quietSpeechUsesTheSameBoundedGainAsAppleWithoutMutatingRecognitionInput() {
        val raw=FloatArray(1600) { if(it%2==0).02f else -.02f }
        val original=raw.copyOf()
        val output=SpeechLoudness.normalize(SpeechAudio(raw,16000))
        assertEquals(4.0,SpeechLoudness.gain(raw,16000)!!,1e-6)
        assertEquals(.08f,output.samples[0],1e-6f)
        assertArrayEquals(original,raw,0f)
        assertNotSame(raw,output.samples)
    }
    @Test fun silenceDoesNotRaiseTheGainOfActiveSpeech() {
        val voice=FloatArray(320) { .08f }
        assertEquals(2.0,SpeechLoudness.gain(voice,16000)!!,1e-6)
        assertEquals(SpeechLoudness.gain(voice,16000),SpeechLoudness.gain(voice+FloatArray(3200),16000))
        assertNull(SpeechLoudness.gain(FloatArray(3200),16000))
        assertNull(SpeechLoudness.gain(FloatArray(320) { .001f },16000))
    }
    @Test fun loudPeaksAreSoftLimitedSymmetricallyAndInvalidInputIsNotAmplified() {
        assertTrue(abs(SpeechLoudness.adjusted(1f,4.0))<=.89f)
        assertEquals(-SpeechLoudness.adjusted(1f,4.0),SpeechLoudness.adjusted(-1f,4.0),0f)
        assertEquals(.5f,SpeechLoudness.adjusted(.5f,1.0),0f)
        assertEquals(1.0,SpeechLoudness.gain(FloatArray(320) { .5f },16000)!!,0f.toDouble())
        assertNull(SpeechLoudness.gain(floatArrayOf(Float.NaN),16000))
        // A bad partial window must invalidate the full recording, even after valid speech.
        for(invalid in listOf(Float.NaN,Float.POSITIVE_INFINITY,Float.NEGATIVE_INFINITY)) {
            assertNull(SpeechLoudness.gain(FloatArray(320) { .02f } + invalid,16000))
        }
        assertNull(SpeechLoudness.gain(floatArrayOf(.1f),0))
    }
    @Test fun sharedQuietRecordingReachesSpeechTargetWithoutChangingOriginalOrDuration() {
        val samples=FloatArray(1600) { if(it%2==0).02f else -.02f };val original=samples.copyOf()
        val file=java.io.File.createTempFile("quiet-shared-recording", ".wav")
        try {
            SpeechPlayer.writeWav(file,SpeechAudio(samples,16000),normalizeVolume=true)
            val bytes=file.readBytes();assertEquals(44+samples.size*2,bytes.size)
            for(i in samples.indices) {
                val value=((bytes[44+i*2].toInt() and 255) or (bytes[45+i*2].toInt() shl 8)).toShort().toFloat()/32768
                assertEquals(original[i]*8,value,2f/32768)
                assertTrue(abs(value)<.89f)
            }
            assertArrayEquals(original,samples,0f)
        } finally { file.delete() }
    }

    @Test fun pixelCaptureAndLegacyQuietHistoryReachTheSameTargetAsSynthesizedSpeech() {
        for(level in listOf(.008f,.0314f,.08f,.16f)) {
            val raw=FloatArray(3200) { if(it%2==0)level else -level }
            val output=SpeechLoudness.normalizeRecording(SpeechAudio(raw,16000))
            assertEquals(.16f,kotlin.math.abs(output.samples[0]),1e-6f)
            assertEquals(level,kotlin.math.abs(raw[0]),0f)
            assertArrayEquals(output.samples,SpeechLoudness.normalizeRecording(output).samples,1e-6f)
        }
        assertNull(SpeechLoudness.recordingGain(FloatArray(3200),16000))
        assertNull(SpeechLoudness.recordingGain(FloatArray(3200) { .001f },16000))
        assertTrue(SpeechLoudness.recordingGain(FloatArray(320) { .006f },16000)!!<=32)
    }

}
