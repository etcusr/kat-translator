package org.openoffline.translator.android

import android.content.SharedPreferences
import androidx.core.content.edit

internal data class KatLayout(
    val code: String,
    val name: String,
    val rows: List<String>,
    private val extra: Map<Char, String> = emptyMap(),
) {
    fun alternatives(ch: Char): String = extra[ch.lowercaseChar()].orEmpty()

    fun label(ch: Char, upper: Boolean): String = when {
        !upper -> ch.toString()
        code == "tr" && ch == 'i' -> "İ"
        ch == 'ß' -> "ẞ"
        else -> ch.uppercaseChar().toString()
    }
}

/** Only character entry uses these preferences. The language pair belongs to the translator. */
internal object KatLayouts {
    private const val ENABLED = "ime.layouts"
    private const val CURRENT = "ime.layout"
    private const val LEGACY_RUSSIAN = "ime.russian"

    private val qwerty = listOf("qwertyuiop", "asdfghjkl", "zxcvbnm")
    val all = listOf(
        KatLayout("ru", "Русский", listOf("йцукенгшщзхъ", "фывапролджэ", "ячсмитьбю"),
            mapOf('е' to "ё")),
        KatLayout("en", "English", qwerty, mapOf(
            'a' to "áàâäæãå", 'c' to "ç", 'e' to "éèêë", 'i' to "íìîï",
            'n' to "ñ", 'o' to "óòôöœøõ", 'u' to "úùûü", 'y' to "ýÿ",
        )),
        KatLayout("uk", "Українська", listOf("йцукенгшщзхї", "фівапролджє", "ячсмитьбю"),
            mapOf('г' to "ґ", 'ї' to "ʼ’'")),
        KatLayout("de", "Deutsch", listOf("qwertzuiopü", "asdfghjklöä", "yxcvbnm"),
            mapOf('s' to "ß")),
        KatLayout("fr", "Français", listOf("azertyuiop", "qsdfghjklm", "wxcvbn"), mapOf(
            'a' to "àâæ", 'c' to "ç", 'e' to "éèêë", 'i' to "îï", 'o' to "ôœ", 'u' to "ùûü", 'y' to "ÿ",
        )),
        KatLayout("es", "Español", listOf("qwertyuiop", "asdfghjklñ", "zxcvbnm"), mapOf(
            'a' to "á", 'e' to "é", 'i' to "í", 'o' to "ó", 'u' to "úü", '?' to "¿", '!' to "¡",
        )),
        KatLayout("tr", "Türkçe", listOf("qwertyuıopğü", "asdfghjklşi", "zxcvbnmöç"),
            mapOf('a' to "â", 'i' to "î", 'u' to "û")),
        KatLayout("it", "Italiano", qwerty, mapOf(
            'a' to "à", 'e' to "èé", 'i' to "ìí", 'o' to "òó", 'u' to "ùú",
        )),
        KatLayout("pt", "Português", listOf("qwertyuiop", "asdfghjklç", "zxcvbnm"), mapOf(
            'a' to "áãâà", 'e' to "éê", 'i' to "í", 'o' to "óõô", 'u' to "úü",
        )),
        KatLayout("pl", "Polski", qwerty, mapOf(
            'a' to "ą", 'c' to "ć", 'e' to "ę", 'l' to "ł", 'n' to "ń",
            'o' to "ó", 's' to "ś", 'z' to "żź",
        )),
    )
    private val byCode = all.associateBy { it.code }
    private val defaults = listOf(byCode.getValue("ru"), byCode.getValue("en"))

    // A delimited list preserves the order of selection, unlike a SharedPreferences string set.
    internal fun resolve(codes: List<String>, fallback: KatLayout? = null): List<KatLayout> =
        codes.mapNotNull { byCode[it] }.distinctBy { it.code }
            .ifEmpty { if (fallback == null) defaults else listOf(fallback) }

    internal fun active(layouts: List<KatLayout>, code: String?, legacyRussian: Boolean): KatLayout {
        val wanted = code ?: if (legacyRussian) "ru" else "en"
        return layouts.firstOrNull { it.code == wanted } ?: layouts.first()
    }

    internal fun cycle(layouts: List<KatLayout>, current: KatLayout, step: Int): KatLayout {
        val index = layouts.indexOf(current).coerceAtLeast(0)
        return layouts[Math.floorMod(index + step % layouts.size, layouts.size)]
    }

    fun enabled(prefs: SharedPreferences): List<KatLayout> =
        resolve(prefs.getString(ENABLED, null)?.split(',').orEmpty())

    fun current(prefs: SharedPreferences): KatLayout = active(
        enabled(prefs), prefs.getString(CURRENT, null), prefs.getBoolean(LEGACY_RUSSIAN, true),
    )

    fun saveEnabled(prefs: SharedPreferences, codes: List<String>) {
        val previous = current(prefs)
        val layouts = resolve(codes, previous)
        val selected = if (previous in layouts) previous else layouts.first()
        prefs.edit {
            putString(ENABLED, layouts.joinToString(",") { it.code })
            putString(CURRENT, selected.code)
            remove(LEGACY_RUSSIAN)
        }
    }

    fun switch(prefs: SharedPreferences, step: Int): KatLayout {
        val current = current(prefs)
        val next = cycle(enabled(prefs), current, step)
        return remember(prefs, current, next)
    }

    fun select(prefs: SharedPreferences, code: String): KatLayout {
        val current = current(prefs)
        val next = enabled(prefs).firstOrNull { it.code == code } ?: return current
        return remember(prefs, current, next)
    }

    private fun remember(prefs: SharedPreferences, previous: KatLayout, next: KatLayout): KatLayout {
        if (previous != next) {
            prefs.edit {
                putString(CURRENT, next.code)
                remove(LEGACY_RUSSIAN)
            }
        }
        return next
    }
}
