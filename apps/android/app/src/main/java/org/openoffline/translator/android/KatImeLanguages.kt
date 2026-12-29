package org.openoffline.translator.android

import android.content.SharedPreferences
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
    val (letters, firstMatches, secondMatches) = scriptCounts(pair, sample)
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
