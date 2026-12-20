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
}
