package org.openoffline.translator.android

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
        val letters = sample.filter(Char::isLetter)
        if (letters.length < 2 || letters.length < 4 && sample.any(Char::isDigit)) return null
        val russian = letters.count { it in 'А'..'я' || it == 'ё' || it == 'Ё' }
        val latin = letters.count { it.code < 0x250 || it.code in 0x1e00..0x1eff }
        if (russian > 0 && latin > 0 && maxOf(russian, latin) * 10 < letters.length * 7) return null
        classifier(sample)?.let { return it.takeIf { code -> other(code) != null } }
        if (other("ru") !in setOf("en", "vi")) return null
        if (russian == letters.length) return "ru"
        if (latin == letters.length && other("ru") == "en" && letters.all { it.code < 128 }) return "en"
        return null
    }
}

/** Completed imported audio can use the existing playback PCM for one explicit, local retry.
 * No recording, URI or duplicate text is kept by this direction request. */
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
