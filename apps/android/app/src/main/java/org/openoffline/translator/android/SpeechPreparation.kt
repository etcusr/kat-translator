package org.openoffline.translator.android

import java.io.File
import org.openoffline.translator.inference.RussianSpeechText
import org.openoffline.translator.inference.SpeechAudio

internal data class PiperVoiceFiles(val model: File, val tokens: File, val data: String) {
    companion object {
        /** Search only the voice directory. The dictionary tree may contain hundreds of files. */
        fun resolve(root: File, mms: Boolean, bundled: () -> File): PiperVoiceFiles? {
            var model: File? = null
            var tokens: File? = null
            var data: File? = null
            val files = root.walkTopDown().onEnter {
                if (it.name != "espeak-ng-data") true
                else {
                    if (data == null) data = it
                    false
                }
            }
            for (file in files) {
                if (!file.isFile) continue
                if (file.name == "tokens.txt" && tokens == null) tokens = file
                if (file.extension == "onnx" && "encoder" !in file.name && model == null) model = file
                if (model != null && tokens != null && (mms || data != null)) break
            }
            return PiperVoiceFiles(model ?: return null, tokens ?: return null,
                if (mms) "" else (data ?: bundled()).path)
        }
    }
}

/** Resolve grammatical agreement before a length cut can separate a number from its noun.
 * The native limit applies to the expanded input, including words produced by MMS. */
internal fun speechPieces(text: String, language: String, backend: String,
                          prepare: (String) -> String = { it }): List<String> {
    val spoken = if (language == "ru" && backend != "omnivoice" && backend != "wayu")
        RussianSpeechText.expandOrdinals(text) else text
    return TextSegments.split(prepare(spoken)) { it.length <= 1500 }.filterNot { it.isBlank() }
}

/** The player already owns the queued samples. Keep a second reference only
 * when replay, export or the user-enabled audio history needs the whole clip. */
internal class SpeechCapture(retain: Boolean) {
    private val chunks = if (retain) ArrayList<SpeechAudio>() else null
    private var rate = 0

    fun accept(chunk: SpeechAudio) {
        if (rate == 0) rate = chunk.sampleRate
        check(rate == chunk.sampleRate) { "Speech sample rate changed" }
        chunks?.add(chunk)
    }

    fun finish(): SpeechAudio? {
        check(rate != 0) { "Empty speech stream" }
        val saved = chunks ?: return null
        if (saved.size == 1) return saved.single()
        val count = saved.sumOf { it.samples.size.toLong() }
        check(count <= Int.MAX_VALUE)
        val samples = FloatArray(count.toInt())
        var offset = 0
        for (chunk in saved) {
            chunk.samples.copyInto(samples, offset)
            offset += chunk.samples.size
        }
        saved.clear()
        return SpeechAudio(samples, rate)
    }
}
