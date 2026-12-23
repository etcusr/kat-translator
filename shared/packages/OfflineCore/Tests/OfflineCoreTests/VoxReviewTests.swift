import XCTest
@testable import OfflineCore

final class VoxReviewTests: XCTestCase {
    private func check(_ input: String, _ output: String, _ from: SpeechLanguage, _ to: SpeechLanguage,
                       _ expected: VoxReview? = nil, line: UInt = #line) {
        let issues = VoxReview.check(input, translation: output, source: from, target: to)
        if let expected {
            XCTAssertTrue(issues.contains(expected), "Missing \(expected) in \(issues)", line: line)
        } else {
            XCTAssertTrue(issues.isEmpty, "Unexpected \(issues)", line: line)
        }
    }

    func testChineseExplicitScaleReview() {
        let pairs = [
            ("预算为3.5万元。", "Бюджет 35 тысяч юаней.", "Бюджет 3 500 юаней."),
            ("库存约有0.6万件。", "На складе 6 000 единиц.", "В наличии около 0,6 тыс. единиц."),
            ("合同金额为0.08亿元。", "Сумма 8 миллионов юаней.", "Сумма 0,08 миллиарда юаней."),
            ("预计收入为2.4亿元。", "Доход 240 млн юаней.", "Доход 24 миллиона юаней."),
            ("常住人口为1.75万人。", "Население 17,5 тысяч человек.", "Население 1 750 человек."),
            ("预算为2.5万元，实际支出为18000元。", "Бюджет 25 тысяч юаней, расходы 18 000 юаней.", "Бюджет 2 500 юаней, расходы 18 000 юаней."),
            ("記錄共有0.025萬條。", "Записей 250.", "Записей 25.")
        ]
        for (zh, correct, wrong) in pairs {
            check(zh, correct, .chinese, .russian)
            check(zh, wrong, .chinese, .russian, .figures)
        }
        for ambiguous in ["3万5千元", "3万零五元", "负3万元", "-3万元", "A3万元", "3.14159万元", "3万公里", "3万件，19:45", "3万件，另有万一"] {
            XCTAssertNil(VoxChineseScale.expected(ambiguous), ambiguous)
        }
        XCTAssertNil(VoxChineseScale.mismatch(["35000"], translation: "Тридцать пять тысяч"))
        XCTAssertNil(VoxChineseScale.mismatch(["35000"], translation: "35 000 юаней и 5 билетов"))
    }

