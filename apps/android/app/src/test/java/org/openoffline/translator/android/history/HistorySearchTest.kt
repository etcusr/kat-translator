package org.openoffline.translator.android.history

import org.junit.Assert.*
import org.junit.Test
import org.openoffline.translator.android.TranslationEntry
import java.util.concurrent.CancellationException

class HistorySearchTest {
    private val rows = listOf(
        TranslationEntry("1", "Прямо до метро", "Straight to the subway", "en", 3),
        TranslationEntry("2", "До станции", "To the station", "en", 2),
        TranslationEntry("3", "", "", "en", 1, audio = "subway.wav")
    )

    @Test fun wordsMayBeOnEitherSideAndKeepHistoryOrder() {
        val hit = HistorySearch.find(rows, "  ДО  SUBWAY  ").single()
        assertSame(rows[0], hit.entry)
        assertEquals(6, hit.original)
        assertEquals(16, hit.translation)
        assertEquals(rows.take(2), HistorySearch.find(rows, "To").map { it.entry })
        assertTrue(HistorySearch.find(rows, "метро station").isEmpty())
    }

    @Test fun previewShowsContextEvenAtTheEndOfLongRecords() {
        val text = "a".repeat(900) + "метро"
        assertTrue(HistorySearch.preview(text, 900).endsWith("метро"))
        assertTrue(HistorySearch.preview(text, -1).endsWith("…"))
        assertEquals("短文", HistorySearch.preview("短文", -1))
    }

    @Test fun previewKeepsSupplementaryCharactersIntact() {
        val text = "a".repeat(319) + Character.toChars(0x1F680).concatToString().repeat(400)
        for (index in listOf(-1, 401, 402, 799)) {
            val part = HistorySearch.preview(text, index)
            assertEquals(part, part.encodeToByteArray().decodeToString())
        }
    }

    @Test(expected = CancellationException::class)
    fun staleQueriesCanBeCancelled() {
        HistorySearch.find(rows, "a") { throw CancellationException() }
    }
}
