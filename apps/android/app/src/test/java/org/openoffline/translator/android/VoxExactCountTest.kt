package org.openoffline.translator.android

import org.junit.Assert.assertEquals
import org.junit.Test

class VoxExactCountTest {
    @Test fun observedCorrectionsAndIdempotence() {
        val cases=listOf(
            Triple("На складе тысяча двадцать три коробки.", "There are 1,230 boxes in the warehouse.", "There are 1,023 boxes in the warehouse."),
            Triple("Команда получила две тысячи пятнадцать баллов.", "The team received 2,150 points.", "The team received 2,015 points."),
            Triple("На складе тысяча тридцать семь коробок.", "There are 1,370 boxes in the warehouse.", "There are 1,037 boxes in the warehouse."),
            Triple("В отгрузке одна тысяча пятьдесят две коробки.", "There are 1,520 boxes in the shipment.", "There are 1,052 boxes in the shipment."),
            Triple("На складе две тысячи сорок две коробки.", "There are 2,42 boxes in the warehouse.", "There are 2,042 boxes in the warehouse."),
            Triple("В реестре тысяча сорок восемь заявок.", "There are 1,48 applications in the registry.", "There are 1,048 applications in the registry."),
            Triple("У участника тысяча тридцать четыре балла.", "The participant has 1,340 points.", "The participant has 1,034 points."),
            Triple("Команда набрала две тысячи двадцать семь баллов.", "The team scored 2,270 points.", "The team scored 2,027 points.")
        )
        for((original,answer,expected) in cases){
            assertEquals(expected,VoxExactCount.restore(answer,original,"ru","en"))
            assertEquals(expected,VoxExactCount.restore(expected,original,"ru","en"))
            assertEquals(false,VoxExactCount.expected(original,"ru","en")?.let{VoxExactCount.mismatch(it,expected,"en")})
            assertEquals(true,VoxExactCount.expected(original,"ru","en")?.let{VoxExactCount.mismatch(it,answer,"en")})
            assertEquals(answer,VoxExactCount.restore(answer,original,"ru","en",false))
            assertEquals(answer,VoxExactCount.restore(answer,original,"ru","vi"))
        }
    }
    @Test fun unsupportedAndCorrectUnchanged() {
        val cases=listOf(
            Pair("На складе тысяча двадцать три коробки.", "There are 1,023 boxes in the warehouse."),
            Pair("На складе тысяча двадцать три коробки.", "There are 1,240 boxes in the warehouse."),
            Pair("На складе тысяча двадцать три коробки.", "There are 1,230 points in the warehouse."),
            Pair("На складе тысяча двадцать три коробки.", "There are 1,230 boxes and 5 crates."),
            Pair("На складе тысяча двадцать три коробки.", "There are about 1,230 boxes."),
            Pair("На складе тысяча двадцать три коробки.", "There are one thousand two hundred thirty boxes."),
            Pair("На складе тысяча двадцать три коробки.", "In one day 1,230 boxes arrived."),
            Pair("На складе около тысячи двадцати трёх коробок.", "There are 1,230 boxes in the warehouse."),
            Pair("На складе не тысяча двадцать три коробки.", "There are 1,230 boxes in the warehouse."),
            Pair("В 2026 году было тысяча двадцать три коробки.", "There are 1,230 boxes in the warehouse."),
            Pair("На складе тысяча двадцать три коробки и пять ящиков.", "There are 1,230 boxes in the warehouse."),
            Pair("На складе тысяча двадцать три коробок.", "There are 1,230 boxes in the warehouse."),
            Pair("На складе тысяча двести тридцать четыре коробки.", "There are 1,324 boxes in the warehouse."),
            Pair("На складе тысяча двадцать три коробки.\n", "There are 1,230 boxes in the warehouse."),
            Pair("На складе тысяча двадцать три коробки.", "There are 12,30.5 boxes in the warehouse.")
        )
        for((original,answer) in cases)assertEquals(answer,VoxExactCount.restore(answer,original,"ru","en"))
    }
}