    func testChineseScaleRestoreExactCorpus() {
        let pairs = [
            ("预算为3.5万元。", "Бюджет составляет 35 тысяч юаней.", "Бюджет составляет 35 тысяч юаней."),
            ("该项目耗资12万元。", "Стоимость этого проекта составила 120 тысяч юаней.", "Стоимость этого проекта составила 120 тысяч юаней."),
            ("去年接待了8.2万人。", "В прошлом году было принято 82 тысячи человек.", "В прошлом году было принято 82 тысячи человек."),
            ("预计收入为2.4亿元。", "Ожидаемый доход составит 240 миллионов юаней.", "Ожидаемый доход составит 240 миллионов юаней."),
            ("常住人口为1.75万人。", "Постоянная численность населения составляет 17,5 тысяч человек.", "Постоянная численность населения составляет 17,5 тысяч человек."),
            ("系统可处理15万条记录。", "Система может обработать 150 000 записей.", "Система может обработать 150 000 записей."),
            ("库存约有0.6万件。", "В наличии около 0,6 тыс. единиц.", "В наличии около 6 000 единиц."),
            ("合同金额为0.08亿元。", "Сумма контракта составляет 0,08 миллиарда юаней.", "Сумма контракта составляет 8 000 000 юаней."),
            ("预算为2.5万元，实际支出为18000元。", "Бюджет составил 25 тысяч юаней, а фактические расходы — 18 000 юаней.", "Бюджет составил 25 тысяч юаней, а фактические расходы — 18 000 юаней."),
            ("仓库有3万件商品，另外有250件待检。", "На складе находится 30 тысяч товаров, а ещё 250 товаров требуют проверки.", "На складе находится 30 тысяч товаров, а ещё 250 товаров требуют проверки."),
            ("门票销售额约为0.25万元。", "Доход от продажи билетов составил примерно 0,25 тысячи юаней.", "Доход от продажи билетов составил примерно 2 500 юаней."),
            ("这次活动有0.04万人参加。", "В этом мероприятии приняли участие 0,04 тыс. человек.", "В этом мероприятии приняли участие 400 человек."),
            ("投入资金为0.009亿元。", "Инвестиции составили 0,009 миллиарда юаней.", "Инвестиции составили 900 000 юаней."),
            ("合同总价为1.02亿元。", "Общая стоимость контракта составляет 102 миллиона юаней.", "Общая стоимость контракта составляет 102 миллиона юаней."),
            ("仓库共有4.08万件货物。", "На складе находится 40,8 тысяч единиц грузов.", "На складе находится 40,8 тысяч единиц грузов."),
            ("系统处理了0.075万条信息。", "Система обработала 0,075 миллиона записей информации.", "Система обработала 750 записей информации."),
            ("去年该地区有29.8万人。", "В прошлом году в регионе проживало 298 000 человек.", "В прошлом году в регионе проживало 298 000 человек."),
            ("收入是0.005亿元，税费为2000元。", "Доход составил 0,005 миллиарда юаней, а налоги — 2000 юаней.", "Доход составил 0,005 миллиарда юаней, а налоги — 2000 юаней."),
            ("尚有1.2万件未售出。", "Ещё 12 тысяч единиц не проданы.", "Ещё 12 тысяч единиц не проданы."),
            ("预算上限为0.12亿元。", "Лимит бюджета составляет 0,12 миллиарда юаней.", "Лимит бюджета составляет 12 000 000 юаней."),
            ("本月销售收入为0.42万元。", "Доход от продаж в этом месяце составил 0,42 тысячи юаней.", "Доход от продаж в этом месяце составил 4 200 юаней."),
            ("报名费合计0.015万元。", "Общая стоимость регистрации составляет 0,015 миллиона юаней.", "Общая стоимость регистрации составляет 150 юаней."),
            ("活动预计接待0.36万人。", "Ожидается, что мероприятие примет 3,6 тысячи человек.", "Ожидается, что мероприятие примет 3,6 тысячи человек."),
            ("该区现有0.062万人。", "В этом районе проживает 0,062 миллиона человек.", "В этом районе проживает 620 человек."),
            ("公司收到了0.031万件订单。", "Компания получила 0,031 миллиона заказов.", "Компания получила 0,031 миллиона заказов."),
            ("系统新增0.084万条记录。", "В системе появилось 0,084 миллиона новых записей.", "В системе появилось 0,084 миллиона новых записей."),
            ("计划投入0.035亿元。", "Планируется вложить 0,035 миллиарда юаней.", "Планируется вложить 3 500 000 юаней."),
            ("维修费用预计0.0012亿元。", "Расходы на ремонт оцениваются в 0,0012 миллиарда юаней.", "Расходы на ремонт оцениваются в 120 000 юаней."),
            ("剩余库存为0.017万件。", "Остатки запасов составляют 0,017 тыс. единиц.", "Остатки запасов составляют 170 единиц."),
            ("预算约为0.14亿元。", "Бюджет составляет примерно 0,14 миллиарда юаней.", "Бюджет составляет примерно 14 000 000 юаней."),
            ("去年的利润为3.2亿元。", "В прошлом году прибыль составила 320 миллионов юаней.", "В прошлом году прибыль составила 320 миллионов юаней."),
            ("仓库里有2.6万件商品。", "На складе находится 26 тысяч товаров.", "На складе находится 26 тысяч товаров."),
            ("价格为0.42元。", "Цена составляет 0,42 юаня.", "Цена составляет 0,42 юаня."),
            ("居民人数为4200人。", "Население составляет 4200 человек.", "Население составляет 4200 человек."),
            ("库存为0.42万件，另外50件待检。", "Запасы составляют 0,42 тыс. единиц, ещё 50 единиц требуют проверки.", "Запасы составляют 0,42 тыс. единиц, ещё 50 единиц требуют проверки."),
            ("2026年收入为0.42万元。", "Доход в 2026 году составит 0,42 миллиона юаней.", "Доход в 2026 году составит 0,42 миллиона юаней."),
            ("净亏损为负0.42万元。", "Чистый убыток составил отрицательный 0,42 тысячи юаней.", "Чистый убыток составил отрицательный 0,42 тысячи юаней."),
            ("订单价格为0.0001万元。", "Цена заказа составляет 0,0001 миллиона юаней.", "Цена заказа составляет 0,0001 миллиона юаней."),
            ("人数约为0.0003万人。", "Число людей составляет примерно 0,0003 миллиона.", "Число людей составляет примерно 0,0003 миллиона."),
            ("公路全长为0.42万公里。", "Общая длина дороги составляет 0,42 тысячи километров.", "Общая длина дороги составляет 0,42 тысячи километров."),
            ("库存为0.0123万件。", "Запасы составляют 0,0123 тыс. единиц.", "Запасы составляют 0,0123 тыс. единиц."),
            ("总金额为0.12亿元，其中税款为3万元。", "Общая сумма составляет 0,12 миллиарда юаней, из которых налоги — 30 тысяч юаней.", "Общая сумма составляет 0,12 миллиарда юаней, из которых налоги — 30 тысяч юаней."),
            ("增长率为0.42%。", "Темпы роста составили 0,42%.", "Темпы роста составили 0,42%."),
            ("请在下午4点20分抵达。", "Пожалуйста, прибыйте в 16:20.", "Пожалуйста, прибыйте в 16:20."),
            ("预算0.42万元。", "Бюджет 0,43 тысячи юаней.", "Бюджет 0,43 тысячи юаней."),
            ("预算0.42万元。", "Бюджет 0,42 тысячи долларов.", "Бюджет 0,42 тысячи долларов."),
            ("预算0.42万元。", "Бюджет минус 0,42 тысячи юаней.", "Бюджет минус 0,42 тысячи юаней."),
            ("预算0.42万元。", "Бюджет -0,42 тысячи юаней.", "Бюджет -0,42 тысячи юаней."),
            ("预算0.42万元，办理业务。", "Бюджет 0,42 тысячи юаней.", "Бюджет 0,42 тысячи юаней."),
            ("预算0.42万元。另有一件。", "Бюджет 0,42 тысячи юаней.", "Бюджет 0,42 тысячи юаней."),
            ("预算为一笔0.42万元。", "Бюджет 0,42 тысячи юаней.", "Бюджет 0,42 тысячи юаней."),
            ("预算0.42万元。", "Бюджет 0,42 тысячи юаней и 50 рублей.", "Бюджет 0,42 тысячи юаней и 50 рублей."),
            ("预算0.42万元。", "Бюджет 0,42 тысячи юаней.\n", "Бюджет 0,42 тысячи юаней.\n"),
            ("预算0.0001万元。", "Бюджет 0,0001 миллиона юаней.", "Бюджет 0,0001 миллиона юаней."),
            ("库存0.0123万件。", "Осталось 0,0123 тыс. единиц.", "Осталось 0,0123 тыс. единиц."),
            ("这笔钱是0.42万人民币。", "Выручка 0,42 тысячи человек.", "Выручка 0,42 тысячи человек."),
        ]
        for (original, answer, expected) in pairs {
            let actual = VoxChineseScale.restore(answer, original: original, source: .chinese, target: .russian)
            XCTAssertEqual(actual, expected, original)
            XCTAssertEqual(VoxChineseScale.restore(actual, original: original, source: .chinese, target: .russian), actual)
        }
        let source = "预算0.42万元。", answer = "Бюджет 0,42 тысячи юаней."
        XCTAssertEqual(VoxChineseScale.restore(answer, original: source, source: .chinese, target: .russian, completeInput: false), answer)
        XCTAssertEqual(VoxChineseScale.restore(answer, original: source, source: .chinese, target: .english), answer)
    }

