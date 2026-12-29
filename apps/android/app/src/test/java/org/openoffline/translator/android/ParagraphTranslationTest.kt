package org.openoffline.translator.android

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ParagraphTranslationTest {
    @Test fun reuseAnchorsWithinOneRequestOnlyAndGuardEveryLine() {
        val plan = requireNotNull(ParagraphTranslation.of("Item\nTotal\nItem\nItem"))
        var calls = 0
        var checks = 0
        repeat(2) {
            assertEquals(plan.parts,plan.anchors({ checks++ }) { calls++;it })
        }
        assertEquals(4,calls)
        assertEquals(8,checks)
    }

    @Test fun alignRepeatedParagraphsWithDifferentSentenceBoundaries() {
        val source = List(24) { "Сообщение $it отправлено. Проверьте статус." }
        val translated = List(24) { "Message $it has been sent. Check the status." }
        val anchors = List(24) { "Message $it was sent, check the status." }
        val plan = requireNotNull(ParagraphTranslation.of(source.joinToString("\n\n")))
        val whole = translated.joinToString(" ")
        assertEquals(translated.joinToString("\n\n"),plan.align(whole,anchors,"ru","en"))
        assertNull(plan.align(whole,anchors.drop(1),"ru","en"))
        assertNull(plan.align(whole,List(24){"Nothing in common."},"ru","en"))
    }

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
