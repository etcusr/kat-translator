package org.openoffline.translator.android

import android.os.Bundle
import android.os.SystemClock
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.openoffline.translator.inference.OfflineMedia
import org.openoffline.translator.inference.SpeechAudio
import org.openoffline.translator.inference.StreamingSpeechLoudness
import java.io.File

/** Opt in with an unpacked Irina medium voice under cache/testmedia/irina.
 * Exercise native callbacks in memory without a player, editor or audio file. */
class SpeechPreparationDeviceTest {
    @Test fun oneVoiceForConsecutivePhrases() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val app = inst.targetContext
        assumeTrue(app.packageName.endsWith(".acceptance"))
        assumeTrue(InstrumentationRegistry.getArguments().getString("irina") == "1")
        val dir = File(app.cacheDir, "testmedia/irina")
        val voice = checkNotNull(PiperVoiceFiles.resolve(dir, false) { error("Expected the packaged dictionary") })
        val started = SystemClock.elapsedRealtime()
        val capture = SpeechCapture(true)
        val level = StreamingSpeechLoudness()
        var received = 0L
        var firstMs = -1L
        OfflineMedia().use { media ->
            for (phrase in listOf("Они заняли 3-е места.", "Встреча на 2-м этаже.", "Поезд прибудет через десять минут.")) {
                val spoken = speechPieces(phrase, "ru", "piper").single()
                assertFalse(spoken, spoken.any(Char::isDigit))
                var frames = 0
                val result = media.synthesizePiper(voice.model.path, voice.tokens.path, voice.data, spoken) { samples, rate ->
                    if (firstMs < 0) firstMs = SystemClock.elapsedRealtime() - started
                    frames += samples.size
                    level.accept(SpeechAudio(samples, rate))?.let(capture::accept)
                }
                assertEquals(result.samples.size, frames)
                assertTrue(result.samples.any { kotlin.math.abs(it) > .001f })
                received += frames
            }
            assertEquals(1, media.voiceLoads)
            level.finish()?.let(capture::accept)
            val audio = checkNotNull(capture.finish())
            assertEquals(received, audio.samples.size.toLong())
            assertTrue(firstMs >= 0L)
            inst.sendStatus(2, Bundle().apply {
                putString("stream", "\nPIPER_SESSION firstMs=$firstMs totalMs=${SystemClock.elapsedRealtime()-started} " +
                    "frames=$received rate=${audio.sampleRate} loads=${media.voiceLoads}\n")
            })
        }
    }
}