    func testSpokenRussianClockIsNotADecimalDuration() {
        let text = "Через 20 или 30 дней в 18 часов 35 минут."
        check(text, "ในอีก 20 หรือ 30 วัน เวลา 18:35 น.", .russian, .thai)
        for bad in ["18.35 นาที", "18:53 น.", "18 น.", ""] {
            check(text, "ในอีก 20 หรือ 30 วัน เวลา " + bad, .russian, .thai, .figures)
        }
        check(text, "ในอีก 20 หรือ 31 วัน เวลา 18:35 น.", .russian, .thai, .figures)
        check("В 18 часов пять минут", "เวลา 18:05 น.", .russian, .thai)
        check("В 18 часов пять минут", "เวลา 18:50 น.", .russian, .thai, .figures)
        check("Через 5 часов 10 минут", "เวลา 05:10 น.", .russian, .thai, .figures)
    }

    func testUnambiguousThreePlaceDecimals() {
        let pairs = [
            ("The weight is 1234.567 kg.", "Вес 1234,567 кг.", "Вес 1 234 567 кг."),
            ("The weight is 1,234.567 kg.", "Вес 1 234,567 кг.", "Вес 1 234 567 кг."),
            ("The change is -0.125 kg.", "Изменение -0,125 кг.", "Изменение -125 кг."),
            ("The change is +0.125 kg.", "Изменение +0,125 кг.", "Изменение +125 кг."),
            ("The weight is 1,234,567 kg.", "Вес 1 234 567 кг.", "Вес 1 234,567 кг."),
            ("The weight is 15,200.50 kg.", "Вес 15 200,50 кг.", "Вес 15 200,05 кг.")
        ]
        for (en, ru, wrong) in pairs {
            check(en, ru, .english, .russian)
            check(ru, en, .russian, .english)
            check(en, wrong, .english, .russian, .figures)
            check(wrong, en, .russian, .english, .figures)
        }
        // Keep the existing ambiguous/grouped convention where there is
        // only a single separator and a valid short leading group.
        check("The weight is 1,234 kg.", "Вес 1 234 кг.", .english, .russian)
        check("Вес 1 234 кг.", "The weight is 1,234 kg.", .russian, .english)
    }

