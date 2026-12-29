package org.openoffline.translator.android

import android.app.Application
import android.os.Bundle
import android.os.SystemClock
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.openoffline.translator.android.packages.PackageCatalog
import org.openoffline.translator.android.packages.PackageDownloads
import org.openoffline.translator.inference.TinySpeechPack
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.CancellationException

/** Opt in on a prepared, isolated RU–EN installation. No editor, microphone or playback. */
class KatImeCompactSessionTest {
    @Test fun consecutivePhrasesAndTrimUseTheSameText() {
        val inst = InstrumentationRegistry.getInstrumentation()
        val app = inst.targetContext.applicationContext as Application
        assumeTrue(app.packageName.endsWith(".acceptance"))
        assumeTrue(InstrumentationRegistry.getArguments().getString("imeCompact") == "1")
        val packages = PackageDownloads.repository(app)
        val deadline = SystemClock.elapsedRealtime() + 60000
        while (!packages.restored.value && SystemClock.elapsedRealtime() < deadline) Thread.sleep(25)
        assertNotNull(packages.installedPath(TinySpeechPack.EAST.id))
        assertNotNull(packages.installedPath(PackageCatalog.VOX_ID))
        val inputs = listOf("000", "001", "002", "009").map { suffix ->
            val bytes = app.assets.open("asr-calibration/pk-ru-fleurs-$suffix.pcm").use { it.readBytes() }
            val buffer = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            FloatArray(buffer.remaining()) { buffer.get() / 32768f }
        }
        fun report(value: String) = inst.sendStatus(2, Bundle().apply {
            putString("stream", "\nIME_SESSION $value\n")
        })
        val engine = KatImeEngine(app)
        engine.use {
            fun phrase(index: Int): Pair<String, String> {
                val start = SystemClock.elapsedRealtime()
                val original = it.transcribe(inputs[index], partial = false)
                val decoded = SystemClock.elapsedRealtime()
                val answer = it.translate(original, fromVoice = true)
                val done = SystemClock.elapsedRealtime()
                assertEquals("ru", it.sourceCode)
                assertEquals("en", it.targetCode)
                assertTrue(original.isNotBlank() && answer.isNotBlank())
                report("index=$index asrMs=${decoded-start} translationMs=${done-decoded} " +
                    "loads=${it.recognitionLoads} voxLoads=${it.voxLoads} retained=${it.compactPairLoaded}")
                return original to answer
            }
            phrase(0)
            assertTrue("This acceptance run requires memory for both compact models", it.compactPairLoaded)
            val warm = (1..3).map(::phrase)
            assertTrue(it.compactPairLoaded)
            assertEquals(1, it.recognitionLoads)
            assertEquals(1, it.voxLoads)
            assertEquals("", it.transcribe(FloatArray(3200), partial = false))
            assertTrue(it.modelsReleased)
            phrase(0)
            assertTrue(it.compactPairLoaded)
            it.trimMemory()
            assertTrue(it.modelsReleased)
            val count = it.recognitionLoads
            assertEquals(warm, (1..3).map(::phrase))
            assertEquals(count + 3, it.recognitionLoads)
            assertEquals(count + 3, it.voxLoads)
            assertTrue(it.modelsReleased)
            it.cancel()
            assertThrows(CancellationException::class.java) { phrase(0) }
        }
        assertTrue(engine.modelsReleased)
    }
}
