package org.openoffline.translator.android

import org.openoffline.translator.inference.VoxSpokenAmount
import org.junit.Assert.*
import org.junit.Test

class VoxNumericReviewTest {
    private fun compare(a:String,b:String,source:String,target:String,expected:Boolean) {
        val review=VoxNumericReview.expected(a,source,target)
        assertNotNull(a,review)
        assertEquals("$a -> $b",expected,review!!.mismatch(b))
    }
    @Test fun explicitChineseScaleReview() {
        val pairs=listOf(
            Triple("预算为3.5万元。","Бюджет 35 тысяч юаней.","Бюджет 3 500 юаней."),
            Triple("库存约有0.6万件。","На складе 6 000 единиц.","В наличии около 0,6 тыс. единиц."),
            Triple("合同金额为0.08亿元。","Сумма 8 миллионов юаней.","Сумма 0,08 миллиарда юаней."),
            Triple("预计收入为2.4亿元。","Доход 240 млн юаней.","Доход 24 миллиона юаней."),
            Triple("常住人口为1.75万人。","Население 17,5 тысяч человек.","Население 1 750 человек."),
            Triple("预算为2.5万元，实际支出为18000元。","Бюджет 25 тысяч юаней, расходы 18 000 юаней.","Бюджет 2 500 юаней, расходы 18 000 юаней."),
            Triple("記錄共有0.025萬條。","Записей 250.","Записей 25.")
        )
        for((zh,correct,wrong) in pairs) {
            compare(zh,correct,"zh","ru",false)
            compare(zh,wrong,"zh","ru",true)
        }
        for(ambiguous in listOf("3万5千元","3万零五元","负3万元","-3万元","A3万元","3.14159万元","3万公里","3万件，19:45","3万件，另有万一")) {
            assertNull(ambiguous,VoxNumericReview.expected(ambiguous,"zh","ru"))
        }
        assertNull(VoxNumericReview.expected("3.5万元","zh","en"))
        assertNull(VoxChineseScale.mismatch(listOf("35000"),"Тридцать пять тысяч"))
        assertNull(VoxChineseScale.mismatch(listOf("35000"),"35 000 юаней и 5 билетов"))
    }
    @Test fun chineseScaleRestoreExactCorpus() {
        val pairs=listOf(
            Triple("预算为3.5万元。", "Бюджет составляет 35 тысяч юаней.", "Бюджет составляет 35 тысяч юаней."),
            Triple("该项目耗资12万元。", "Стоимость этого проекта составила 120 тысяч юаней.", "Стоимость этого проекта составила 120 тысяч юаней."),
            Triple("去年接待了8.2万人。", "В прошлом году было принято 82 тысячи человек.", "В прошлом году было принято 82 тысячи человек."),
            Triple("预计收入为2.4亿元。", "Ожидаемый доход составит 240 миллионов юаней.", "Ожидаемый доход составит 240 миллионов юаней."),
            Triple("常住人口为1.75万人。", "Постоянная численность населения составляет 17,5 тысяч человек.", "Постоянная численность населения составляет 17,5 тысяч человек."),
            Triple("系统可处理15万条记录。", "Система может обработать 150 000 записей.", "Система может обработать 150 000 записей."),
            Triple("库存约有0.6万件。", "В наличии около 0,6 тыс. единиц.", "В наличии около 6 000 единиц."),
            Triple("合同金额为0.08亿元。", "Сумма контракта составляет 0,08 миллиарда юаней.", "Сумма контракта составляет 8 000 000 юаней."),
            Triple("预算为2.5万元，实际支出为18000元。", "Бюджет составил 25 тысяч юаней, а фактические расходы — 18 000 юаней.", "Бюджет составил 25 тысяч юаней, а фактические расходы — 18 000 юаней."),
            Triple("仓库有3万件商品，另外有250件待检。", "На складе находится 30 тысяч товаров, а ещё 250 товаров требуют проверки.", "На складе находится 30 тысяч товаров, а ещё 250 товаров требуют проверки."),
            Triple("门票销售额约为0.25万元。", "Доход от продажи билетов составил примерно 0,25 тысячи юаней.", "Доход от продажи билетов составил примерно 2 500 юаней."),
            Triple("这次活动有0.04万人参加。", "В этом мероприятии приняли участие 0,04 тыс. человек.", "В этом мероприятии приняли участие 400 человек."),
            Triple("投入资金为0.009亿元。", "Инвестиции составили 0,009 миллиарда юаней.", "Инвестиции составили 900 000 юаней."),
            Triple("合同总价为1.02亿元。", "Общая стоимость контракта составляет 102 миллиона юаней.", "Общая стоимость контракта составляет 102 миллиона юаней."),
            Triple("仓库共有4.08万件货物。", "На складе находится 40,8 тысяч единиц грузов.", "На складе находится 40,8 тысяч единиц грузов."),
            Triple("系统处理了0.075万条信息。", "Система обработала 0,075 миллиона записей информации.", "Система обработала 750 записей информации."),
            Triple("去年该地区有29.8万人。", "В прошлом году в регионе проживало 298 000 человек.", "В прошлом году в регионе проживало 298 000 человек."),
            Triple("收入是0.005亿元，税费为2000元。", "Доход составил 0,005 миллиарда юаней, а налоги — 2000 юаней.", "Доход составил 0,005 миллиарда юаней, а налоги — 2000 юаней."),
            Triple("尚有1.2万件未售出。", "Ещё 12 тысяч единиц не проданы.", "Ещё 12 тысяч единиц не проданы."),
            Triple("预算上限为0.12亿元。", "Лимит бюджета составляет 0,12 миллиарда юаней.", "Лимит бюджета составляет 12 000 000 юаней."),
            Triple("本月销售收入为0.42万元。", "Доход от продаж в этом месяце составил 0,42 тысячи юаней.", "Доход от продаж в этом месяце составил 4 200 юаней."),
            Triple("报名费合计0.015万元。", "Общая стоимость регистрации составляет 0,015 миллиона юаней.", "Общая стоимость регистрации составляет 150 юаней."),
            Triple("活动预计接待0.36万人。", "Ожидается, что мероприятие примет 3,6 тысячи человек.", "Ожидается, что мероприятие примет 3,6 тысячи человек."),
            Triple("该区现有0.062万人。", "В этом районе проживает 0,062 миллиона человек.", "В этом районе проживает 620 человек."),
            Triple("公司收到了0.031万件订单。", "Компания получила 0,031 миллиона заказов.", "Компания получила 0,031 миллиона заказов."),
            Triple("系统新增0.084万条记录。", "В системе появилось 0,084 миллиона новых записей.", "В системе появилось 0,084 миллиона новых записей."),
            Triple("计划投入0.035亿元。", "Планируется вложить 0,035 миллиарда юаней.", "Планируется вложить 3 500 000 юаней."),
            Triple("维修费用预计0.0012亿元。", "Расходы на ремонт оцениваются в 0,0012 миллиарда юаней.", "Расходы на ремонт оцениваются в 120 000 юаней."),
            Triple("剩余库存为0.017万件。", "Остатки запасов составляют 0,017 тыс. единиц.", "Остатки запасов составляют 170 единиц."),
            Triple("预算约为0.14亿元。", "Бюджет составляет примерно 0,14 миллиарда юаней.", "Бюджет составляет примерно 14 000 000 юаней."),
            Triple("去年的利润为3.2亿元。", "В прошлом году прибыль составила 320 миллионов юаней.", "В прошлом году прибыль составила 320 миллионов юаней."),
            Triple("仓库里有2.6万件商品。", "На складе находится 26 тысяч товаров.", "На складе находится 26 тысяч товаров."),
            Triple("价格为0.42元。", "Цена составляет 0,42 юаня.", "Цена составляет 0,42 юаня."),
            Triple("居民人数为4200人。", "Население составляет 4200 человек.", "Население составляет 4200 человек."),
            Triple("库存为0.42万件，另外50件待检。", "Запасы составляют 0,42 тыс. единиц, ещё 50 единиц требуют проверки.", "Запасы составляют 0,42 тыс. единиц, ещё 50 единиц требуют проверки."),
            Triple("2026年收入为0.42万元。", "Доход в 2026 году составит 0,42 миллиона юаней.", "Доход в 2026 году составит 0,42 миллиона юаней."),
            Triple("净亏损为负0.42万元。", "Чистый убыток составил отрицательный 0,42 тысячи юаней.", "Чистый убыток составил отрицательный 0,42 тысячи юаней."),
            Triple("订单价格为0.0001万元。", "Цена заказа составляет 0,0001 миллиона юаней.", "Цена заказа составляет 0,0001 миллиона юаней."),
            Triple("人数约为0.0003万人。", "Число людей составляет примерно 0,0003 миллиона.", "Число людей составляет примерно 0,0003 миллиона."),
            Triple("公路全长为0.42万公里。", "Общая длина дороги составляет 0,42 тысячи километров.", "Общая длина дороги составляет 0,42 тысячи километров."),
            Triple("库存为0.0123万件。", "Запасы составляют 0,0123 тыс. единиц.", "Запасы составляют 0,0123 тыс. единиц."),
            Triple("总金额为0.12亿元，其中税款为3万元。", "Общая сумма составляет 0,12 миллиарда юаней, из которых налоги — 30 тысяч юаней.", "Общая сумма составляет 0,12 миллиарда юаней, из которых налоги — 30 тысяч юаней."),
            Triple("增长率为0.42%。", "Темпы роста составили 0,42%.", "Темпы роста составили 0,42%."),
            Triple("请在下午4点20分抵达。", "Пожалуйста, прибыйте в 16:20.", "Пожалуйста, прибыйте в 16:20."),
            Triple("预算0.42万元。", "Бюджет 0,43 тысячи юаней.", "Бюджет 0,43 тысячи юаней."),
            Triple("预算0.42万元。", "Бюджет 0,42 тысячи долларов.", "Бюджет 0,42 тысячи долларов."),
            Triple("预算0.42万元。", "Бюджет минус 0,42 тысячи юаней.", "Бюджет минус 0,42 тысячи юаней."),
            Triple("预算0.42万元。", "Бюджет -0,42 тысячи юаней.", "Бюджет -0,42 тысячи юаней."),
            Triple("预算0.42万元，办理业务。", "Бюджет 0,42 тысячи юаней.", "Бюджет 0,42 тысячи юаней."),
            Triple("预算0.42万元。另有一件。", "Бюджет 0,42 тысячи юаней.", "Бюджет 0,42 тысячи юаней."),
            Triple("预算为一笔0.42万元。", "Бюджет 0,42 тысячи юаней.", "Бюджет 0,42 тысячи юаней."),
            Triple("预算0.42万元。", "Бюджет 0,42 тысячи юаней и 50 рублей.", "Бюджет 0,42 тысячи юаней и 50 рублей."),
            Triple("预算0.42万元。", "Бюджет 0,42 тысячи юаней.\n", "Бюджет 0,42 тысячи юаней.\n"),
            Triple("预算0.0001万元。", "Бюджет 0,0001 миллиона юаней.", "Бюджет 0,0001 миллиона юаней."),
            Triple("库存0.0123万件。", "Осталось 0,0123 тыс. единиц.", "Осталось 0,0123 тыс. единиц."),
            Triple("这笔钱是0.42万人民币。", "Выручка 0,42 тысячи человек.", "Выручка 0,42 тысячи человек."),
        )
        for((original,answer,expected) in pairs) {
            val actual=VoxChineseScale.restore(answer,original,"zh","ru")
            assertEquals(original,expected,actual)
            assertEquals(actual,VoxChineseScale.restore(actual,original,"zh","ru"))
        }
        val source="预算0.42万元。";val answer="Бюджет 0,42 тысячи юаней."
        assertEquals(answer,VoxChineseScale.restore(answer,source,"zh","ru",completeInput=false))
        assertEquals(answer,VoxChineseScale.restore(answer,source,"zh","en"))
    }
    @Test fun unambiguousThreePlaceDecimals() {
        val pairs = listOf(
            Triple("The weight is 1234.567 kg.", "Вес 1234,567 кг.", "Вес 1 234 567 кг."),
            Triple("The weight is 1,234.567 kg.", "Вес 1 234,567 кг.", "Вес 1 234 567 кг."),
            Triple("The change is -0.125 kg.", "Изменение -0,125 кг.", "Изменение -125 кг."),
            Triple("The change is +0.125 kg.", "Изменение +0,125 кг.", "Изменение +125 кг."),
            Triple("The weight is 1,234,567 kg.", "Вес 1 234 567 кг.", "Вес 1 234,567 кг."),
            Triple("The weight is 15,200.50 kg.", "Вес 15 200,50 кг.", "Вес 15 200,05 кг.")
        )
        for ((en, ru, wrong) in pairs) {
            compare(en, ru, "en", "ru", false)
            compare(ru, en, "ru", "en", false)
            compare(en, wrong, "en", "ru", true)
            compare(wrong, en, "ru", "en", true)
        }
        compare("The weight is 1,234 kg.", "Вес 1 234 кг.", "en", "ru", false)
        compare("Вес 1 234 кг.", "The weight is 1,234 kg.", "ru", "en", false)
    }