    func testArabicAndPersianDigitFormatting() {
        let pairs: [(String, String, String, SpeechLanguage)] = [
            ("أحتاج إلى ٣ تذاكر.", "I need 3 tickets.", "I need 8 tickets.", .arabic),
            ("يبدأ الاجتماع الساعة ١٤:٣٠.", "The meeting starts at 14:30.", "The meeting starts at 14:50.", .arabic),
            ("سعر التذكرة ١٢٫٥٠ EUR.", "The ticket costs 12.50 EUR.", "The ticket costs 1250 EUR.", .arabic),
            ("وزن الحقيبة ٢٣ كغ.", "The bag weighs 23 kg.", "The bag weighs 32 kg.", .arabic),
            ("تبلغ المسافة ١٬٢٣٤ كم.", "The distance is 1,234 km.", "The distance is 134 km.", .arabic),
            ("رقم الغرفة ٢٠٥.", "The room number is 205.", "The room number is 250.", .arabic),
            ("من ۴ بلیت می‌خواهم.", "I want 4 tickets.", "I want 7 tickets.", .lang_fa),
            ("قطار ساعت ۰۹:۱۵ حرکت می‌کند.", "The train departs at 09:15.", "The train departs at 09:50.", .lang_fa),
            ("قیمت ۲۵٫۷۵ EUR است.", "The price is 25.75 EUR.", "The price is 2575 EUR.", .lang_fa),
            ("وزن بسته ۱٬۲۵۰ گرم است.", "The package weighs 1,250 grams.", "The package weighs 125 grams.", .lang_fa),
        ]
        for (native, en, wrong, language) in pairs {
            check(native, en, language, .english)
            check(en, native, .english, language)
            check(native, wrong, language, .english, .figures)
            check(wrong, native, .english, language, .figures)
        }
        // The native decimal separator is explicit, unlike the ambiguous ASCII comma.
        check("\u{0661}\u{066B}\u{0662}\u{0663}\u{0664} kg", "1.2340 kg", .arabic, .english)
        check("\u{0661}\u{066B}\u{0662}\u{0663}\u{0664} kg", "1234 kg", .arabic, .english, .figures)
        check("\u{0661}\u{066C}\u{0662}\u{0663}\u{0664}\u{066B}\u{0665}\u{0666}\u{0667} kg", "1,234.567 kg", .arabic, .english)
    }

    func testNativeSeparatorsDoNotGuessMalformedNumbers() {
        check("\u{0661}\u{066c}\u{0662}\u{0663} kg", "123 kg", .arabic, .english, .figures)
        check("\u{06f1}\u{066b}\u{06f2}\u{066b}\u{06f3} kg", "1.23 kg", .lang_fa, .english, .figures)
        check("\u{06f1}\u{066c}\u{06f2}\u{06f3}\u{06f4}.56 kg", "1234.56 kg", .lang_fa, .english, .figures)
        check("\u{0661}2\u{0663} kg", "123 kg", .arabic, .english)
        check("\u{06f0}\u{066b}\u{06f1}\u{06f2}\u{06f5} kg", "0.125 kg", .lang_fa, .english)
    }

    @MainActor func testResponsiveReviewMatchesSynchronousReview() async throws {
        let cases = [
            ("Room 205.", "Room 250."),
            (String(repeating: "Room 205 costs 12.50 EUR. ", count: 300),
             String(repeating: "Room 205 costs 12.50 EUR. ", count: 300)),
            (String(repeating: "Room 205 costs 12.50 EUR. ", count: 300),
             String(repeating: "Room 205 costs 1250 EUR. ", count: 300))
        ]
        for (original, translation) in cases {
            let expected = VoxReview.check(original, translation: translation, source: .english, target: .russian)
            let actual = try await VoxReview.checkResponsive(original, translation: translation, source: .english, target: .russian)
            XCTAssertEqual(actual, expected)
        }
    }

