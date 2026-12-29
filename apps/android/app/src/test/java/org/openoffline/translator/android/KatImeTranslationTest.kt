package org.openoffline.translator.android

import java.util.concurrent.CancellationException
import org.junit.Assert.*
import org.junit.Test

class KatImeTranslationTest {
    @Test fun contextualReplyPreservesDraftWhitespaceWithoutAnotherRequest() {
        val input = "  Сначала ждём. \r\n\r\n\tПотом идём!  "
        var calls = 0
        val result = translateImeDraft(input, "ru", "en", {}) { value, whole ->
            calls++
            assertTrue(whole)
            assertEquals(input.trim(), value)
            "First we wait. Then we go!"
        }
        assertEquals(1, calls)
        assertEquals("  First we wait. \r\n\r\n\tThen we go!  ", result)
    }

    @Test fun mergedAndOverLimitDraftsKeepBothLinesAndTheSelectionEdges() {
        for (incomplete in listOf(null, "Merged")) {
            val result = translateImeDraft("\tПривет\n\n  До свидания ", "ru", "en", {}) { value, whole ->
                when {
                    whole -> incomplete
                    value == "Привет" -> "Hello"
                    value == "До свидания" -> "Goodbye"
                    else -> error("Unexpected part")
                }
            }
            assertEquals("\tHello\n\n  Goodbye ", result)
        }
    }

    @Test fun limitRetryDiscardsTheWholeResponseAndKeepsBothHalves() {
        val result = translateImeDraft("  Один. Два. ", "ru", "en", {}) { value, whole ->
            if (whole) null else when (value) {
                "Один." -> "One."
                "Два." -> "Two."
                else -> error("Unexpected part")
            }
        }
        assertEquals("  One. Two. ", result)
    }

    @Test fun cancellationDuringFallbackStopsBeforeAnotherParagraph() {
        var calls = 0
        assertThrows(CancellationException::class.java) {
            translateImeDraft("Привет\nПока", "ru", "en",
                { if (calls == 2) throw CancellationException() }) { _, whole ->
                calls++
                if (whole) null else "Hi"
            }
        }
        assertEquals(2, calls)
    }

    @Test fun repeatedLinesAreDecodedOncePerActionAndEveryCopyIsKept() {
        val calls = mutableListOf<String>()
        for (answer in listOf("Hi", "Hello")) {
            val result = translateImeDraft("Да\n\tДа\r\nДа", "ru", "en", {}) { value, whole ->
                if (whole) null else { calls += value; answer }
            }
            assertEquals("$answer\n\t$answer\r\n$answer", result)
        }
        assertEquals(listOf("Да", "Да"), calls)
    }
}
