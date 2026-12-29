import XCTest
@testable import OfflineCore
final class SpeechSilenceLimiterTests: XCTestCase {
    @MainActor func testFittingWordsUseTheFullBudgetBeforeSplitting() async throws {
        for (prefix, token, suffix) in [
            ("  ", String(repeating: "9", count: 90), " today."),
            ("I ", String(repeating: "a", count: 86), " next week."),
            (" ", "https://example.net/path?x=1&y=", " today.")
        ] {
            for bySentence in [false, true] {
                let backend = SentenceSpeechRecorder()
                let producer = try SpeechPreparation(text: prefix + token + suffix, speech: backend, startWithSentence: bySentence)
                while try await producer.next() != nil {}
                let spoken = await backend.texts
                XCTAssertTrue(try XCTUnwrap(spoken.first).contains(token))
                XCTAssertTrue(spoken.allSatisfy { !$0.isEmpty })
                XCTAssertEqual(spoken.joined(separator: " "), (prefix + token + suffix).trimmingCharacters(in: .whitespaces))
            }
        }
    }

    @MainActor func testSpeechKeepsGroupedAmountsAcrossBothWordBoundarySearches() async throws {
        for separator in ["\u{202F}", "\u{00A0}", "\u{2009}"] {
            let amount = "$12\(separator)345.67"
            // The second case has no safe space in the preferred window.
            for (prefix, token) in [
                (String(repeating: "word ", count: 17), amount),
                ("Balance ", "$" + String(repeating: "123" + separator, count: 20) + "456.78")
            ] {
                let text = prefix + token + " " + String(repeating: "word ", count: 15)
                for bySentence in [false, true] {
                    let backend = SentenceSpeechRecorder()
                    let producer = try SpeechPreparation(text: text, speech: backend, startWithSentence: bySentence)
                    while try await producer.next() != nil {}
                    let spoken = await backend.texts
                    XCTAssertTrue(spoken.contains { $0.contains(token) }, token)
                    XCTAssertEqual(spoken.joined(separator: " "), text.trimmingCharacters(in: .whitespaces))
                    XCTAssertLessThanOrEqual(try XCTUnwrap(spoken.first).count, 90)
                }
            }
        }
    }

    @MainActor func testSpeechKeepsCurrencyLabelsAndClockSuffixes() async throws {
        for (count, expression) in [
            (17, "$12 dollars"), (17, "$12 USD"), (16, "$12 US dollars"),
            (16, "at 10:30 PM"), (16, "at 10:30\u{00A0}a.m.")
        ] {
            let text = String(repeating: "word ", count: count) + expression + " " + String(repeating: "word ", count: 14)
            for bySentence in [false, true] {
                let backend = SentenceSpeechRecorder()
                let producer = try SpeechPreparation(text: text, speech: backend, startWithSentence: bySentence)
                while try await producer.next() != nil {}
                let spoken = await backend.texts
                XCTAssertTrue(spoken.contains { $0.contains(expression) }, expression)
                XCTAssertEqual(spoken.joined(separator: " "), text.trimmingCharacters(in: .whitespaces))
                XCTAssertLessThanOrEqual(try XCTUnwrap(spoken.first).count, 90)
            }
        }
    }

    @MainActor func testLongSpeechDoesNotCutAtHostnameOrTitleDots() async throws {
        for (text, intact) in [
            ("Please ask our support department at https://example.com/support/today before moving forward with your reservation.", "https://example.com/support/today"),
            ("Your appointment with our local specialist Dr. Smith is already scheduled for tomorrow evening at the clinic.", "Dr. Smith"),
            ("Пожалуйста, не меняйте адрес www.kat.example.com в этой заявке до следующего платежа за проживание в отеле.", "www.kat.example.com")
        ] {
            let backend = SentenceSpeechRecorder()
            let producer = try SpeechPreparation(text: text, speech: backend)
            var spoken: [String] = []
            while let part = try await producer.next() { spoken.append(part.text) }
            XCTAssertTrue(spoken.contains { $0.contains(intact) }, intact)
            XCTAssertEqual(spoken.joined(separator: " "), text)
            XCTAssertLessThanOrEqual(try XCTUnwrap(spoken.first).count, 90)
        }
    }