    @MainActor func testCancelledResponsiveReviewDoesNotReturnFindings() async {
        let text = String(repeating: "Room 205 costs 12.50 EUR. ", count: 2000)
        var started = false
        let task = Task { @MainActor in
            started = true
            return try await VoxReview.checkResponsive(text, translation: text, source: .english, target: .russian)
        }
        while !started { await Task.yield() }
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancelled review returned findings") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
    }

    func testTimeOfDay() {
        check("Встречаемся в 19:45.", "Meet me at 7:45 pm.", .russian, .english)
        check("Начало в 08:15.", "It starts at 8:15 p.m.", .russian, .english, .figures)
        check("Check out at 12:00 AM.", "Выселение в 00:00.", .english, .russian)
        check("Pickup at 12:00 pm.", "Заезд в 12:00.", .english, .russian)
        check("Coffee at 6:20 pm.", "Кофе в 6:20.", .english, .russian, .figures)
        check("The boat departs at 08:25.", "Катер уходит в 08:35.", .english, .russian, .figures)
    }

    func testCurrencies() {
        check("Плачу 50 евро.", "I pay 50 USD.", .russian, .english, .figures)
        check("The fare is USD 47.", "Цена 47 долларов.", .english, .russian)
        check("The fare is €38.", "Стоимость 38 рублей.", .english, .russian, .figures)
        check("Сдача 50 000 донгов.", "Tiền thừa 50.000 đồng.", .russian, .lang_vi)
        check("Giá 650.000 VND.", "Цена 650 000 рублей.", .lang_vi, .russian, .figures)
        check("Ужин стоит 32,50 евро.", "Dinner costs EUR 32.50.", .russian, .english)
        check("The total is $129.00.", "Итого 129 долларов.", .english, .russian)
        check("Такси стоит 1750 ₽.", "The taxi is 1,750 USD.", .russian, .english, .figures)
    }

    func testExplicitCurrencyAmountAssociations() {
        check("I paid $12 and €30.", "Я заплатил 30 евро и 12 долларов.", .english, .russian)
        check("I paid $12 and €30.", "Я заплатил 30 долларов и 12 евро.", .english, .russian, .figures)
        check("Я заплатил 12 долларов и 30 евро.", "I paid €12 and $30.", .russian, .english, .figures)
        check("19,50 евро и 25,75 доллара", "USD 25.75 and EUR 19.50", .russian, .english)
        check("19,50 евро и 25,75 доллара", "USD 19.50 and EUR 25.75", .russian, .english, .figures)
        check("1,200.50 dollars and 300 euros", "300 евро и 1 200,50 долларов", .english, .russian)
        check("1,200.50 dollars and 300 euros", "300 долларов и 1 200,50 евро", .english, .russian, .figures)
        check("30 dollars and 30 euros", "30 евро и 30 долларов", .english, .russian)
        // Do not infer which amount an ambiguous standalone marker belongs to.
        check("10 USD 20 EUR", "20 евро и 10 долларов", .english, .russian)
        check("A ticket costs 120000 dong, lunch costs 5 dollars.", "Билет стоит 120 000 донгов, обед стоит 5 долларов.", .english, .russian)
        check("Билет стоит 120000 донгов, обед стоит 5 долларов.", "A ticket costs 120,000 dong, lunch costs 5 dollars.", .russian, .english)
        check("Билет стоит 120000 донгов, обед стоит 5 долларов.", "A ticket costs 120,000 dollars, lunch costs 5 dong.", .russian, .english, .figures)
    }

    func testExplicitWholeHoursWithoutMinutes() {
        check("The restaurant closes at 9 p.m.", "Ресторан закрывается в 21:00.", .english, .russian)
        check("The restaurant closes at 9 p.m.", "Ресторан закрывается в 09:00.", .english, .russian, .figures)
        check("The meeting begins at 8 AM.", "Встреча начинается в 8 утра.", .english, .russian)
        check("The meeting begins at 8 AM.", "Встреча начинается в 8 вечера.", .english, .russian, .figures)
        check("В восемь вечера.", "At eight o'clock in the evening.", .russian, .english)
        check("В восемь вечера.", "At eight in the morning.", .russian, .english, .figures)
        check("At 12 noon.", "В 12 часов дня.", .english, .russian)
        check("At 12 midnight.", "В 12 часов ночи.", .english, .russian)
        check("Wait five hours.", "Ждите пять часов.", .english, .russian)
        check("I need 5 hours before the meeting.", "Мне нужно 5 часов до встречи.", .english, .russian)
    }

