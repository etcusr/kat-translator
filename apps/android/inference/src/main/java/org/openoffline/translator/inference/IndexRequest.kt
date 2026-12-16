package org.openoffline.translator.inference
import java.nio.CharBuffer
import java.nio.charset.CodingErrorAction

data class IndexRequest(val text: String, val target: String, private val preparedPrefix: String? = null) {
    val prefix: String get() {
        preparedPrefix?.let { return it }
        val name=IndexLanguages.byId[target]?.promptName ?: throw IllegalArgumentException("Unsupported target: $target")
        return "<|im_start|>user\n请将以下文本翻译为${name}，直接输出翻译结果，不要进行任何解释。\n\n"
    }
    val suffix: String get() = "<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"
    companion object {
        /** Only for a complete logical input, before splitting. Count the prepared request before use. */
        fun qualityCandidate(text: String, source: String, target: String, enabled: Boolean = true): IndexRequest? =
            IndexQualityPreparation.prepare(text,source,target,enabled)?.let { IndexRequest(it.text,target,it.prefix) }
        fun utf8(text: String): ByteArray {
            require(!text.contains('\u0000')) { "NUL is not supported" }
            return try {
                val buffer=Charsets.UTF_8.newEncoder().onMalformedInput(CodingErrorAction.REPORT).encode(CharBuffer.wrap(text))
                ByteArray(buffer.remaining()).also { buffer.get(it) }
            } catch (e: java.nio.charset.CharacterCodingException) { throw IllegalArgumentException("Invalid Unicode", e) }
        }
        fun fits(prompt: Int, source: Int): Boolean = prompt in 1..1536 && source>=0 && prompt.toLong()+(source.toLong()*3+1)/2+64<=2048
    }
}