    @Test fun signedAmountsRecognizeUnicodeMinusAndCurrencyPrefixes() {
        compare("Change −12 kg.", "Изменение -12 кг.", "en", "ru", false)
        compare("Изменение −12 кг.", "Change 12 kg.", "ru", "en", true)
        compare("Balance -$12.50.", "Баланс −12,50 долларов.", "en", "ru", false)
        compare("Баланс 12,50 долларов.", "Balance −$12.50.", "ru", "en", true)
        compare("Balance $-12.", "Баланс -12 долларов.", "en", "ru", false)
        compare("Balance -€12.", "Баланс 12 евро.", "en", "ru", true)
        compare("Balance −$12.", "Баланс − 12 долларов.", "en", "ru", false)
        compare("Balance − 12 dollars.", "Баланс 12 долларов.", "en", "ru", true)
        compare("Balance − $12.", "Баланс $− 12.", "en", "ru", false)
        compare("Balance +$12.", "Баланс 12 долларов.", "en", "ru", false)
        compare("Price $10 -$12.", "Цена $10–$12.", "en", "ru", false)
        compare("Price $10 - $12.", "Цена $10–$12.", "en", "ru", false)
        compare("Price $10 -$12.", "Цена $10–$13.", "en", "ru", true)
    }

    @Test fun spelledUnitsAreStillReviewedAlongsideDigitPrices() {
        assertEquals("I paid 25 dollars for 2 tickets.",VoxSpokenAmount.review("I paid 25 dollars for two tickets.","en","ru"))
        assertEquals("Я купил 2 билета за 25 долларов.",VoxSpokenAmount.review("Я купил два билета за 25 долларов.","ru","en"))
        assertEquals("25 долларов\\n2 билета",VoxSpokenAmount.review("25 долларов\\n2 билета","ru","en"))
    }