    func testCanonicalSpelledAmountsReviewOnly() {
        check("I paid twenty dollars.", "Я заплатил 20 долларов.", .english, .russian)
        check("Я заплатил двадцать долларов.", "I paid 25 dollars.", .russian, .english, .figures)
        check("The hotel costs three hundred and twenty dollars.", "Отель стоит 320 долларов.", .english, .russian)
        check("Я заплатил двести пятьдесят евро.", "I paid 250 euros.", .russian, .english)
        check("I need 2 kilograms of rice.", "Мне нужно два килограмма риса.", .english, .russian)
        check("Buy 15 tickets.", "Купите четырнадцать билетов.", .english, .russian, .figures)
        check("I paid fifty euros.", "Я заплатил пятьдесят евро.", .english, .russian)
        check("I paid fifty euros.", "Я заплатил шестьдесят евро.", .english, .russian, .figures)
        check("I paid twelve dollars and twenty euros.", "Я заплатил 20 долларов и 12 евро.", .english, .russian, .figures)
        for ambiguous in ["one two dollars", "one and two dollars", "negative twenty euros", "half a dollar"] {
            XCTAssertEqual(VoxSpokenAmount.review(ambiguous, language:.english, partner:.russian), ambiguous)
        }
        XCTAssertEqual(VoxSpokenAmount.review("пятый дом", language:.russian, partner:.english), "пятый дом")
        XCTAssertEqual(VoxSpokenAmount.review("twenty dollars", language:.english, partner:.lang_vi), "twenty dollars")
        // Independent reference controls: don't introduce one-sided warnings for
        // feminine/inflected cardinals, indefinite hundreds or compound adjectives.
        check("Let's order two bottles.", "Давайте закажем две бутылки.", .english, .russian)
        check("I spent a hundred dollars.", "Я потратил сто долларов.", .english, .russian)
        check("Is three hundred dollars not enough?", "Трёхсот долларов недостаточно?", .english, .russian)
        check("Do you have ten euro bills?", "У тебя есть десятиевровые банкноты?", .english, .russian)

    }

    func testCanonicalCountNounsAndOmittedOneThousand() {
        let cases = [
            ("На складе тысяча двадцать три коробки.", "There are 1,023 boxes in the warehouse.", "There are 1,230 boxes in the warehouse."),
            ("В отчёте указано сто пятьдесят шесть заявок.", "The report lists 156 applications.", "The report lists 165 applications."),
            ("Команда получила две тысячи пятнадцать баллов.", "The team scored 2,015 points.", "The team scored 2,150 points."),
            ("За неделю пришло пять тысяч заявок.", "5,000 applications arrived this week.", "500 applications arrived this week."),
            ("В партии тысяча коробок.", "There are 1,000 boxes in the batch.", "There are 100 boxes in the batch."),
            ("Участник получил двести семьдесят один балл.", "The participant scored 271 points.", "The participant scored 217 points.")
        ]
        for (ru, correct, wrong) in cases {
            check(ru, correct, .russian, .english)
            check(correct, ru, .english, .russian)
            check(ru, wrong, .russian, .english, .figures)
            check(wrong, ru, .english, .russian, .figures)
        }
        check("The report lists one hundred and fifty-six applications.", "В отчете перечислено 156 заявок.", .english, .russian)
        check("The report lists one hundred and fifty-six applications.", "В отчете перечислено 165 заявок.", .english, .russian, .figures)
        for ambiguous in ["one two boxes", "one and two applications", "half a point", "negative twenty points"] {
            XCTAssertEqual(VoxSpokenAmount.review(ambiguous, language: .english, partner: .russian), ambiguous)
        }
        for ambiguous in ["тысяча тысяча коробок", "один тысяча коробок", "полторы тысячи коробок", "минус сто заявок"] {
            XCTAssertEqual(VoxSpokenAmount.review(ambiguous, language: .russian, partner: .english), ambiguous)
        }
        XCTAssertEqual(VoxSpokenAmount.review("тысяча двадцать три коробки", language: .russian, partner: .lang_vi), "тысяча двадцать три коробки")
    }

