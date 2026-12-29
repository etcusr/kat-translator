package org.openoffline.translator.android

import org.junit.Assert.*
import org.junit.Test

class VoxTravelTest {
    private fun ru(text:String, speech:Boolean=false) = VoxTravel.prepare(text,"ru","vi",speech)
    private fun vi(text:String, speech:Boolean=false) = VoxTravel.prepare(text,"vi","ru",speech)

    @Test fun languagePairAndTypedPunctuationAreScoped() {
        assertFalse(VoxTravel.supports("ru","en"))
        assertEquals("полкило",VoxTravel.prepare("полкило","ru","es",true))
        assertEquals("сколько стоит рис.",ru("сколько стоит рис."))
        assertEquals("можно взять меню?",ru("можно взять меню?",true))
        assertEquals("я не знаю сколько стоит рис",ru("я не знаю сколько стоит рис",true))
        assertEquals("Это https://example.com/полкило",ru("Это https://example.com/полкило"))
    }
    @Test fun unpunctuatedQuestions() {
        assertEquals("где остановка?",ru("где остановка",true))
        assertEquals("если возьму две, сколько надо заплатить?",ru("если возьму две сколько надо заплатить",true))
        assertEquals("можно оплатить картой? Сколько вы берёте за обмен?",ru("можно оплатить картой сколько вы берёте за обмен",true))
        assertEquals("Tổng cộng bao nhiêu?",vi("Tổng cộng bao nhiêu.",true))
        assertEquals("Dời lịch được không anh?",vi("Dời lịch được không anh",true))
        assertEquals("Được rồi.",vi("Được rồi.",true))
    }
    @Test fun timeUsesClockArithmetic() {
        assertEquals("lúc 05:40 sáng",vi("lúc sáu giờ kém hai mươi sáng"))
        assertEquals("lúc 00:45 sáng",vi("lúc một giờ kém 15 sáng"))
        assertEquals("lúc 15:30",vi("lúc ba giờ rưỡi chiều"))
        assertEquals("hết ba giờ",vi("hết ba giờ"))
        assertEquals("04:45",ru("без четверти пять утра"))
        assertEquals("17:45",ru("без четверти шесть вечера"))
        assertEquals("trước 14:00 giá 80.000 đồng, sau 14:00",vi("trước 2 giờ chiều giá 80.000 đồng, sau 2 giờ"))
        assertEquals("lúc 06:30",vi("lúc 06:30"))
        assertEquals("trước 15:00 và sau 15:00",vi("trước 3 giờ chiều và sau 3 giờ"))
    }
    @Test fun pricesAndLocalWeights() {
        assertEquals("800 gam cá",vi("tám lạng cá"))
        assertEquals("500 gam bơ",vi("nửa ký bơ"))
        assertEquals("какая цена? взвесьте 500 граммов",ru("какая цена? взвести полкило",true))
        assertEquals("500 граммов риса",ru("полкило риса"))
        assertEquals("Чек на 380 000 донгов",ru("Чек на триста восемьдесят тысяч донгов"))
        assertEquals("Giá 42.000 đồng",vi("Giá bốn mươi hai nghìn đồng"))
        assertEquals("Giá 635.000 đồng",vi("Giá sáu trăm ba mươi lăm nghìn đồng"))
        assertEquals("Đi 3 ngày",vi("Đi 3 ngày"))
    }
    @Test fun vocabularyIsContextual() {
        assertEquals("Хойан",ru("Хойан"))
        assertEquals("Билет в Hội An",ru("Билет в Хойан"))
        assertEquals("Можно пересесть к окну?",ru("Можно пересесть к окну?"))
        assertEquals("xe buýt tới trạm xe buýt cuối cùng",vi("xe buýt tới bến cuối"))
        assertEquals("hai số cuối của biển số là 03",vi("biển số đuôi không ba",true))
        assertEquals("xe buýt số 7",vi("xe buýt số bảy",true))
        assertEquals("mini bao",vi("mini bao",true))
        assertEquals("khách sạn minibar",vi("khách sạn mini bao",true))
    }
    @Test fun keepAmbiguityAndDoNotInventPrices() {
        assertEquals("lúc 11:00 trưa",vi("lúc mười một giờ trưa"))
        assertEquals("lúc bốn giờ kém 15",vi("lúc bốn giờ kém 15"))
        assertEquals("Отдадите залог за 30 минут?",ru("Отдадите залог за 30 минут?"))
        assertTrue(VoxAmounts.mismatch("12,50 USD","12.05 долларов"))
        assertTrue(VoxAmounts.mismatch("12,50 USD","12,50 юаней"))
        assertFalse(VoxAmounts.mismatch("12,50 USD","12.5 долларов"))
        assertEquals("500 кг",VoxAmounts.restoreDong("500 đồng","500 кг","ru"))
    }
    @Test fun neverExpandPartOfALargerQuantity() {
        assertEquals("mười ba lạng",vi("mười ba lạng"))
        assertEquals("2,5 lạng",vi("2,5 lạng"))
        assertEquals("hai mươi hai giờ tối",vi("hai mươi hai giờ tối"))
        assertEquals("Anh hay đi bộ.",vi("Anh hay đi bộ.",true))
        assertEquals("Можно пересесть к окну в автобусе?",ru("Можно пересесть к окну в автобусе?"))
        assertEquals("200 000",VoxAmounts.restoreDong("một triệu 200.000 đồng","200 000","ru"))
        for (r in listOf("500 иен","500 GBP","₩500","500 фунтов")) {
            assertEquals(r,VoxAmounts.restoreDong("500 đồng",r,"ru"))
        }
    }
    @Test fun guardMatchesCurrencyAndQuantityTogether() {
        assertFalse(VoxAmounts.mismatch("300.000 đồng","300 тысяч донгов"))
        assertFalse(VoxAmounts.mismatch("500 г","500 gam"))
        assertTrue(VoxAmounts.mismatch("300.000 đồng","300 000 юаней"))
        assertTrue(VoxAmounts.mismatch("4 000 рублей и 20 евро","20 rúp và 4.000 euro"))
        assertTrue(VoxAmounts.mismatch("доплата 25%","phụ thu 2%"))
        assertTrue(VoxAmounts.mismatch("800 gam","8 фунтов"))
        assertTrue(VoxAmounts.mismatch("04:15","4:50"))
        assertFalse(VoxAmounts.mismatch("04:15","4:15"))
        assertTrue(VoxAmounts.mismatch("500 đồng","$500"))
        assertFalse(VoxAmounts.mismatch("USD 40","40 долларов"))
        assertTrue(VoxAmounts.mismatch("Цена 300 000","Giá 300 USD"))
    }
    @Test fun aMissingCurrencyNeedsOneUnambiguousNumber() {
        assertEquals("Возвращу 150 000 донгов.",VoxAmounts.restoreDong("150.000 đồng","Возвращу 150 000.","ru"))
        assertEquals("60.000 đồng",VoxAmounts.restoreDong("60 тысяч донгов","60.000","vi"))
        for (r in listOf("250 000 юаней","250 000 и 20","200 000")) {
            assertEquals(r,VoxAmounts.restoreDong("250.000 đồng",r,"ru"))
        }
        assertEquals("250 000",VoxAmounts.restoreDong("250.000","250 000","ru"))
    }

