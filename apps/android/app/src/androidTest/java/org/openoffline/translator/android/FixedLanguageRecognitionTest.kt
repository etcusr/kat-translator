package org.openoffline.translator.android

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.openoffline.translator.inference.OfflineMedia
import org.openoffline.translator.inference.TinySpeechPack
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Explicit opt-in; fixture files only on a disposable offline test emulator. */
@RunWith(AndroidJUnit4::class)
class FixedLanguageRecognitionTest {
    @Test fun matchingSpeechAndNoise() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("syntheticFixedAsr") == "1")
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val root = File(context.filesDir, "asr-noise-1222")
        val cases = File(root, "cases.tsv").readLines().filter { it.isNotBlank() }
        assertEquals(35, cases.size)
        val tiny = File(root, "model.tzf.gz")
        val whisper = File(context.getExternalFilesDir(null), "packages/whisper-large-v3-turbo-q8_0/ggml-large-v3-turbo-q8_0.bin")
        assertTrue(tiny.isFile && whisper.isFile)
        val detector = { context.assets.open(TinySpeechPack.VAD).use { it.readBytes() } }
        val results = File(root, "results.jsonl")
        val tinyMissing = mutableListOf<String>()
        val tinyNoise = mutableListOf<String>()
        fun normal(s: String) = Regex("[\\p{L}\\p{N}]+").findAll(s.lowercase()).map { it.value }.toList()
        results.bufferedWriter().use { writer ->
            fun log(value: JSONObject) { writer.write(value.toString()); writer.newLine(); writer.flush() }
            for (mode in listOf("tiny", "whisper")) {
                OfflineMedia().use { media ->
                    val before = System.nanoTime()
                    if (mode == "tiny") media.preloadTiny(TinySpeechPack.EAST, tiny.path, detector)
                    else media.preloadWhisper(whisper.path)
                    log(JSONObject().put("model", mode).put("prepare", (System.nanoTime()-before)/1e9).put("runtime",media.recognitionRuntime))
                    for (line in cases) {
                        val parts=line.split('\t', limit=4)
                        assertEquals(4,parts.size)
                        val (name, language, gold, condition)=parts
                        assertTrue(name.endsWith(".wav") && !name.contains('/'))
                        val raw = File(root, name.removeSuffix(".wav")+".pcm").readBytes()
                        assertTrue(raw.isNotEmpty() && raw.size % 2 == 0)
                        val pcm = ByteBuffer.wrap(raw).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                        val samples = FloatArray(raw.size/2) { pcm.get().toFloat()/32768f }
                        for (lang in if(language=="none") listOf("en","ru") else listOf(language)) {
                            val start=System.nanoTime()
                            val result=runCatching {
                                if (mode=="tiny") media.transcribeTiny(TinySpeechPack.EAST,tiny.path,detector,samples,lang)
                                else media.transcribe(whisper.path,samples,lang)
                            }
                            val text = result.getOrNull()?.text.orEmpty()
                            val error = result.exceptionOrNull()?.message
                            val row = JSONObject().put("model",mode).put("file",name).put("language",lang).put("gold",gold)
                                .put("condition",condition).put("wall",(System.nanoTime()-start)/1e9)
                            if(result.isSuccess) row.put("text",text) else row.put("error",error ?: "unknown")
                            log(row)
                            if(mode=="tiny") {
                                if(gold.isNotEmpty() && normal(text)!=normal(gold)) tinyMissing += "$name:$lang"
                                if(gold.isEmpty() && (normal(text).isNotEmpty() || (result.isFailure && error!="No speech detected"))) tinyNoise += "$name:$lang"
                            }
                        }
                    }
                    assertEquals(1,media.recognitionLoads)
                }
            }
        }
        assertTrue("Missing/misrecognized Tiny speech: $tinyMissing", tinyMissing.isEmpty())
        assertTrue("Tiny noise unexpected words/error: $tinyNoise", tinyNoise.isEmpty())
    }
}
