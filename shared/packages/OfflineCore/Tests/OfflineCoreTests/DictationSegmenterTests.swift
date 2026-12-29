import XCTest
@testable import OfflineCore

final class DictationSegmenterTests: XCTestCase {
    private let rate = 16_000
    private let window = DictationSegmenter.lookaheadSamples

    func testWaitsForEnoughSpeechAndDoesNotSplitOnBriefDips() {
        let short = [Float](repeating: 0.1, count: 4 * rate) + [Float](repeating: 0, count: rate)
        XCTAssertNil(DictationSegmenter.next(in: short, final: false, pause: short.count))
        var speech = [Float](repeating: 0.1, count: window - 1)
        speech.replaceSubrange(8 * rate..<(8 * rate + rate / 5), with: repeatElement(0, count: rate / 5))
        XCTAssertNil(DictationSegmenter.next(in: speech, final: false))
        XCTAssertNil(DictationSegmenter.next(in: [Float](repeating: 0, count: 9 * rate), final: false))
    }

    func testPauseEndingAtMinimumDoesNotCutIntoResumingSpeech() {
        var samples = [Float](repeating: 0.1, count: 5 * rate)
        samples += repeatElement(0, count: rate)
        samples += repeatElement(0.1, count: 2 * rate)
        XCTAssertNil(DictationSegmenter.next(in: samples, final: false))
    }

    func testFindsPauseInNoisyAudioWithoutVADRegardlessOfGain() throws {
        for gain: Float in [0.2, 0.0002] {
            var samples = [Float](repeating: gain, count: 8 * rate)
            samples += repeatElement(gain / 16, count: rate / 2)
            let live = try XCTUnwrap(DictationSegmenter.next(in: samples, final: false))
            XCTAssertTrue((8 * rate + 1600 ... 8 * rate + 4800).contains(live))
            samples += repeatElement(gain, count: 6 * rate)
            XCTAssertEqual(DictationSegmenter.next(in: samples, final: false), live)
            // Confirmed VAD takes priority. Stale or future positions are ignored.
            XCTAssertEqual(DictationSegmenter.next(in: samples, final: false, pause: 12 * rate), 12 * rate)
            for invalid in [-1, rate, samples.count + 1] {
                XCTAssertEqual(DictationSegmenter.next(in: samples, final: false, pause: invalid), live)
            }
        }
    }

    func testForcedCutUsesQuietIntervalAndRelativeIndices() throws {
        let offset = 345
        var pcm = [Float](repeating: 0.12, count: offset + window + 100)
        let valley = (offset + 14 * rate)..<(offset + 14 * rate + rate / 8)
        pcm.replaceSubrange(valley, with: repeatElement(0.01, count: valley.count))
        pcm[offset + 16 * rate] = 0 // isolated zero crossing
        let slice = pcm[offset..<(offset + window)]
        let cut = try XCTUnwrap(DictationSegmenter.next(in: slice, final: false))
        XCTAssertTrue(valley.contains(offset + cut))
        XCTAssertEqual(DictationSegmenter.next(in: Array(slice), final: false), cut)
        XCTAssertEqual(DictationSegmenter.next(in: pcm[offset...], final: false), cut)
        XCTAssertEqual(DictationSegmenter.next(in: slice, final: false, pause: 10 * rate), 10 * rate)
    }

    func testStopDrainsExactTailAndDoesNotLeaveTinyRemainder() throws {
        let pcm = [Float](repeating: 0.08, count: window + 1)
        XCTAssertNil(DictationSegmenter.next(in: pcm.prefix(0), final: true))
        for n in [1, 347, rate, window] {
            XCTAssertEqual(DictationSegmenter.next(in: pcm.suffix(n), final: true, pause: 8 * rate), n)
        }
        let cut = try XCTUnwrap(DictationSegmenter.next(in: pcm, final: true, pause: window))
        XCTAssertGreaterThanOrEqual(cut, 6 * rate)
        XCTAssertGreaterThanOrEqual(pcm.count - cut, 6 * rate)
        XCTAssertEqual(DictationSegmenter.next(in: pcm.dropFirst(cut), final: true), pcm.count - cut)
    }

