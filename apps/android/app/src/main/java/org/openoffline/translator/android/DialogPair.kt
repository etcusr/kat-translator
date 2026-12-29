package org.openoffline.translator.android

import java.lang.Character.UnicodeScript
import org.openoffline.translator.inference.IndexLanguages

private val directionWhitespace = Regex("\\s+")

/** A URL or an address is not evidence that the author is writing in Latin script. */
internal fun directionSample(text: String): String =
    text.take(4000).split(directionWhitespace)
        .filterNot { "://" in it || '@' in it || it.startsWith("www.", ignoreCase = true) }.joinToString(" ")

/** A pair is a stable user choice. Inferred directions belong only to one result. */
internal data class DialogPair(val first: String, val second: String) {
    init { require(first != second && first != "auto" && second != "auto") }
    fun other(source: String) = when (source) {
        first -> second
        second -> first
        else -> null
    }
    fun from(source: String) = source to (other(source) ?: throw ChooseDirection())
    fun detect(text: String, classifier: (String) -> String?): String? {
        val sample = directionSample(text)
        val (letters, a, b) = scriptCounts(this, sample)
        if (letters < 2 || letters < 4 && sample.any(Char::isDigit)) return null
        if (a > 0 && b > 0 && maxOf(a, b) * 10 < letters * 7) return null
        classifier(sample)?.let { return it.takeIf { code -> other(code) != null } }
        // A missing classification may fall back to one unambiguous script in
        // this pair. Do not equate any Latin text with English or Vietnamese.
        val candidate = when {
            a == letters && b < letters -> first
            b == letters && a < letters -> second
            else -> return null
        }
        if (inputScript(candidate) != UnicodeScript.LATIN) return candidate
        if (candidate == "en" && sample.none { it.isLetter() && it.code >= 128 }) return candidate
        return null
    }
}

/** Completed imported audio can use the existing playback PCM for one explicit, local retry.
 * No recording, URI or duplicate text is kept by this direction request. */
@ConsistentCopyVisibility
internal data class ImportedAudioRetry private constructor(
    val pair:DialogPair,val source:String,val target:String,val version:Int
) {
    companion object {
        fun completed(pair:DialogPair,from:String,to:String,version:Int):ImportedAudioRetry? =
            if(pair.other(from)==to)ImportedAudioRetry(pair,to,from,version) else null
    }
    fun valid(currentPair:DialogPair?,direction:Pair<String,String>?,currentVersion:Int,hasAudio:Boolean,complete:Boolean):Boolean =
        hasAudio && complete && pair==currentPair && direction==(target to source) && version==currentVersion
}

internal class ChooseDirection : Exception()

internal enum class DeviceStage { MEMORY, TRANSLATION, SPEECH }

internal fun deviceSamples(memory: Double, gpu: Double, speech: Double) = mapOf(
    DeviceStage.MEMORY to memory.takeIf { it > 0 && it.isFinite() },
    DeviceStage.TRANSLATION to gpu.takeIf { it > 0 && it.isFinite() },
    DeviceStage.SPEECH to speech.takeIf { it >= 0 && it.isFinite() }
)

internal data class SpeechPolicy(val memory: Long, val projectionGflops: Float, val saving: Boolean) {
    fun select(request: String): String = when {
        request != "automatic" -> request
        // Q8 is CPU-only here. Memory alone greatly overestimates responsiveness on Tensor.
        // Roughly 1.9 trillion projection ops per large-v3 window, with a 3 s budget.
        !saving && memory >= 5_500_000_000L && projectionGflops.isFinite() && projectionGflops >= 630f -> "whisper"
        else -> "tinyasr"
    }
}

internal data class PlanConsent(val content: Boolean, val transcript: Boolean) {
    fun requires(mode: PlanMode) = mode != PlanMode.OFFLINE && (!content || mode == PlanMode.ONLINE && !transcript)
    fun approve(mode: PlanMode) = PlanConsent(content || mode != PlanMode.OFFLINE, transcript || mode == PlanMode.ONLINE)
}

internal data class ScriptCounts(val letters: Int, val first: Int, val second: Int)

internal fun scriptCounts(pair: DialogPair, sample: String): ScriptCounts {
    val first = inputScript(pair.first)
    val second = inputScript(pair.second)
    var letters = 0
    var firstMatches = 0
    var secondMatches = 0
    var offset = 0
    // Include supplementary Han characters. Script counts are only evidence
    // inside the configured pair, never a guess at a third language.
    while (offset < sample.length) {
        val cp = sample.codePointAt(offset)
        offset += Character.charCount(cp)
        if (!Character.isLetter(cp)) continue
        val script = UnicodeScript.of(cp)
        if (script == UnicodeScript.COMMON || script == UnicodeScript.INHERITED) continue
        letters++
        if (script == first || pair.first == "ja" && script.isKana()) firstMatches++
        if (script == second || pair.second == "ja" && script.isKana()) secondMatches++
    }
    return ScriptCounts(letters, firstMatches, secondMatches)
}

private fun UnicodeScript.isKana() = this == UnicodeScript.HIRAGANA || this == UnicodeScript.KATAKANA

// Use the writing system of the catalog entry, including explicit script variants.
// Han without kana alone cannot distinguish Japanese from Chinese.
private fun inputScript(language: String): UnicodeScript? = when (language) {
    "ru", "uk", "be", "bg", "mk", "kk", "ky", "mn", "tg", "os", "tt", "uz-Cyrl", "sr",
    "ba", "cv", "sah" -> UnicodeScript.CYRILLIC
    "ar", "fa", "ur", "ary", "arz", "ps", "ckb", "ars", "sd", "ug", "sdh", "azb", "apc" -> UnicodeScript.ARABIC
    "zh", "yue", "ja" -> UnicodeScript.HAN
    "ko" -> UnicodeScript.HANGUL
    "th" -> UnicodeScript.THAI
    "he", "yi" -> UnicodeScript.HEBREW
    "el" -> UnicodeScript.GREEK
    "hi", "ne", "mr", "anp" -> UnicodeScript.DEVANAGARI
    "bn", "as" -> UnicodeScript.BENGALI
    "ka" -> UnicodeScript.GEORGIAN
    "hy", "hyw" -> UnicodeScript.ARMENIAN
    "ta" -> UnicodeScript.TAMIL
    "ml" -> UnicodeScript.MALAYALAM
    "te" -> UnicodeScript.TELUGU
    "kn" -> UnicodeScript.KANNADA
    "gu" -> UnicodeScript.GUJARATI
    "km" -> UnicodeScript.KHMER
    "my" -> UnicodeScript.MYANMAR
    "or" -> UnicodeScript.ORIYA
    "si" -> UnicodeScript.SINHALA
    "pa" -> UnicodeScript.GURMUKHI
    "am", "ti" -> UnicodeScript.ETHIOPIC
    "lo" -> UnicodeScript.LAO
    "dv" -> UnicodeScript.THAANA
    "bo" -> UnicodeScript.TIBETAN
    else -> UnicodeScript.LATIN.takeIf { language in IndexLanguages.byId }
}
