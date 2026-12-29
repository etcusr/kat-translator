package org.openoffline.translator.android

import android.content.SharedPreferences
import java.lang.Character.UnicodeScript
import org.openoffline.translator.inference.IndexLanguages

/** Lightweight preferences shared with the keyboard. No classifier, files or model initialization. */
internal object KatImeLanguages {
    fun voice(prefs: SharedPreferences): String =
        prefs.getString("ime.voice", null)?.takeIf { it in IndexLanguages.byId } ?: "ru"

    fun pair(prefs: SharedPreferences): DialogPair {
        if (prefs.getBoolean("ime.customPair", false)) {
            val first = prefs.getString("ime.source", null)
            val second = prefs.getString("ime.target", null)
            if (first != null && second != null && first != second &&
                first in IndexLanguages.byId && second in IndexLanguages.byId) return DialogPair(first, second)
        }
        val first = prefs.getString("source", "ru").takeUnless { it == "auto" }
            ?: prefs.getString("manualSource", "ru") ?: "ru"
        val second = prefs.getString("target", "en") ?: "en"
        return if (first == second || first == "auto" || second == "auto") DialogPair("ru", "en")
            else DialogPair(first, second)
    }

    fun direction(prefs: SharedPreferences, text: String, fromVoice: Boolean): Pair<String, String> =
        imeDirection(pair(prefs), text, fromVoice, voice(prefs), KatLayouts.current(prefs).code)
}

/** A matching script takes precedence over the layout, e.g. for pasted text. */
internal fun imeDirection(
    pair: DialogPair, text: String, fromVoice: Boolean, voice: String = "ru", layout: String? = null,
): Pair<String, String> {
    if (fromVoice) return voice to (pair.other(voice) ?: pair.second)
    val sample = directionSample(text)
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
    val source = when {
        letters == 0 || maxOf(firstMatches, secondMatches) * 10 < letters * 7 -> pair.first
        firstMatches != secondMatches -> if (firstMatches > secondMatches) pair.first else pair.second
        pair.other("ru") == "uk" && sample.any { it.lowercaseChar() in "іїєґ" } -> "uk"
        pair.other("ru") == "uk" && sample.any { it.lowercaseChar() in "ыъэё" } -> "ru"
        layout == pair.second -> pair.second
        else -> pair.first
    }
    return pair.from(source)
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