    func testWhisperWaitsForLongerChunksButStillDrainsAtStop() throws {
        var pcm = [Float](repeating: 0.1, count: 25 * rate)
        let gap = (8 * rate)..<(9 * rate)
        pcm.replaceSubrange(gap, with: repeatElement(0, count: gap.count))
        let short = Array(pcm.prefix(11 * rate))
        XCTAssertNotNil(DictationSegmenter.next(in: short, final: false, minimumSeconds: .min))
        XCTAssertNil(DictationSegmenter.next(in: short, final: false, pause: 9 * rate, minimumSeconds: 12))
        XCTAssertEqual(DictationSegmenter.next(in: short, final: true, minimumSeconds: 12), short.count)
        XCTAssertEqual(DictationSegmenter.next(in: pcm[...], final: false, pause: 12 * rate, minimumSeconds: .max),
                       12 * rate)
        for seconds in [21, 24, 25] {
            let input = pcm.prefix(seconds * rate)
            let n = try XCTUnwrap(DictationSegmenter.next(in: input, final: true, pause: 19 * rate, minimumSeconds: 12))
            XCTAssertGreaterThanOrEqual(n, 12 * rate)
            XCTAssertGreaterThanOrEqual(input.count - n, (seconds >= 24 ? 12 : 6) * rate)
            XCTAssertEqual(DictationSegmenter.next(in: input.dropFirst(n), final: true, minimumSeconds: 12),
                           input.count - n)
        }
    }

    func testBoundaryClassifiesPausesWithoutRescanningTheChosenCut() throws {
        var pcm = [Float](repeating: 0.1, count: window + 457)
        let offset = 457
        let live = pcm.dropFirst(offset)
        XCTAssertNil(DictationSegmenter.boundary(in: live.prefix(rate), final: false))
        let vad = try XCTUnwrap(DictationSegmenter.boundary(in: live, final: false, pause: 13 * rate))
        XCTAssertEqual(vad.length, 13 * rate)
        XCTAssertTrue(vad.isPause)
        let forced = try XCTUnwrap(DictationSegmenter.boundary(in: live, final: false, pause: rate))
        XCTAssertEqual(forced.length, DictationSegmenter.next(in: live, final: false))
        XCTAssertFalse(forced.isPause)
        let tail = try XCTUnwrap(DictationSegmenter.boundary(in: live, final: true, pause: 13 * rate))
        XCTAssertEqual(tail.length, window)
        XCTAssertFalse(tail.isPause)

        let gap = (offset + 14 * rate)..<(offset + 15 * rate)
        pcm.replaceSubrange(gap, with: repeatElement(0, count: gap.count))
        let quiet = try XCTUnwrap(DictationSegmenter.boundary(in: pcm[offset...], final: false, minimumSeconds: 12))
        XCTAssertTrue(quiet.isPause)
        XCTAssertTrue(gap.contains(offset + quiet.length))
        XCTAssertEqual(quiet.length, DictationSegmenter.next(in: pcm[offset...], final: false, minimumSeconds: 12))
    }

    func testJoinRestoresOnlyMissingSentenceBreaksAfterRealPauses() {
        let join = DictationSegmenter.join
        XCTAssertEqual(join("Мама читает книгу", "На остановке выйдем", true),
                       "Мама читает книгу. На остановке выйдем")
        XCTAssertEqual(join("Привет ", "  Ёжик дома", true), "Привет. Ёжик дома")
        XCTAssertEqual(join("Привет", "Как дела?", false), "Привет Как дела?")
        XCTAssertEqual(join("Я думаю", "что успею", true), "Я думаю что успею")
        XCTAssertEqual(join("Дома", ", а ты?", true), "Дома, а ты?")
        XCTAssertEqual(join("В 12", "Мы выйдем", true), "В 12 Мы выйдем")
        for mark in [".", "?", "!", "…", ",", ":", "—", "»"] {
            XCTAssertEqual(join("Привет" + mark, "Как дела?", true), "Привет" + mark + " Как дела?")
        }
        XCTAssertEqual(join("", "Привет", true), "Привет")
        XCTAssertEqual(join("Привет", "", true), "Привет")
    }

