import XCTest
@testable import OfflineCore

final class EnglishSpeechTextTests: XCTestCase {
    func testSpacedAmountsAndClockSuffixesStayOnTheOriginalVoice() {
        for space in [" ", "  ", "\t", "\u{00A0}", "\u{2009}", "\u{202F}"] {
            for sentence in [
                "Pay $1\(space)200 dollars.",
                "Pay USD 1\(space)200 dollars and 50 cents.",
                "Pay $1\(space)200 cents.",
                "Meet at 7:05\(space)PM.",
                "Meet at 7:05\(space)a.m",
                "Meet at 7:05\(space)p.\(space)m.",
                "Meet at 7:05\(space)pm, not at 8:00."
            ] {
                XCTAssertNil(EnglishSpeechText.prepareForPocket(sentence), sentence)
            }
        }
        XCTAssertNil(EnglishSpeechText.prepareForPocket("Pay –$10."))
        XCTAssertNil(EnglishSpeechText.prepareForPocket("Pay — 20 dollars."))
        XCTAssertEqual(EnglishSpeechText.prepareForPocket("Meet at 7:05 promptly."), "Meet at seven oh five promptly.")
        XCTAssertEqual(EnglishSpeechText.prepareForPocket("Meet at 7:05 and pay $12."), "Meet at seven oh five and pay twelve dollars.")
    }

    func testSupportedFormsPreserveMeaning() {
        let cases: [(String,String)] = [
            ("The train leaves at 18:45, not at 18:15.", "The train leaves at eighteen forty-five, not at eighteen fifteen."),
            ("The total is 183 dollars and 50 cents. Do not round the amount.", "The total is one hundred eighty-three dollars and fifty cents. Do not round the amount."),
            ("The meeting is on December 15, 2026.", "The meeting is on December fifteenth, twenty twenty-six."),
            ("Do not pay $183.50. Pay $18.45.", "Do not pay one hundred eighty-three dollars and fifty cents. Pay eighteen dollars and forty-five cents."),
            ("Pay USD 1.01.", "Pay one US dollar and one cent."),
            ("It costs $0.05.", "It costs zero dollars and five cents."),
            ("At 07:05, meet at 08:10.", "At seven oh five, meet at eight ten."),
            ("Meet at 19:00.", "Meet at nineteen hundred."),
            ("February 29, 2028 is valid.", "February twenty-ninth, twenty twenty-eight is valid."),
            ("January 31, 2001.", "January thirty-first, two thousand one."),
            ("The limit is 999999 dollars.", "The limit is nine hundred ninety-nine thousand nine hundred ninety-nine dollars."),
            ("Hello! Do not open the valve.", "Hello! Do not open the valve."),
            ("Don't disconnect the drive.", "Don't disconnect the drive.")
        ]
        for (original, expected) in cases {
            XCTAssertEqual(EnglishSpeechText.prepareForPocket(original), expected, original)
        }
    }

    func testRedundantDollarLabelsAreSpokenOnceBeforeCents() {
        let cases = [
            ("Pay $18.45 USD.", "Pay eighteen US dollars and forty-five cents."),
            ("Pay USD $1.00.", "Pay one US dollar."),
            ("Pay USD 10 dollars.", "Pay ten US dollars."),
            ("The total is $42.18 dollars.", "The total is forty-two dollars and eighteen cents."),
            ("Pay $1.01\u{00a0}US dollars and $2.", "Pay one US dollar and one cent and two dollars."),
            ("Pay $1.00 and USD 2.01.", "Pay one dollar and two US dollars and one cent.")
        ]
        for (original, expected) in cases {
            XCTAssertEqual(EnglishSpeechText.prepareForPocket(original), expected, original)
        }
        XCTAssertNil(EnglishSpeechText.prepareForPocket("Pay $42.18 USD to account 0042."))
        XCTAssertNil(EnglishSpeechText.prepareForPocket("Pay $12.30 CAD."))
        for space in [" ", "\u{00a0}", "\u{202f}"] {
            XCTAssertNil(EnglishSpeechText.prepareForPocket("Pay $1" + space + "250 dollars."))
            XCTAssertNil(EnglishSpeechText.prepareForPocket("Pay USD 1" + space + "250 dollars."))
        }
    }

    func testAmbiguityAndIdentifiersUseUnchangedFallback() {
        let cases = [
            "", "Invoice 004219.", "Serial MX-42B.", "The voltage is 12.5 V.",
            "Do not open valve B. Keep valve A closed.", "Keep A closed.",
            "Open valve b.", "Use terminal i.", "A report is ready.",
            "Date 12/15/2026.", "Date 2026-12-15.", "February 29, 2026.",
            "December 32, 2026.", "December 15, 1999.", "December 015, 2026.",
            "Pay -$10.50.", "Pay +$10.50.", "Pay $1,200.00.", "Pay $10.5.",
            "Pay CAD$10.50.", "Pay CAD $10.50.", "Pay EUR 18.45.", "Pay $183.50 and account 0492.",
            "Meet at 25:00.", "Meet at 18:60.", "Meet at 18:45 pm.", "Meet at 00:00.",
            "Meet at 7:05 p.m.", "Meet at 7:05 pm.", "Meet at 8:10 am.",
            "Pay + $10.50.", "Pay - $10.50.", "Pay $10.50 EUR.",
            "Pay $10.50 plus 5%.", "Meet at 18:45:01.", "Meet at 18:45-19:15.", "Meet at 18:45+02:00.",
            "Timestamp 1845.", "https://example.com/at 18:45",
            "Code: \u{60}at 18:45\u{60}.", "Say \"at 18:45\" verbatim.",
            "'at 18:45' is the literal value.", "Contact name@example.com.",
            "The meeting is on December 15, 2026.\nAccount 0492.",
            "Call 123-456-7890.", "\u{0426}\u{0435}\u{043D}\u{0430} 18 dollars.", "It costs \u{FF11}\u{FF18} dollars.",
            "Use " + String(repeating: "a", count: 4100)
        ]
        for original in cases {
            XCTAssertNil(EnglishSpeechText.prepareForPocket(original), original)
        }
    }
}