    @MainActor func testSpeechTailAndBackendRetriesStayInOrder() async throws {
        let token = "換乘車站🚆と料金123.45円を確認してください。"
        let text = String(repeating: token, count: 40) + "完了。"
        for limit in [180, 43] {
            let backend = SentenceSpeechRecorder(limit: limit)
            let producer = try SpeechPreparation(text: text, speech: backend)
            var spoken: [String] = []
            while let part = try await producer.next() { spoken.append(part.text) }
            let accepted = await backend.texts
            XCTAssertEqual(accepted, spoken)
            XCTAssertEqual(spoken.joined(), text)
            XCTAssertLessThanOrEqual(try XCTUnwrap(spoken.first).count, 90)
            XCTAssertTrue(spoken.allSatisfy { !$0.isEmpty && $0.count <= limit })
            XCTAssertEqual(spoken.reduce(0) { $0 + $1.components(separatedBy: "123.45").count - 1 }, 40)
        }
    }

    @MainActor func testSupertonicOpeningKeepsTextAndAvoidsShortAndUnevenFragments() async throws {
        for text in ["Please do not cancel my order. I will pick it up tomorrow.",
                     "Пожалуйста, не отменяйте мой заказ. Я заберу его завтра.",
                     "Der Zug fährt morgen um zehn ab. Wir sehen uns dann."] {
            let pieces = try XCTUnwrap(SpeechPreparation.openingSentences(text))
            XCTAssertEqual(pieces.count, 2)
            XCTAssertEqual(pieces.joined(), text)
            XCTAssertTrue(pieces[0].trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("."))
        }
        for text in ["", "Thanks.", "Yes. This sentence is much longer than the first one.",
                     "This is short. The following sentence would take much longer to prepare.",
                     "The last train leaves at 10.30 tomorrow morning.", "Please contact Dr. Smith today.",
                     "The last train leaves tomorrow at ten.", String(repeating: "A", count: 100) + ". Another one."] {
            XCTAssertNil(SpeechPreparation.openingSentences(text), text)
        }
    }

