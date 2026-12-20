package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class SentenceFeedTest {
    @Test fun supertonicOpeningUsesOnlyACompleteBalancedSentence() {
        for ((language, text) in listOf(
            "en" to "Please do not cancel my order. I will pick it up tomorrow.",
            "ru" to "Пожалуйста, не отменяйте мой заказ. Я заберу его завтра.",
            "de" to "Der Zug fährt morgen um zehn ab. Wir sehen uns dann."
        )) {
            val parts = requireNotNull(SentenceFeed.openingSentences(text, language))
            assertEquals(2, parts.size)
            assertEquals(text, parts.joinToString(" "))
            assertTrue(parts.first().endsWith("."))
        }
        for (text in listOf("Thanks.", "Yes. This sentence is much longer than the first one.",
            "This is short. The following sentence would take much longer to prepare.",
            "The last train leaves at 10.30 tomorrow morning.", "Please contact Dr. Smith today.",
            "The last train leaves tomorrow at ten.", "A".repeat(100) + ". Another one."))
            assertNull(text, SentenceFeed.openingSentences(text, "en"))
    }

    @Test fun finishedSentencesConcatenateToFinalText() {
        val feed = SentenceFeed()
        val final = "Today the weather is nice. We will walk in the park, then eat. Tomorrow — the museum."
        for (end in 1..final.length) feed.offer(final.substring(0, end))
        feed.finish(final)
        val pieces = feed.sentences().toList()
        assertEquals(listOf("Today the weather is nice.", "We will walk in the park, then eat.", "Tomorrow — the museum."), pieces)
        assertEquals(final, pieces.joinToString(" "))
    }
    @Test fun decimalsAndShortPiecesWait() {
        val feed = SentenceFeed()
        feed.offer("Version 3.5 is out"); feed.offer("Ok. ")
        feed.finish("Version 3.5 is out")
        assertEquals(listOf("Version 3.5 is out"), feed.sentences().toList())
        assertEquals(-1, SentenceFeed.lastBoundary("Price 3.5", 0))
        assertEquals(13, SentenceFeed.lastBoundary("He said «да.» Then", 0))
        assertEquals(2, SentenceFeed.lastBoundary("好。再见", 0))
    }
    @Test fun abortEndsWithoutRemainder() {
        val feed = SentenceFeed(); feed.offer("First finished sentence. Second"); feed.abort(); feed.finish("ignored")
        assertTrue(feed.sentences().toList().isEmpty())
    }
}
