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
    fun script(sample: String): String? {
        val letters = sample.filter(Char::isLetter)
        if (letters.isEmpty()) return null
        val cyrillic = letters.count { it.code in 0x0400..0x052F }
        val latin = letters.count { it.code < 0x250 || it.code in 0x1e00..0x1eff }
        val candidates = when {
            cyrillic * 10 >= letters.length * 7 -> cyrillicLanguages
            latin * 10 >= letters.length * 7 -> latinLanguages
            else -> return null
        }
        val first = pair.first in candidates
        val second = pair.second in candidates
        return when {
            first && !second -> pair.first
            second && !first -> pair.second
            !first -> null
            pair.other("ru") == "uk" && letters.any { it.lowercaseChar() in "іїєґ" } -> "uk"
            pair.other("ru") == "uk" && letters.any { it.lowercaseChar() in "ыъэё" } -> "ru"
            layout == pair.second -> pair.second
            else -> pair.first
        }
    }
    // DialogPair skips short inputs, including “Hi 5” and “Я”. Keep links and addresses opaque.
    val source = pair.detect(text, ::script) ?: if (text.count(Char::isLetter) < 4 &&
        '@' !in text && "://" !in text && !text.startsWith("www.")) script(text) else null
    return pair.from(source ?: pair.first)
}

private val cyrillicLanguages = setOf("ru", "uk", "be", "bg", "mk", "kk", "ky", "mn", "tg", "os", "tt")
private val latinLanguages = setOf("en", "de", "fr", "es", "tr", "it", "pt", "pl", "vi", "nl", "ro",
    "sv", "id", "ms", "tl", "cs", "da", "hu", "fi", "no", "sk", "ca", "lt", "sl", "et", "sq", "lv", "hr")
