package org.openoffline.translator.android

import android.content.SharedPreferences
import java.lang.reflect.Proxy
import org.junit.Assert.assertEquals
import org.junit.Test

class KatImeDirectionTest {
    @Test fun typedTextUsesTheOtherLanguageInEitherOrder() {
        for (pair in listOf(DialogPair("ru", "en"), DialogPair("en", "ru"))) {
            assertEquals("ru" to "en", imeDirection(pair, "Я", false))
            assertEquals("en" to "ru", imeDirection(pair, "Hi 5", false))
            assertEquals("en" to "ru", imeDirection(pair, "The train is late", false))
            assertEquals("ru" to "en", imeDirection(pair, "Привет, как дела?", false))
            assertEquals("ru" to "en", imeDirection(pair, "OK", true))
        }
    }

    @Test fun pastedScriptsAndShortSamplesCanReverseTheDirection() {
        for ((language, message) in listOf(
            "zh" to "明天几点出发？", "zh" to "𠀀", "ja" to "明日は何時ですか？",
            "th" to "สวัสดี", "ar" to "السلام عليكم", "el" to "Καλημέρα",
            "hi" to "नमस्ते", "he" to "תודה", "ko" to "안녕하세요", "ka" to "გამარჯობა",
        )) {
            val pair = DialogPair("ru", language)
            assertEquals(language to "ru", imeDirection(pair, message, false, layout = "ru"))
            assertEquals("ru" to language, imeDirection(pair, "Да", false))
        }
        assertEquals("ja" to "zh", imeDirection(DialogPair("zh","ja"), "明日の天気", false))
        assertEquals("zh" to "ja", imeDirection(DialogPair("zh","ja"), "明日", false))
        assertEquals("sr-Latn" to "sr", imeDirection(DialogPair("sr","sr-Latn"), "Hvala", false))
        assertEquals("uz-Cyrl" to "uz", imeDirection(DialogPair("uz","uz-Cyrl"), "Раҳмат", false))
    }

    @Test fun opaqueTokensDoNotOverruleOneLetterOrForceLatinScript() {
        val pair = DialogPair("ru", "en")
        assertEquals("ru" to "en", imeDirection(pair, "WWW.EXAMPLE.COM user@example.com", false))
        assertEquals("en" to "ru", imeDirection(pair, "I https://пример.рф", false))
        assertEquals("ru" to "en", imeDirection(pair, "пять FIVE", false, layout="en"))
        assertEquals("ru" to "zh", imeDirection(DialogPair("ru","zh"), "да 对的", false))
    }

    @Test fun explicitPairIsKeptForAmbiguousText() {
        val pair = DialogPair("en", "ru")
        for (text in listOf("123", "yes нет", "https://example.com")) {
            assertEquals("en" to "ru", imeDirection(pair, text, false))
        }
        assertEquals("ru" to "es", imeDirection(DialogPair("es", "ru"), "Hola", true))
    }

    @Test fun voiceUsesSelectedLanguageEvenWhenWordsAndLayoutSuggestAnother() {
        val pair = DialogPair("ru", "en")
        assertEquals("en" to "ru", imeDirection(pair, "Москва", true, "en", "ru"))
        assertEquals("es" to "en", imeDirection(pair, "Hello", true, "es", "en"))
        assertEquals("de" to "fr", imeDirection(DialogPair("de", "fr"), "OK", true, "de"))
    }

    @Test fun layoutOnlyResolvesAmbiguityInsideTheConfiguredPair() {
        val latin = DialogPair("fr", "es")
        assertEquals("es" to "fr", imeDirection(latin, "Hola", false, layout = "es"))
        assertEquals("fr" to "es", imeDirection(latin, "Oui", false, layout = "en"))
        assertEquals("ru" to "es", imeDirection(DialogPair("es", "ru"), "Да", false, layout = "es"))
        assertEquals("es" to "ru", imeDirection(DialogPair("ru", "es"), "¡Sí!", false, layout = "ru"))
        assertEquals("uk" to "ru", imeDirection(DialogPair("ru", "uk"), "Київ", false, layout = "ru"))
        assertEquals("ru" to "en", imeDirection(DialogPair("ru", "en"), "yes нет", false, layout = "en"))
        assertEquals("ru" to "en", imeDirection(DialogPair("ru", "en"), "123", false, layout = "en"))
    }

    @Test fun customSettingsDoNotOverrideKatUnlessEnabledAndValid() {
        val values = mutableMapOf<String, Any>(
            "source" to "auto", "manualSource" to "uk", "target" to "de",
            "ime.source" to "es", "ime.target" to "it", "ime.voice" to "it",
            "ime.layouts" to "es,it", "ime.layout" to "it",
        )
        val prefs = preferences(values)
        assertEquals(DialogPair("uk", "de"), KatImeLanguages.pair(prefs))
        assertEquals("it" to "de", KatImeLanguages.direction(prefs, "", true))
        values["ime.customPair"] = true
        assertEquals(DialogPair("es", "it"), KatImeLanguages.pair(prefs))
        assertEquals("it" to "es", KatImeLanguages.direction(prefs, "Ciao", false))
        values["ime.layout"] = "es"
        assertEquals("it" to "es", KatImeLanguages.direction(prefs, "", true))
        assertEquals("es" to "it", KatImeLanguages.direction(prefs, "Hola", false))
        for (invalid in listOf("es", "auto", "ban", "unknown", "")) {
            values["ime.target"] = invalid
            assertEquals(DialogPair("uk", "de"), KatImeLanguages.pair(prefs))
        }
        values["ime.voice"] = "auto"
        assertEquals("ru", KatImeLanguages.voice(prefs))
    }

    @Test fun legacyInstallationKeepsVoiceAndPair() {
        val prefs = preferences(emptyMap())
        assertEquals("ru", KatImeLanguages.voice(prefs))
        assertEquals(DialogPair("ru", "en"), KatImeLanguages.pair(prefs))
    }

    /** Fail on writes or an unexpected preferences API in the preview path. */
    private fun preferences(values: Map<String, Any>) =
        Proxy.newProxyInstance(javaClass.classLoader, arrayOf(SharedPreferences::class.java)) { _, method, args ->
            when (method.name) {
                "getString", "getBoolean" -> values[args[0] as String] ?: args[1]
                else -> error(method.name)
            }
        } as SharedPreferences
}