    @Test fun neverTurnQuantitiesCodesOrSignChangesIntoDongPrices() {
        for(result in listOf("500 мл","500m","500 °C","500 м²","500 kWh","500 ГБ","500 билетов",
            "JPY 500","A500","№ 500","Код: 500","−500","- 500","500/шт.")) {
            assertEquals(result,VoxAmounts.restoreDong("500 đồng",result,"ru"))
        }
        for(result in listOf("500 ml","500 chai","mã 500","500 cm")) {
            assertEquals(result,VoxAmounts.restoreDong("500 донгов",result,"vi"))
        }
        assertEquals("500",VoxAmounts.restoreDong("−500 đồng","500","ru"))
        assertEquals("Цена 500 донгов!",VoxAmounts.restoreDong("500 đồng","Цена 500!","ru"))
        assertEquals("Giá 500 đồng.",VoxAmounts.restoreDong("500 донгов","Giá 500.","vi"))
    }

    @Test fun compareSignedPricesAcrossSeparatorsAndCurrencyPositions() {
        assertTrue(VoxAmounts.mismatch("−500 đồng","500 донгов"))
        assertFalse(VoxAmounts.mismatch("−500 đồng","- 500 донгов"))
        assertFalse(VoxAmounts.mismatch("-₫500","−500 донгов"))
        assertFalse(VoxAmounts.mismatch("USD −12,50","-12.5 долларов"))
        assertTrue(VoxAmounts.mismatch("−$12.50","12,50 долларов"))
        assertTrue(VoxAmounts.mismatch("−300.000 đồng","300 тысяч донгов"))
        assertFalse(VoxAmounts.mismatch("-300.000 đồng","−300 тысяч донгов"))
        assertFalse(VoxAmounts.mismatch("100-500 đồng","100–500 донгов"))
    }
}
