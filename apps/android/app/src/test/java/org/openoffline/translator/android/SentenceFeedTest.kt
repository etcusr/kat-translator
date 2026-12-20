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

    @Test fun supertonicKeepsTheOriginalTextAcrossScripts() {
        val examples = listOf(
            "es" to "Hola. El autobús sale de la estación principal a las diez.  ¿Puedo dejar aquí las maletas hasta mañana?\nNos vemos en la entrada del hotel.",
            "de" to "Wir treffen uns morgen direkt vor dem Bahnhof. Wir können das Gepäck an der Rezeption lassen. Der Zug fährt erst am Abend.",
            "ar" to "هل يمكننا ترك الحقائب في الفندق حتى المساء؟ هل تفتحون الباب قبل الساعة السابعة صباحا؟ سنعود إلى الفندق قبل منتصف الليل.",
            "ja" to "明日の朝は早いのでホテルの前で待ち合わせましょう。駅までの道を教えていただけますか？朝食を食べてから商店街を散歩したいと思います。午後には博物館を見学して駅まで歩いて行く予定です。最後に切符を受け取ります。"
        )
        for ((language, text) in examples) {
            val parts = SentenceFeed.supertonicParts(text, language)
            assertTrue(language, parts.size >= 2)
            assertEquals(text, parts.joinToString(""))
            assertTrue(parts.none { it.isBlank() })
        }
    }

    @Test fun supertonicProtectsNumbersAbbreviationsAndAnUnevenOpening() {
        val text = "Please arrange an appointment with Dr. Smith at 10.30 tomorrow morning. " +
            "He asked us to bring 12.50 dollars. The taxi will arrive at the western entrance."
        val parts = SentenceFeed.supertonicParts(text, "en")
        assertTrue(parts.size > 1)
        assertTrue(parts.first().contains("Dr. Smith at 10.30"))
        assertTrue(parts.any { "12.50" in it })
        assertEquals(text, parts.joinToString(""))
        val short = "Please wait by the station gate. "
        val long = "A large blue coach will arrive in front of the main ticket office after breakfast tomorrow. "
        val tail = "We will come down and meet you there."
        assertEquals(listOf(short + long, tail), SentenceFeed.supertonicParts(short + long + tail, "en"))
        // A later stream update already has audio playing. It must not be re-grouped.
        val next = SentenceFeed.supertonicParts(short + long + tail, "en", opening = false)
        assertEquals(listOf(short, long, tail), next)
        assertEquals(listOf("a".repeat(90)), SentenceFeed.supertonicParts("a".repeat(90), "en"))
        val one = "Please bring all your luggage to the information desk before leaving the station for the afternoon"
        assertEquals(listOf(one), SentenceFeed.supertonicParts(one, "en"))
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