    func testEquivalentLimitsAndInsufficiencyPreserveOtherNegations() {
        check("Come at six at the latest.", "Приходите не позднее шести.", .english, .russian)
        check("Не раньше 09:00.", "At 9:00 at the earliest.", .russian, .english)
        check("Write at least 250 words.", "Напишите не менее 250 слов.", .english, .russian)
        check("Tom is at most 13 years old.", "Тому не более 13 лет.", .english, .russian)
        check("No less than 5 minutes.", "Как минимум 5 минут.", .english, .russian)
        check("No less than 5 minutes.", "Не более 5 минут.", .english, .russian, .negation)
        check("No earlier than 9:00.", "Не позднее 9:00.", .english, .russian, .negation)
        check("Do not enter before 9:00 at the earliest.", "Входите не ранее 9:00.", .english, .russian, .negation)
        check("I don't know, at least 3 years.", "Я не знаю, не меньше 3 лет.", .english, .russian)
        check("I don't know, at least 3 years.", "Я знаю, не меньше 3 лет.", .english, .russian, .negation)
        check("There is not enough bread.", "Хлеба недостаточно.", .english, .russian)
        check("Воды недостаточно.", "There isn't enough water.", .russian, .english)
        check("There is insufficient light.", "Света недостаточно.", .english, .russian)
        check("There is insufficient light.", "Света достаточно.", .english, .russian, .negation)
        check("Света недостаточно.", "There is enough light.", .russian, .english, .negation)
        check("Не хватает денег.", "There is a lack of money.", .russian, .english)
        check("I don't know why there's insufficient fuel.", "Я знаю, почему недостаточно топлива.", .english, .russian, .negation)
        check("I don't know why there's insufficient fuel.", "Я не знаю, почему недостаточно топлива.", .english, .russian)
        check("Life is the art of drawing sufficient conclusions from inadequate assumptions.", "Жизнь — это искусство делать достаточные выводы из недостаточных предпосылок.", .english, .russian)
        check("Достаточные выводы из недостаточных предпосылок.", "Sufficient conclusions from inadequate assumptions.", .russian, .english)
        check("Не хватает воды.", "There is inadequate water.", .russian, .english)
        check("Недостаточно света.", "There is enough light.", .russian, .english, .negation)
        check("Мне надо быть дома не позднее половины третьего.", "I need to be home by 2:30 at the latest.", .russian, .english)
        check("Мне надо быть дома не позднее половины третьего.", "I need to be home by 3:30 at the latest.", .russian, .english, .figures)
    }

    func testAddresses() {
        check("Go to gate A 17.", "Идите к выходу Б17.", .english, .russian, .address)
        check("Мой номер А 15.", "My room is A15.", .russian, .english)
        check("Терминал B-06.", "Terminal B-07.", .russian, .english, .figures)
        check("Дом 24Б.", "Building 24B.", .russian, .english)
        check("Meet me at 8 in room 301.", "Встречаемся в 8 в комнате 301.", .english, .russian)
        check("Bus No. 8 via exit D3.", "Автобус № 8 через выход D7.", .english, .russian, .figures)
    }

    func testNegationAndPoliteQuestions() {
        check("Без сахара.", "Thêm đường.", .russian, .lang_vi, .negation)
        check("Đừng đi vào.", "Входите.", .lang_vi, .russian, .negation)
        check("Có xe buýt không ạ?", "Есть автобус?", .lang_vi, .russian)
        check("Không cần đổi tiền.", "Можно обменять деньги.", .lang_vi, .russian, .negation)
        check("Ни в коем случае не открывайте дверь.", "Please open the door.", .russian, .english, .negation)
        check("I’ve never been here.", "Я никогда здесь не был.", .english, .russian)
        check("Не надо платить.", "Không cần trả tiền.", .russian, .lang_vi)
        check("Phòng có ban công không?", "В номере есть балкон?", .lang_vi, .russian)
    }

    func testPoliteModalRequestDoesNotHideSubstantiveNegation() {
        let polite = "Не могли бы Вы, пожалуйста, открыть дверь?"
        let en = "Could you please open the door?"
        check(polite, en, .russian, .english)
        check(en, polite, .english, .russian)
        let negative = "Не могли бы вы не открывать дверь?"
        let enNegative = "Could you not open the door?"
        check(negative, enNegative, .russian, .english)
        check(enNegative, negative, .english, .russian)
        check(negative, en, .russian, .english, .negation)
        check(enNegative, polite, .english, .russian, .negation)
        check(polite, enNegative, .russian, .english, .negation)
        check(en, negative, .english, .russian, .negation)
        // Do not generalize to other modals, statements, multiple questions or languages.
        check(polite, "Can you please open the door?", .russian, .english, .negation)
        check("Не могли бы вы открыть дверь", "Could you open the door", .russian, .english, .negation)
        check("Не могли бы вы открыть дверь? Я не готов.", "Could you open the door? I am ready.", .russian, .english, .negation)
        check("Не могли бы вы дать 20 евро?", "Could you give me 30 euros?", .russian, .english, .figures)
    }

