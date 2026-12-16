package org.openoffline.translator.android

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
        val sample = text.take(4000).split(Regex("\\s+"))
            .filterNot { "://" in it || '@' in it || it.startsWith("www.") }.joinToString(" ")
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

internal class ChooseDirection : Exception()

internal enum class DeviceStage { MEMORY, TRANSLATION, SPEECH }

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
