package org.openoffline.translator.android

import org.junit.Assert.assertEquals
import org.junit.Test

class VoxSpokenClockTest {
    @Test fun explicitDeadlineHalfHourPreservesCueAndNounBoundaries() {
        assertEquals("Мне надо быть дома не позднее 2:30.",VoxSpokenClock.prepare("Мне надо быть дома не позднее половины третьего.","ru","en"))
        assertEquals("Не раньше 4:30.",VoxSpokenClock.prepare("Не раньше половины пятого.","ru","en"))
        val noun = "Прочитай не позже половины третьего тома."
        assertEquals(noun,VoxSpokenClock.prepare(noun,"ru","en"))
        val cut = "не позже половины третьего"
        assertEquals(cut,VoxSpokenClock.prepare(cut,"ru","en",allowUnpunctuatedEnd=false))
    }

    @Test fun fragmentEndIsNotAnActualSentenceEnd() {
        val fragment="Дошли до половины третьего"
        assertEquals(fragment,VoxSpokenClock.prepare(fragment,"ru","en",allowUnpunctuatedEnd=false))
        assertEquals("До 2:30.",VoxSpokenClock.prepare("До половины третьего.","ru","en",allowUnpunctuatedEnd=false))
        assertEquals("до 2:30",VoxSpokenClock.prepare("до половины третьего","ru","en"))
    }

    @Test fun halfHoursAreNormalizedOnlyInValidatedRussianToEnglishDirection() {
        val cases = listOf(
            "Я буду занят до половины третьего." to "Я буду занят до 2:30.",
            "Том приехал около половины третьего." to "Том приехал около 2:30.",
            "Том приехал полтретьего." to "Том приехал в 2:30.",
            "Встречаемся в половине второго." to "Встречаемся в 1:30.",
            "Приходите к половине двенадцатого." to "Приходите к 11:30.",
            "Вернусь в половине первого." to "Вернусь в 12:30.",
            "Встречаемся около половины восьмого." to "Встречаемся около 7:30.",
            "Том приехал полчетвёртого." to "Том приехал в 3:30.",
            "Я буду ждать до половины третьего утра." to "Я буду ждать до 2:30.",
            "Он приехал полтретьего дня." to "Он приехал в 14:30.",
            "Не приходите раньше половины пятого вечера." to "Не приходите раньше 16:30."
        )
        for ((original, normalized) in cases) {
            assertEquals(normalized,VoxSpokenClock.prepare(original,"ru","en"))
            assertEquals(original,VoxSpokenClock.prepare(original,"ru","vi"))
        }
        for (text in listOf("Я съел половину третьего яблока.", "Дошли до половины третьего этажа.",
            "Я прочитал до половины третьего тома.", "Половина третьего класса ушла.",
            "Буду занят ещё два с половиной часа.", "Около половины третьего дня путешествия.",
            "Около половины первого вечера.", "До половины девятого ночи.")) {
            assertEquals(text,VoxSpokenClock.prepare(text,"ru","en"))
        }
    }
    @Test fun explicitHalfHourDaypartBothDirections() {
        val en="Do not arrive before half past four in the afternoon."
        val ru="Не приходите раньше половины пятого вечера."
        assertEquals("Do not arrive before 16:30.",VoxSpokenClock.prepare(en,"en","ru"))
        assertEquals("Не приходите раньше 16:30.",VoxSpokenClock.prepare(ru,"ru","en"))
        assertEquals("Do not arrive before 16:30.",VoxSpokenClock.review(en,"en","ru"))
        assertEquals("Не приходите раньше 16:30.",VoxSpokenClock.review(ru,"ru","en"))
        for(text in listOf("Meet at half past four.","Half past four in the afternoon of the trip.","Meet at half past twelve in the evening.")) {
            assertEquals(text,VoxSpokenClock.prepare(text,"en","ru"))
        }
        val cut="Meet at half past four in the afternoon"
        assertEquals(cut,VoxSpokenClock.prepare(cut,"en","ru",allowUnpunctuatedEnd=false))
        assertEquals(en,VoxSpokenClock.prepare(en,"en","vi"))
    }

}
