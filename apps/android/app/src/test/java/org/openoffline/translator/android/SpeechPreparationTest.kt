package org.openoffline.translator.android

import java.io.File
import org.openoffline.translator.inference.SpeechAudio
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SpeechPreparationTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun resolveOnlyVoiceFilesAndDoNotLoadAnUnusedDictionary() {
        val root = folder.root
        val dictionary = folder.newFolder("espeak-ng-data")
        File(dictionary, "tokens.txt").writeText("wrong")
        File(dictionary, "wrong.onnx").writeText("wrong")
        folder.newFile("encoder.onnx")
        val dir = folder.newFolder("voice")
        val model = File(dir, "voice.onnx").also { it.writeText("") }
        val tokens = File(dir, "tokens.txt").also { it.writeText("") }
        assertEquals(PiperVoiceFiles(model, tokens, dictionary.path),
            PiperVoiceFiles.resolve(root, false) { error("Already supplied") })
        assertEquals(PiperVoiceFiles(model, tokens, ""),
            PiperVoiceFiles.resolve(dir, true) { error("MMS does not use a dictionary") })
        assertEquals(PiperVoiceFiles(model, tokens, dictionary.path), PiperVoiceFiles.resolve(dir, false) { dictionary })
        tokens.delete()
        assertNull(PiperVoiceFiles.resolve(root, false) { error("Incomplete package") })
    }

    @Test fun originalPlaybackWithoutAudioHistorySkipsTheFinalCopy() {
        val chunk = SpeechAudio(floatArrayOf(.2f, -.3f), 24000)
        val playback = SpeechCapture(false)
        repeat(30) { playback.accept(chunk) }
        assertNull(playback.finish())
        assertThrows(IllegalStateException::class.java) { SpeechCapture(false).finish() }
        val invalid = SpeechCapture(false)
        invalid.accept(chunk)
        assertThrows(IllegalStateException::class.java) { invalid.accept(SpeechAudio(chunk.samples, 16000)) }
    }

    @Test fun replayKeepsEverySampleAtTheOriginalRate() {
        val chunk = SpeechAudio(floatArrayOf(.1f, -.5f), 16000)
        assertSame(chunk, SpeechCapture(true).apply { accept(chunk) }.finish())
        val capture = SpeechCapture(true)
        capture.accept(chunk)
        capture.accept(SpeechAudio(floatArrayOf(.7f), 16000))
        val kept = checkNotNull(capture.finish())
        assertEquals(16000, kept.sampleRate)
        assertArrayEquals(floatArrayOf(.1f, -.5f, .7f), kept.samples, 0f)
    }

    @Test fun expansionPreservesAgreementAndLimitsTheActualInputSize() {
        val input = "а".repeat(748) + " 3-е места " + "б".repeat(748)
        val pieces = speechPieces(input, "ru", "piper")
        assertEquals(input.replace("3-е", "третьи"), pieces.joinToString(""))
        assertTrue(pieces.all { it.length <= 1500 })
        assertEquals(input, speechPieces(input, "ru", "omnivoice").joinToString(""))
        val expanded = speechPieces("12", "ta", "mms") { "слово ".repeat(600) }
        assertTrue(expanded.all { it.length <= 1500 })
        assertEquals("слово ".repeat(600), expanded.joinToString(""))
    }
}
