package org.openoffline.translator.inference

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CancellationException
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test

class TinySpeechTest {
    @Test fun leadingSilenceAndCompactEnglishEndpoint() {
        val audio = floatArrayOf(0.75f, -0.5f)
        val padded = tinySpeechInput(audio, false)
        assertEquals(4802, padded.size)
        assertTrue(padded.take(4800).all { it == 0f })
        assertArrayEquals(audio, padded.copyOfRange(4800, 4802), 0f)
        val english = tinySpeechInput(audio, true)
        assertEquals(9602, english.size)
        assertEquals(-0.5f, english[4801], 0f)
        val recovery=tinySpeechInput(audio,true,recoverOnset=true)
        assertEquals(11202,recovery.size)
        assertTrue(recovery.take(6400).all { it == 0f })
        assertArrayEquals(audio,recovery.copyOfRange(6400,6402),0f)
        assertEquals(480000 + 6400 + 4800, tinySpeechInput(FloatArray(480000), true, true).size)
        assertTrue(english.takeLast(4800).all { it == 0f })
        assertEquals(480001 + 4800, tinySpeechInput(FloatArray(480001), true).size)
    }

    @Test fun onlySustainedEarlyAudioCanTriggerRecoveryOfALateEnglishOnset() {
        val original=TinyDraft("The train arrives.",1.76)
        val audio=FloatArray(32000) { .1f }
        assertTrue(original.missedOnset(audio))
        assertFalse(original.copy(firstWordSeconds=.8).missedOnset(audio))
        assertFalse(original.copy(firstWordSeconds=Double.NaN).missedOnset(audio))
        assertFalse(original.missedOnset(FloatArray(480001){.1f}))
        assertFalse(original.missedOnset(FloatArray(32000)))
        assertFalse(original.missedOnset(FloatArray(32000).apply { this[0]=1f }))
        val full=TinyDraft("Wait until the train arrives!",.36)
        assertEquals(full,original.withRecoveredStart(full))
        assertEquals(original,original.withRecoveredStart(full.copy(firstWordSeconds=1.6)))
        assertEquals(original,original.withRecoveredStart(full.copy(text="Wait until the train leaves")))
        assertEquals(original,original.withRecoveredStart(full.copy(text="train arrives")))
    }

    @Test fun rejectsWrongLanguageAndMissingModelBeforeNativeCall() {
        TinySpeech().use { speech ->
            assertThrows(IllegalArgumentException::class.java) {
                speech.transcribe(TinySpeechPack.EAST, "absent", { error("unexpected read") }, floatArrayOf(1f), "de") {}
            }
            assertThrows(IllegalArgumentException::class.java) {
                speech.prepare(TinySpeechPack.EAST, "absent", { error("unexpected read") }) {}
            }
            assertEquals(0, speech.loads)
        }
    }

    /** Optional language controls, one little-endian 16 kHz mono PCM per Kat language id. */
    @Test fun everyDecoderReturnsText() {
        val dir = System.getenv("KAT_TINYASR_HOST")
        val audio = System.getenv("KAT_TINYASR_LANGUAGE_PCM")
        assumeTrue(dir != null && audio != null)
        val root = File(requireNotNull(dir))
        val detector = { File(root, TinySpeechPack.VAD).readBytes() }
        TinySpeech().use { speech ->
            for (pack in TinySpeechPack.entries) {
                val path = File(root, "models/${pack.slug}.tzf.gz").absolutePath
                for (id in pack.languages) {
                    val raw = File(requireNotNull(audio), "$id.pcm").readBytes()
                    val data = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                    val pcm = FloatArray(data.remaining()) { data.get().toFloat() / 32768f }
                    val result = speech.transcribe(pack, path, detector, pcm, id) {}
                    assertTrue("${pack.slug} / $id", result.isNotBlank())
                }
            }
            assertEquals(TinySpeechPack.entries.size, speech.loads)
        }
    }

    /** Opt-in desktop test for the exact Kotlin/JNI bridge using synthetic PCM and pinned weights. */
    @Test fun realNativeFilesCancellationAndPackSwitching() {
        val dir = System.getenv("KAT_TINYASR_HOST")
        assumeTrue(dir != null)
        val root = File(requireNotNull(dir))
        fun path(p: TinySpeechPack) = File(root, "models/${p.slug}.tzf.gz").absolutePath
        val pack = TinySpeechPack.EAST
        val detector = { File(root, TinySpeechPack.VAD).readBytes() }
        val speech = TinySpeech()
        speech.use {
            val cases = mapOf(
                "ru" to "Мне нужны два билета в одну сторону.",
                "en" to "Please bring two clean towels to room 407.",
                "ru2" to "Где ближайшая остановка автобуса?",
                "en2" to "I would like to pay by card, not in cash.",
            )
            for ((id, expected) in cases) {
                val data = ByteBuffer.wrap(File(root, "$id.pcm").readBytes()).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                val pcm = FloatArray(data.remaining()) { data.get().toFloat() / 32768f }
                if (id == "en") {
                    var passes = 0
                    assertThrows(CancellationException::class.java) {
                        speech.transcribe(pack, path(pack), detector, pcm, "en") {
                            if (++passes == 4) throw CancellationException()
                        }
                    }
                }
                val result = speech.transcribe(pack, path(pack), detector, pcm, id.take(2)) {}
                assertEquals(expected, result)
            }
            assertEquals(1, speech.loads)
            for (p in TinySpeechPack.entries.drop(1)) {
                speech.prepare(p, path(p), detector) {}
                assertTrue(speech.loaded)
            }
            assertEquals(TinySpeechPack.entries.size, speech.loads)
            assertThrows(IllegalStateException::class.java) {
                speech.prepare(pack, path(pack), { byteArrayOf(1) }) {}
            }
            assertFalse(speech.loaded)
            speech.prepare(pack, path(pack), detector) {}
            assertEquals(TinySpeechPack.entries.size + 1, speech.loads)
        }
        assertFalse(speech.loaded)
    }
}