    @Test fun explicitWholeHourAndDaypart() {
        compare("The restaurant closes at 9 p.m.","Ресторан закрывается в 21:00.","en","ru",false)
        compare("The restaurant closes at 9 p.m.","Ресторан закрывается в 09:00.","en","ru",true)
        compare("The meeting begins at 8 AM.","Встреча начинается в 8 утра.","en","ru",false)
        compare("The meeting begins at 8 AM.","Встреча начинается в 8 вечера.","en","ru",true)
        compare("В восемь вечера.","At eight o'clock in the evening.","ru","en",false)
        compare("В восемь вечера.","At eight in the morning.","ru","en",true)
        compare("Мне надо быть дома не позднее половины третьего.","I need to be home by 2:30 at the latest.","ru","en",false)
        compare("Мне надо быть дома не позднее половины третьего.","I need to be home by 3:30 at the latest.","ru","en",true)
        compare("19:15","7:15 p.m.","ru","en",false)
        compare("19:15","7:15 a.m.","ru","en",true)
        assertNull(VoxNumericReview.expected("in 1915","en","ru"))
        assertNull(VoxNumericReview.expected("order 1915","en","ru"))
        assertNull(VoxNumericReview.expected("Wait five hours.","en","ru"))
    }
    @Test fun explicitMinutesRespectDaypartsOnTheSameLine() {
        compare("В 7:15 вечера.", "At 7:15 PM.", "ru", "en", false)
        compare("В 7:15 вечера.", "At 7:15 AM.", "ru", "en", true)
        compare("At 7:15 in the evening.", "В 19:15.", "en", "ru", false)
        compare("At 7:15 in the evening.", "В 7:15 утра.", "en", "ru", true)
        compare("At 12:05 a.m.", "В 12:05 ночи.", "en", "ru", false)
        compare("At 12:05 p.m.", "В 12:05 ночи.", "en", "ru", true)
        compare("At 1:15 in the afternoon.", "В 1:15 дня.", "en", "ru", false)
        compare("At 7:15\nPM meeting", "В 7:15", "en", "ru", false)
        compare("В 7:15\nвечера", "At 7:15", "ru", "en", false)
        assertEquals("В 7:15 вечера.",VoxSpokenClock.prepare("В 7:15 вечера.","ru","en"))
    }