    func testPoliteModalSubjectOrderAndInformalGender() {
        for russian in ["Вы не могли бы открыть дверь?", "Не мог бы ты открыть дверь?",
                        "Не могла бы ты открыть дверь?", "Ты не мог бы открыть дверь?",
                        "Ты не могла бы открыть дверь?"] {
            check(russian, "Could you open the door?", .russian, .english)
            check("Could you open the door?", russian, .english, .russian)
        }
        check("Вы не могли бы не открывать дверь?", "Could you open the door?", .russian, .english, .negation)
        check("Ты не могла бы открыть дверь?", "Could you not open the door?", .russian, .english, .negation)
        check("Could you not open the door?", "Не мог бы ты открыть дверь?", .english, .russian, .negation)
        check("Ты не мог прийти вчера?", "Could you come yesterday?", .russian, .english, .negation)
        check("Вы не могли бы открыть дверь?", "Can you open the door?", .russian, .english, .negation)
    }

    func testUnitsAndAmounts() {
        check("My bag weighs 12 kg.", "Моя сумка весит 12 г.", .english, .russian, .figures)
        check("2 кг манго.", "2 kg of mango.", .russian, .english)
        check("The station is 250 m away.", "До вокзала 250 км.", .english, .russian, .figures)
        check("До пляжа 3 км.", "Cách biển 3 km.", .russian, .lang_vi)
        check("Сдача 100 рублей, залог 100 рублей.", "Change 100 rubles.", .russian, .english, .figures)
        check("Take bus 12 to stop 30.", "Автобус 12 до остановки 30.", .english, .russian)
        check("Вода стоит 0,50 евро.", "Water is €0.50.", .russian, .english)
        check("Giá 20.000 đồng.", "Цена 20 000 донгов.", .lang_vi, .russian)
    }

    func testMultipleMarkersAndAmbiguities() {
        check("First stop 12:20 a.m., last stop 7:55 P.M.", "Первая остановка в 00:20, последняя в 19:55.", .english, .russian)
        check("Терминал А 35. Выход B2.", "Terminal A35. Gate B2.", .russian, .english)
        check("Дом 24Б, сектор B8.", "House 24В, sector B8.", .russian, .english, .address)
        check("Идёт ли здесь автобус?", "Có xe buýt không ạ?", .russian, .lang_vi)
        check("Không đi. Có xe khác không ạ?", "Идите. Есть другая машина?", .lang_vi, .russian, .negation)
        check("В 5 часов нас будет 10.", "At 5 there will be 10 of us.", .russian, .english)
        check("Ещё 2 500 м.", "Another 2,500 m.", .russian, .english)
        check("Дайте 100 мл воды.", "Give me 100 l of water.", .russian, .english, .figures)
        check("Тут 3 кг и 8 г.", "Here are 3 g and 8 kg.", .russian, .english, .figures)
        check("Tôi đã trả bằng đồng, giá tính bằng đồng.", "Я заплатил в донгах, цена в донгах.", .lang_vi, .russian)
        check("За билет пятьдесят тысяч донгов, не десять тысяч.", "Vé năm mươi nghìn đồng, không phải mười nghìn đồng.", .russian, .lang_vi)
        check("На 14:30, дом 21A.", "At 2:30 p.m., house 21A.", .russian, .english)
    }
    func testExplicitISOAssociationWithoutGuessingSharedSymbols() {
        check("First 42 CAD, second 67 AUD.", "Первый 42 AUD, второй 67 CAD.", .english, .russian, .figures)
        check("First 42 CAD, second 67 AUD.", "Второй 67 AUD, первый 42 CAD.", .english, .russian)
        check("Prices 17.50 EUR and 28.75 CHF.", "Цены 17,50 CHF и 28,75 EUR.", .english, .russian, .figures)
        check("Prices 17.50 EUR and 28.75 CHF.", "Цены 28,75 CHF и 17,50 EUR.", .english, .russian)
        check("The account has 205 CHF and 730 JPY.", "На счёте 205 JPY и 730 CHF.", .english, .russian, .figures)
        check("It costs $47; the Canadian price is 62 CAD.", "Это стоит $47; канадская цена 62 CAD.", .english, .russian)
        check("Advance payment is USD 35–45; the remaining amount is CAD 70.", "Предоплата 35–45 USD, остаток 70 CAD.", .english, .russian)
        check("The taxi costs 33 CAD and the train costs 48 USD.", "Такси стоит 33 канадских доллара, поезд 48 долларов США.", .english, .russian)
    }

}
