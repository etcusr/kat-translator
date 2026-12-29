package org.openoffline.translator.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ParagraphTranslationTest {
    @Test fun restoreFlattenedNumberedListsWithoutRetranslatingItems() {
        val plan = requireNotNull(ParagraphTranslation.of("1) Хлеб\n2) Молоко\n\n3) Сыр"))
        for(whole in listOf("1) Bread 2) Milk 3) Cheese", " 1) Bread\r\n2) Milk  3) Cheese ")) {
            assertEquals("1) Bread\n2) Milk\n\n3) Cheese", plan.contextual(whole,"ru","en"))
        }
        assertEquals("1. Bread\n2. Milk\n\n3. Cheese",plan.contextual("1. Bread 2. Milk 3. Cheese","ru","en"))
        assertEquals("1. Bread\n2. Milk\n\n3. Cheese",plan.contextual("1. Bread\n2. Milk\n3. Cheese","ru","en"))
        val numbered = requireNotNull(ParagraphTranslation.of((1..12).joinToString("\n") { "$it. Строка" }))
        val lines = (1..12).map { "$it. Line" }
        assertEquals(lines.joinToString("\n"),numbered.contextual(lines.joinToString(" "),"ru","en"))
    }

    @Test fun uncertainListsStillRequestIndependentAnchors() {
        val plan = requireNotNull(ParagraphTranslation.of("1) Хлеб\n2) Молоко\n3) Сыр"))
        for(whole in listOf(
            "1) Bread 3) Cheese 2) Milk",
            "1) Bread 2) Milk 2) Cheese",
            "1. Bread\n2. Milk\n2. Cheese",
            "1. Bread\nMilk\n3. Cheese",
            "1) Bread 2) Milk",
            "1) Bread 2) 3) Cheese",
            "1) Bread 2) Milk 3) Cheese 4) Jam",
            "1) Bread 2.5 gallons of milk 3) Cheese",
            "1) Bread 2) Milk3) Cheese",
            "Shopping list 1) Bread 2) Milk 3) Cheese",
            "1) Bread 2) Milk 3) Cheese, 2 kg"
        )) assertNull(whole,plan.contextual(whole,"ru","en"))
    }
}
