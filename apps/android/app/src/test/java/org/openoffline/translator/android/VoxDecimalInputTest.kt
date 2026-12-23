package org.openoffline.translator.android

import org.junit.Assert.assertEquals
import org.junit.Test

class VoxDecimalInputTest {
    @Test fun onlyCompleteRussianEnglishExplicitSingleAmount() {
        val cases=listOf(
            "В баке 2 345,678 л." to "В баке 2345,678 л.",
            "Масса станка 1 205,005 кг." to "Масса станка 1205,005 кг.",
            "Расстояние 4\u00A0012,345 м." to "Расстояние 4012,345 м.",
            "Стоимость 1\u202F234\u202F567,890 EUR." to "Стоимость 1234567,890 EUR.",
            "От отметки -2 001,234 м." to "От отметки -2001,234 м."
        )
        for((original,prepared) in cases) {
            assertEquals(prepared,VoxDecimalInput.prepare(original,"ru","en"))
            assertEquals(prepared,VoxDecimalInput.prepare(prepared,"ru","en"))
            assertEquals(original,VoxDecimalInput.prepare(original,"ru","vi"))
            assertEquals(original,VoxDecimalInput.prepare(original,"en","ru"))
            assertEquals(original,VoxDecimalInput.prepare(original,"ru","en",completeInput=false))
        }
        for(original in listOf("1 234,567","1 234,56 кг","1 234.567 кг","01 234,567 кг",
            "12 34 567,890 кг","12  345,678 кг","3 1 234,567 кг",
            "2\n345,678 кг","2\t345,678 кг","A1 234,567 кг",
            "№ 1 234,567 кг","Код: 1 234,567 кг","1 234,567 кг/с",
            "1 234,567 мс","1 234,567 м²","Две цифры 1 234,567 кг и 7 кг",
            "Вес 1 234,567 кг и 2 345,678 кг","Номер 934,123")) {
            assertEquals(original,VoxDecimalInput.prepare(original,"ru","en"))
        }
    }
}
