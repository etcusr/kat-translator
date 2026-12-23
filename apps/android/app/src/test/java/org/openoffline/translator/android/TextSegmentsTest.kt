package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class TextSegmentsTest {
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
