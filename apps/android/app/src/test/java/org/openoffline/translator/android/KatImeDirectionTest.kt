package org.openoffline.translator.android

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

    @Test fun explicitPairIsKeptForAmbiguousText() {
        val pair = DialogPair("en", "ru")
        for (text in listOf("123", "yes нет", "https://example.com")) {
            assertEquals("en" to "ru", imeDirection(pair, text, false))
        }
        assertEquals("ru" to "es", imeDirection(DialogPair("es", "ru"), "Hola", true))
    }
}
