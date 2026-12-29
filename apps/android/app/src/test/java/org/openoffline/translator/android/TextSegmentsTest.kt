package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class TextSegmentsTest {
    @Test fun keepTimesDatesSignsAndAmountsEvenWhenTheyFillTheMiddleWindow() {
        for(token in listOf("12345678","1234567.89","18:45","18：45","2026-12-29","12/25",
            "١٢٫٥٠","١٢٬٣٤٥","−8123456","-€123.45","＋800","－100","₽78","12\u00a0345","7\u202f000","1\u2009234",
            "84’000","56'800","2026‑12‑29","25%","+125","-123.4","𝟙𝟚:𝟛𝟜")) {
            val source = "甲"+token+"乙"
            val (left,right) = TextSegments.bisect(source)
            assertEquals(source,left+right)
            assertTrue(source,left.contains(token) || right.contains(token))
            val parts = TextSegments.splitForTranslation(source) { it.length <= token.length }
            assertEquals(source,parts.joinToString(""))
            assertTrue(source,token in parts)
        }
        // A standalone oversized number must still make progress on retry.
        val dense = "12345678901234567890"
        assertEquals(dense.chunked(10).first(),TextSegments.bisect(dense).first)
    }

    @Test fun aLinkOrEmailIsNotTwoSentencesAndTrailingWhitespaceStillWins() {
        for (token in listOf("https://kat.example.org/search?id=42", "name.surname@example.org",
            "v1.2.3-beta", "X123.45Y")) {
            val source = "A $token B"
            val (left, right) = TextSegments.bisect(source)
            assertEquals(source, left + right)
            assertTrue(source, token in left || token in right)
        }
        assertEquals("Price:", TextSegments.bisect("Price: 42").first.trimEnd())
        assertEquals("Встреча!", TextSegments.bisect("Встреча! Сегодня.").first)
    }

    @Test fun structuralWhitespaceNeverEntersIndexTokenizer() {
        for(separator in listOf("\n","\n\n","\r\n","　　"," \t\n")) {
            var called=0
            assertEquals(listOf(separator),TextSegments.splitForTranslation(separator){called++;false})
            assertEquals(0,called)
        }
        val source="甲乙丙丁戊。\n\n　　己庚辛壬癸。\n\n最后一段。"
        val parts=TextSegments.splitForTranslation(source){assertFalse(it.isBlank());it.length<=5}
        assertEquals(source,parts.joinToString(""))
        assertTrue(parts.all{it.isBlank()||it.length<=5})
    }

    @Test fun budgetDoesNotCutDecimalOrGroupedNumber() {
        for ((text, number) in listOf(
            "please leave exactly 123.45 EUR before the visit" to "123.45",
            "сохранить значение 98.76 мм без округления" to "98.76",
            "甲乙丙丁戊123.45己庚辛壬癸" to "123.45",
            "甲乙丙丁戊12,345己庚辛壬癸" to "12,345",
            "الرقم المحدد ١٢٣.٤٥ وحدة" to "١٢٣.٤٥"
        )) {
            val (left,right) = TextSegments.bisect(text)
            assertEquals(text,left+right)
            assertTrue(text,left.contains(number) || right.contains(number))
            val parts=TextSegments.split(text){it.length<=30}
            assertEquals(text,parts.joinToString(""))
            assertTrue(text,parts.any{it.contains(number)})
        }
        assertTrue(TextSegments.bisect("Please ask them for a refund of 123.45 EUR; then confirm the other details").first.endsWith("123.45 EUR;"))
        assertTrue(TextSegments.bisect("This is step 12. Next comes the review").first.endsWith("12."))
        assertTrue(TextSegments.bisect("第一段落。下一段落还有一些内容").first.endsWith("。"))
        val dense=TextSegments.split("12345678901234567890"){it.length<=4}
        assertEquals("12345678901234567890",dense.joinToString(""))
        assertTrue(dense.all{it.length<=4})
    }
}
