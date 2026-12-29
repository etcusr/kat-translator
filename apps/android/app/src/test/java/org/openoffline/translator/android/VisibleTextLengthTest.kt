package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test
import java.text.BreakIterator
import java.util.concurrent.CancellationException

class VisibleTextLengthTest {
    @Test fun matchesThePlatformCountAcrossWritingSystems() {
        for (text in listOf("", "Ёлка, ещё! 123", "one\r\ntwo\r", "日本語", "cafe\u0301", "ж\u0483",
            "x" + Character.toChars(0x1F680).concatToString().repeat(3), "я".repeat(8192) + "è")) {
            val iterator = BreakIterator.getCharacterInstance()
            iterator.setText(text)
            var count = 0
            while (iterator.next() != BreakIterator.DONE) count++
            assertEquals(count, visibleTextLength(text))
        }
    }

    @Test fun cancellationInterruptsPlainAndComplexDrafts() {
        for (value in listOf("а", "漢")) {
            var checks = 0
            assertThrows(CancellationException::class.java) {
                visibleTextLength(value.repeat(20_000)) { if (++checks > 1) throw CancellationException() }
            }
        }
    }
}