    @Test fun equivalentAndReversedExplicitBounds() {
        compare("No less than 5 minutes.","Не менее 5 минут.","en","ru",false)
        compare("No less than 5 minutes.","Не более 5 минут.","en","ru",true)
        compare("Не ранее 9:00.","At 9:00 at the earliest.","ru","en",false)
        compare("Не ранее 9:00.","No later than 9:00.","ru","en",true)
        compare("At least five minutes.","Пять минут.","en","ru",false)
    }
    @Test fun canonicalCountNounsAndOmittedOneThousand() {
        val cases=listOf(
            Triple("На складе тысяча двадцать три коробки.","There are 1,023 boxes in the warehouse.","There are 1,230 boxes in the warehouse."),
            Triple("В отчёте указано сто пятьдесят шесть заявок.","The report lists 156 applications.","The report lists 165 applications."),
            Triple("Команда получила две тысячи пятнадцать баллов.","The team scored 2,015 points.","The team scored 2,150 points."),
            Triple("За неделю пришло пять тысяч заявок.","5,000 applications arrived this week.","500 applications arrived this week."),
            Triple("В партии тысяча коробок.","There are 1,000 boxes in the batch.","There are 100 boxes in the batch."),
            Triple("Участник получил двести семьдесят один балл.","The participant scored 271 points.","The participant scored 217 points.")
        )
        for((ru,correct,wrong) in cases) {
            compare(ru,correct,"ru","en",false)
            compare(correct,ru,"en","ru",false)
            compare(ru,wrong,"ru","en",true)
            compare(wrong,ru,"en","ru",true)
        }
        compare("The report lists one hundred and fifty-six applications.","В отчете перечислено 156 заявок.","en","ru",false)
        compare("The report lists one hundred and fifty-six applications.","В отчете перечислено 165 заявок.","en","ru",true)
        for(ambiguous in listOf("one two boxes","one and two applications","half a point","negative twenty points")) {
            assertEquals(ambiguous,VoxSpokenAmount.review(ambiguous,"en","ru"))
        }
        for(ambiguous in listOf("тысяча тысяча коробок","один тысяча коробок","полторы тысячи коробок","минус сто заявок")) {
            assertEquals(ambiguous,VoxSpokenAmount.review(ambiguous,"ru","en"))
        }
        assertNull(VoxNumericReview.expected("тысяча двадцать три коробки","ru","vi"))
    }