    func testTightWhisperTailPrefersQuietToCuttingThroughSpeech() throws {
        var samples = Array(repeating: Float(0.1), count: DictationSegmenter.lookaheadSamples)
        let gap = (11 * rate)..<(11 * rate + rate / 4)
        samples.replaceSubrange(gap, with: repeatElement(Float(0.001), count: gap.count))
        let stopped = try XCTUnwrap(DictationSegmenter.boundary(in: samples[...], final: true,
            minimumSeconds: 12, remainingSamples: 24 * rate))
        XCTAssertTrue(gap.contains(stopped.length))
        XCTAssertFalse(stopped.isPause, "A word gap is not a sentence boundary")
        let live = try XCTUnwrap(DictationSegmenter.boundary(in: samples[...], final: false, minimumSeconds: 12))
        XCTAssertGreaterThanOrEqual(live.length, 12 * rate)

        // A single short dip before the requested minimum is not enough.
        samples.replaceSubrange(gap, with: repeatElement(Float(0.1), count: gap.count))
        samples[11 * rate] = 0
        let steady = try XCTUnwrap(DictationSegmenter.boundary(in: samples[...], final: true,
            minimumSeconds: 12, remainingSamples: 24 * rate))
        XCTAssertEqual(steady.length, 12 * rate)
    }

    func testJoinHandlesMultilingualPunctuationAndCounters() {
        let join = DictationSegmenter.join
        for pause in [false, true] {
            XCTAssertEqual(join("今天", "，再见。", pause), "今天，再见。")
            XCTAssertEqual(join("没问题。", "谢谢！", pause), "没问题。谢谢！")
            XCTAssertEqual(join("预约", "12点", pause), "预约12点")
            XCTAssertEqual(join("午後3", "時です。", pause), "午後3時です。")
            XCTAssertEqual(join("予約", "しました。", pause), "予約しました。")
            XCTAssertEqual(join("الوقت", "؟", pause), "الوقت؟")
            XCTAssertEqual(join("Он сказал «", "привет»", pause), "Он сказал «привет»")
            XCTAssertEqual(join("Meet me (", "today)", pause), "Meet me (today)")
            XCTAssertEqual(join("Meet me (today", ")", pause), "Meet me (today)")
            XCTAssertEqual(join("가격", "확인", pause), "가격 확인")
            XCTAssertEqual(join("Цена", "−5 евро.", pause), "Цена −5 евро.")
            XCTAssertEqual(join("Meet at", "12:30.", pause), "Meet at 12:30.")
        }
    }

    func testTenMinutesWithLiveBacklogAndFinalDrain() throws {
        var pcm = [Float](repeating: 0.2, count: 600 * rate)
        for second in stride(from: 9, to: 600, by: 31) {
            let pause = (second * rate)..<(second * rate + rate / 2)
            pcm.replaceSubrange(pause, with: repeatElement(0, count: pause.count))
        }
        var start = 0
        var lengths: [Int] = []
        func drain(to end: Int, final: Bool) {
            while start < end {
                let snapshot = pcm[start..<(final ? end : min(start + window, end))]
                guard let size = DictationSegmenter.next(in: snapshot, final: final) else { break }
                guard size > 0, size <= min(snapshot.count, window) else {
                    return XCTFail("Out-of-range segment length \(size)")
                }
                lengths.append(size)
                start += size
            }
        }
        // Irregular polling, then a slow ASR pass leaves 77 s to drain at Stop.
        for second in stride(from: 11, through: 523, by: 32) { drain(to: second * rate, final: false) }
        XCTAssertGreaterThan(start, 500 * rate)
        drain(to: pcm.count, final: true)
        XCTAssertEqual(start, pcm.count)
        XCTAssertEqual(lengths.reduce(0, +), 9_600_000)
        XCTAssertTrue(lengths.allSatisfy { $0 >= 6 * rate && $0 <= window })
    }
}