    @MainActor func testLongSupertonicSpeechPreservesAllSentenceRanges() async throws {
        for text in [
            "Hola. El autobús sale de la estación principal a las diez.  ¿Puedo dejar aquí las maletas hasta mañana?\nNos vemos en la entrada del hotel.",
            "Wir treffen uns morgen direkt vor dem Bahnhof. Wir können das Gepäck an der Rezeption lassen. Der Zug fährt erst am Abend.",
            "هل يمكننا ترك الحقائب في الفندق حتى المساء؟ هل تفتحون الباب قبل الساعة السابعة صباحا؟ سنعود إلى الفندق قبل منتصف الليل.",
            "明日の朝は早いのでホテルの前で待ち合わせましょう。駅までの道を教えていただけますか？朝食を食べてから商店街を散歩したいと思います。午後には博物館を見学して駅まで歩いて行く予定です。最後に切符を受け取ります。",
            "Please wait at the entrance for Dr. Smith at 10.30 tomorrow morning.  “Leave the cases at reception!” We will meet you after lunch."
        ] {
            let parts = SpeechPreparation.supertonicParts(text)
            XCTAssertGreaterThan(parts.count, 1, text)
            XCTAssertEqual(parts.joined(), text)
            XCTAssertTrue(parts.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            if text.contains("Dr.") { XCTAssertTrue(parts[0].contains("Dr. Smith at 10.30")) }
        }
    }

    @MainActor func testSupertonicFallbackKeepsDecimalsAndDoesNotLoseTheTail() async throws {
        let text = "The total amount that we have agreed to pay is 10.30 dollars and should be sent to the hotel reception tomorrow. " +
            "The driver will wait for us at the side entrance. We have to be ready before eight."
        let backend = SentenceSpeechRecorder()
        let producer = try SpeechPreparation(text: text, speech: backend, startWithSentence: true)
        var received: [String] = []
        while let part = try await producer.next() { received.append(part.text) }
        let spoken = await backend.texts
        XCTAssertEqual(spoken, received)
        XCTAssertTrue(spoken.contains { $0.contains("10.30") })
        XCTAssertEqual(spoken.joined(separator: " "), text)
        XCTAssertTrue(spoken.allSatisfy { $0.count <= 180 })
    }

    func testLongPauseBecomesOneSecondWithoutLosingSpeech() {
        let source = [Float](repeating: 0.4, count: 1000) + [Float](repeating: 0, count: 3000) + [Float](repeating: -0.4, count: 1000)
        let result = SpeechSilenceLimiter.compact(SpeechPCM(samples: source, sampleRate: 1000))
        XCTAssertEqual(result.samples.count, 3000)
        XCTAssertEqual(Array(result.samples.prefix(1000)), [Float](repeating: 0.4, count: 1000))
        XCTAssertEqual(Array(result.samples.suffix(1000)), [Float](repeating: -0.4, count: 1000))
    }
    func testNaturalPauseAndQuietButAudibleSpeechArePreserved() {
        let source = [Float](repeating: 0.004, count: 2000) + [Float](repeating: 0, count: 600) + [Float](repeating: 0.1, count: 1000)
        let result = SpeechSilenceLimiter.compact(SpeechPCM(samples: source, sampleRate: 1000))
        XCTAssertEqual(result.samples, source)
        source.withUnsafeBufferPointer { input in
            result.samples.withUnsafeBufferPointer { output in XCTAssertEqual(input.baseAddress, output.baseAddress) }
        }
    }
    func testMultipleCutsKeepBothSidesAndTheLastPartialFrame() {
        let leading = [Float](repeating: 0.0001, count: 100)
        let voice = [Float](repeating: 0.2, count: 100)
        let pause = [Float](repeating: -0.0002, count: 700) + [Float](repeating: 0.0003, count: 700)
        let tail = [Float](repeating: -0.001, count: 151)
        let source = leading + voice + pause + voice + tail
        let result = SpeechSilenceLimiter.compact(SpeechPCM(samples: source, sampleRate: 1000))
        let middle = Array(pause.prefix(500)) + Array(pause.suffix(500))
        let expected = Array(leading.prefix(80)) + voice + middle + voice + Array(tail.suffix(80))
        XCTAssertEqual(result.samples, expected)
    }
    func testNoOpSpeechPassesKeepTheBufferAndAllSamples() throws {
        let input = SpeechPCM(samples: [Float](repeating: 0.2, count: 44100), sampleRate: 22050)
        let output = try SpeechLoudness.normalizeValidated(SpeechSilenceLimiter.compact(input))
        input.samples.withUnsafeBufferPointer { a in
            output.samples.withUnsafeBufferPointer { b in XCTAssertEqual(a.baseAddress, b.baseAddress) }
        }
        XCTAssertEqual(output.samples, input.samples)
    }

    func testMultipleCutsKeepBothEdgesOfQuietRunsAndAnUnalignedTail() {
        let pause = [Float](repeating: 0, count: 2020)
        var a = pause, b = pause
        a[499] = 0.001
        b[b.count - 500] = -0.001
        let burst = [Float](repeating: 0.3, count: 20)
        let tail: [Float] = [0.1, 0.2, -0.3]
        let pcm = SpeechPCM(samples: burst + a + burst + b + tail, sampleRate: 1000)
        let output = SpeechSilenceLimiter.compact(pcm).samples
        XCTAssertEqual(output.count, 2043)
        XCTAssertEqual(output[519], 0.001)
        XCTAssertEqual(output[1540], -0.001)
        XCTAssertEqual(Array(output.suffix(3)), tail)
    }

    @MainActor func testInvalidAudioBetweenLongPausesAndInvalidRateAreRejected() async throws {
        let pause = [Float](repeating: 0, count: 3000)
        for pcm in [SpeechPCM(samples: pause + [.nan] + pause, sampleRate: 1000),
                    SpeechPCM(samples: [0.4], sampleRate: 192_001),
                    SpeechPCM(samples: [0.4], sampleRate: Int.max)] {
            let backend = SentenceSpeechRecorder(pcm: pcm)
            let producer = try SpeechPreparation(text: "Hello", speech: backend)
            do { _ = try await producer.next(); XCTFail("Invalid speech reached playback") }
            catch PipelineError.invalidAudio {}
        }
    }

    func testEdgePaddingIsBoundedForConsecutiveFragments() {
        let source = [Float](repeating: 0, count: 2000) + [Float](repeating: 0.2, count: 1000) + [Float](repeating: 0, count: 2000)
        XCTAssertEqual(SpeechSilenceLimiter.compact(SpeechPCM(samples: source, sampleRate: 1000)).samples.count, 1160)
    }
}

private actor SentenceSpeechRecorder: SpeechSynthesisBackend {
    private(set) var texts: [String] = []
    private let limit: Int
    private let pcm: SpeechPCM
    init(limit: Int = 180, pcm: SpeechPCM = SpeechPCM(samples: [0.2, 0.1], sampleRate: 22050)) {
        self.limit = limit
        self.pcm = pcm
    }
    func load(directory: URL, language: SpeechLanguage) async throws {}
    func synthesize(text: String) async throws -> SpeechPCM {
        guard text.count <= limit else { throw PipelineError.tooLong }
        texts.append(text)
        return pcm
    }
    nonisolated func cancel() {}
    func unload() async {}
}