    @Test fun explicitSpokenQuantities() {
        compare("I paid twenty dollars.","Я заплатил 20 долларов.","en","ru",false)
        compare("Я заплатил двадцать долларов.","I paid 25 dollars.","ru","en",true)
        compare("The hotel costs three hundred and twenty dollars.","Отель стоит 320 долларов.","en","ru",false)
        compare("Я заплатил двести пятьдесят евро.","I paid 250 euros.","ru","en",false)
        compare("I need 2 kilograms of rice.","Мне нужно два килограмма риса.","en","ru",false)
        compare("Buy 15 tickets.","Купите четырнадцать билетов.","en","ru",true)
        compare("I paid fifty euros.","Я заплатил шестьдесят евро.","en","ru",true)
        compare("I paid twelve dollars and twenty euros.","Я заплатил 20 долларов и 12 евро.","en","ru",true)
        compare("USD 40; EUR 25","25 EUR; 40 USD","en","ru",false)
        compare("USD 40; EUR 25","EUR 40; USD 25","en","ru",true)
        for(ambiguous in listOf("one two dollars","one and two dollars","negative twenty euros","half a dollar")) {
            assertEquals(ambiguous,VoxSpokenAmount.review(ambiguous,"en","ru"))
        }
        assertNull(VoxNumericReview.expected("twenty dollars","en","vi"))
    }
}
