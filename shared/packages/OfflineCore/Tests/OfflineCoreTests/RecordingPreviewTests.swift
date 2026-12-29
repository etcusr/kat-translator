import XCTest
@testable import OfflineCore

@MainActor final class RecordingPreviewTests: XCTestCase {
    func testDesktopContinuousSpeechAndBacklogUseEverySampleExactlyOnce() async {
        let rate = 16_000
        var processed = 0, calls = 0, updates = 0
        let worker = RecordingPreviewCoordinator(source: .russian, target: .english, snapshot: { range in
            XCTAssertEqual(range.lowerBound, processed)
            XCTAssertLessThanOrEqual(range.count, DictationSegmenter.lookaheadSamples)
            return CapturedAudio(samples: Array(repeating: 0.1, count: range.count))
        }, recognize: { audio, _ in
            processed += audio.samples.count
            calls += 1
            return ASRResult(text: "слово\(calls)", language: .russian, processingSeconds: 0.1,
                             segments: [ASRSegment(text: "слово", endSample: 42)])
        }, translate: { _, _, _ in
            TranslationResult(text: "word\(calls)", firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1)
        }, prepareSpeech: nil, publish: { _ in updates += 1 }, segmentMinimum: 12)
        worker.offer(end: 19 * rate, endsInSilence: false)
        await worker.waitForIdle()
        XCTAssertEqual(processed, 0)
        worker.offer(end: 20 * rate, endsInSilence: false)
        await worker.waitForIdle()
        XCTAssertEqual(updates, 1)
        // Simulate coalescing during slow MT and Stop with a large backlog.
        for second in 21...598 { worker.offer(end: second * rate, endsInSilence: false) }
        let result = await worker.finish(end: 600 * rate, speechEnd: 600 * rate)
        XCTAssertEqual(processed, 600 * rate)
        XCTAssertEqual(result.committedSamples, processed)
        XCTAssertEqual(result.blocks, calls)
        XCTAssertNil(result.fallbackReason)
        XCTAssertEqual(result.translatedText, (1...calls).map { "word\($0)" }.joined(separator: " "))
    }

    func testDesktopStopReservesTailEvenWithABoundedSnapshot() async {
        let rate = 16_000
        for (minimum, seconds) in [(6, 21), (12, 24), (12, 25)] {
            var sizes: [Int] = []
            let worker = RecordingPreviewCoordinator(source: .chinese, target: .japanese, snapshot: { range in
                XCTAssertLessThanOrEqual(range.count, DictationSegmenter.lookaheadSamples)
                XCTAssertEqual(range.lowerBound, sizes.reduce(0, +))
                var samples = Array(repeating: Float(0.1), count: range.count)
                if range.lowerBound == 0 {
                    // This quiet cut would leave only 4–8 s for the final recognition.
                    let dip = (17 * rate)..<(17 * rate + rate / 8)
                    samples.replaceSubrange(dip, with: repeatElement(0.001, count: dip.count))
                }
                return CapturedAudio(samples: samples)
            }, recognize: { audio, _ in
                sizes.append(audio.samples.count)
                return ASRResult(text: sizes.count == 1 ? "下午三" : "点见。", language: .chinese, processingSeconds: 0)
            }, translate: { text, _, _ in
                TranslationResult(text: text == "下午三" ? "午後三" : "時。", firstTokenSeconds: nil,
                                  processingSeconds: 0, fragments: 1)
            }, prepareSpeech: nil, publish: { _ in }, segmentMinimum: minimum)
            let result = await worker.finish(end: seconds * rate)
            XCTAssertEqual(sizes.count, 2)
            XCTAssertTrue(sizes.allSatisfy { $0 >= minimum * rate && $0 <= 20 * rate }, "\(sizes)")
            XCTAssertEqual(sizes.reduce(0, +), seconds * rate)
            XCTAssertEqual(result.committedSamples, seconds * rate)
            XCTAssertEqual(result.sourceText, "下午三点见。")
            XCTAssertEqual(result.translatedText, "午後三時。")
        }
    }

    func testDesktopStopWhileTranslatingIncludesNewSpeechAndSkipsTrailingSilence() async {
        for hasTail in [true, false] {
            var sizes: [Int] = []
            var resume: CheckedContinuation<Void, Never>?
            let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
                snapshot: { CapturedAudio(samples: Array(repeating: 0.1, count: $0.count)) },
                recognize: { audio, _ in
                    sizes.append(audio.samples.count)
                    return ASRResult(text: sizes.count == 1 ? "Hello" : "Again", language: .english, processingSeconds: 0)
                }, translate: { text, _, _ in
                    if sizes.count == 1 { await withCheckedContinuation { resume = $0 } }
                    return TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)
                }, prepareSpeech: nil, publish: { _ in }, segmentMinimum: 6)
            worker.offer(end: 112_000, endsInSilence: true)
            while resume == nil { await Task.yield() }
            let finish = Task { await worker.finish(end: 160_000, speechEnd: hasTail ? 158_000 : 96_000) }
            await Task.yield()
            resume?.resume()
            let result = await finish.value
            XCTAssertEqual(sizes, hasTail ? [104_000, 56_000] : [104_000])
            XCTAssertEqual(result.sourceText, hasTail ? "Hello. Again" : "Hello")
        }
    }

    func testDesktopCancellingStopDoesNotDrainTheBacklog() async {
        var calls = 0, published = 0
        var resume: CheckedContinuation<Void, Never>?
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { CapturedAudio(samples: Array(repeating: 0.1, count: $0.count)) },
            recognize: { _, _ in
                calls += 1
                if calls == 1 { await withCheckedContinuation { resume = $0 } }
                return ASRResult(text: "Hello", language: .english, processingSeconds: 0)
            }, translate: { _, _, _ in
                TranslationResult(text: "Привет", firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)
            }, prepareSpeech: nil, publish: { _ in published += 1 }, segmentMinimum: 6)
        let stop = Task { await worker.finish(end: 120 * 16_000) }
        while resume == nil { await Task.yield() }
        stop.cancel()
        resume?.resume()
        let result = await stop.value
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(published, 0)
        XCTAssertEqual(result.blocks, 0)
    }

    func testDesktopFailureLeavesUntranslatedAudioForRetryAndCancellationPublishesNothing() async {
        for cancel in [true, false] {
            var published = 0
            var resume: CheckedContinuation<Void, Never>?
            let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
                snapshot: { CapturedAudio(samples: Array(repeating: 0.1, count: $0.count)) },
                recognize: { _, _ in ASRResult(text: "Test", language: .english, processingSeconds: 0) },
                translate: { _, _, _ in
                    await withCheckedContinuation { resume = $0 }
                    if !cancel { throw PipelineError.inference }
                    return TranslationResult(text: "Тест", firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)
                }, prepareSpeech: nil, publish: { _ in published += 1 }, segmentMinimum: 6)
            worker.offer(end: 112_000)
            while resume == nil { await Task.yield() }
            if cancel { worker.cancel() }
            resume?.resume()
            let result = await worker.finish(end: 160_000)
            XCTAssertEqual(result.committedSamples, 0)
            XCTAssertEqual(published, 0)
            XCTAssertEqual(result.fallbackReason, cancel ? nil : "preview-error")
        }
    }

    func testAutomaticPreviewKeepsSelectedTargetBeyondRussianEnglish() async {
        var directions: [String] = []
        let worker = RecordingPreviewCoordinator(source: nil, target: .french,
            snapshot: { _ in CapturedAudio(samples: [0.1]) },
            recognize: { _, source in
                XCTAssertNil(source)
                return ASRResult(text: "Hyvää huomenta.", language: .lang_fi, processingSeconds: 0.1)
            }, translate: { _, source, target in
                directions.append(source.rawValue + "-" + target.rawValue)
                return TranslationResult(text: "Bonjour.", firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1)
            }, prepareSpeech: nil, publish: { _ in })
        worker.offer(end: 32_000)
        let result = await worker.finish()
        XCTAssertEqual(directions, ["fi-fr"])
        XCTAssertEqual(result.target, .french); XCTAssertEqual(result.source, .lang_fi)
        XCTAssertEqual(result.translatedText, "Bonjour.")
    }
    // Audit 22.10 (iOS M5): without a confirmed sentence every pause re-recognized everything since the last
    // commit, up to the whole recording. Past the limit the preview stops; Stop processes the recording as usual.
    func testUnconfirmedPreviewWindowIsBounded() async {
        var longest = 0, recognitions = 0
        let worker = RecordingPreviewCoordinator(source: .russian, target: .english, snapshot: { range in
            longest = max(longest, range.count); return CapturedAudio(samples: Array(repeating: 0.1, count: range.count))
        }, recognize: { _, _ in
            recognitions += 1; return ASRResult(text: "и потом мы пошли дальше", language: .russian, processingSeconds: 0.1)
        }, translate: { _, _, _ in XCTFail("Nothing was confirmed"); throw PipelineError.inference }, prepareSpeech: nil, publish: { _ in })
        for second in stride(from: 5, through: 600, by: 5) { worker.offer(end: second * 16_000); await worker.waitForIdle() }
        let result = await worker.finish()
        XCTAssertLessThanOrEqual(longest, 90 * 16_000)
        XCTAssertEqual(recognitions, 18)
        XCTAssertEqual(result.fallbackReason, "window-limit")
        XCTAssertEqual(result.committedSamples, 0)
    }
    // Audit 22.10 (iOS M6): the final tail pass is tracked work, so cancel() stops it and waitForIdle() waits for it
    // instead of letting it finish outside the pipeline's view.
    func testCancelledFinalPassIsAwaited() async {
        var calls = 0, finalDone = false, translations = 0
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian, snapshot: { range in
            CapturedAudio(samples: Array(repeating: 0.1, count: range.count))
        }, recognize: { _, _ in
            calls += 1
            if calls == 1 { return ASRResult(text: "First", language: .english, processingSeconds: 0, segments: [ASRSegment(text: "First", endSample: 32_000)]) }
            defer { finalDone = true }
            try await Task.sleep(nanoseconds: 2_000_000_000)
            return ASRResult(text: "First second.", language: .english, processingSeconds: 0, segments: [ASRSegment(text: "First second.", endSample: 64_000)])
        }, translate: { text, _, _ in
            translations += 1; return TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)
        }, prepareSpeech: nil, publish: { _ in })
        worker.offer(end: 32_000); await worker.waitForIdle()
        let finishing = Task { await worker.finish(end: 64_000, speechEnd: 64_000) }
        while calls < 2 { await Task.yield() }
        worker.cancel(); await worker.waitForIdle()
        XCTAssertTrue(finalDone, "waitForIdle returned while the final pass was still running")
        _ = await finishing.value
        XCTAssertEqual(translations, 0)
    }
    func testSameLanguagePreviewSkipsTranslation() async {
        let worker = RecordingPreviewCoordinator(source: nil, target: .english,
            snapshot: { _ in CapturedAudio(samples: [0.1]) },
            recognize: { _, _ in ASRResult(text: "Good morning.", language: .english, processingSeconds: 0.1) },
            translate: { _, _, _ in XCTFail("No inference when already in the target language"); throw PipelineError.inference },
            prepareSpeech: nil, publish: { _ in })
        worker.offer(end: 32_000)
        let result = await worker.finish()
        XCTAssertEqual(result.translatedText, "Good morning.")
        XCTAssertEqual(result.mtSeconds, 0)
    }
    func testCommitsOnceAndNeverProcessesSilenceTwice() async throws {
        var ranges: [Range<Int>] = []; var translations = 0; var drafts = 0
        let worker = RecordingPreviewCoordinator(source: .russian, target: .english, snapshot: { range in
            ranges.append(range); return CapturedAudio(samples: Array(repeating: 0.1, count: range.count))
        }, recognize: { _, _ in ASRResult(text: "Hello.", language: .russian, processingSeconds: 0.1) }, translate: { _, _, _ in
            translations += 1; return TranslationResult(text: "Hi.", firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1)
        }, prepareSpeech: nil, publish: { _ in drafts += 1 })
        worker.offer(end: 32_000)
        await worker.waitForIdle()
        worker.offer(end: 32_000)
        let result = await worker.finish()
        XCTAssertEqual(result.committedSamples, 32_000)
        XCTAssertEqual(result.sourceText, "Hello.")
        XCTAssertEqual(result.translatedText, "Hi.")
        XCTAssertEqual(ranges, [0..<32_000]); XCTAssertEqual(translations, 1); XCTAssertEqual(drafts, 1)
    }
    func testIncompleteSentenceStaysUncommittedAndMergesWithNextBoundary() async {
        var ranges: [Range<Int>] = []
        let worker = RecordingPreviewCoordinator(source: .russian, target: .english, snapshot: { range in
            ranges.append(range); return CapturedAudio(samples: [Float(range.upperBound)])
        }, recognize: { audio, _ in ASRResult(text: audio.samples[0] < 60_000 ? "Do not" : "Do not cancel.", language: .russian, processingSeconds: 0) }, translate: { text, _, _ in
            TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)
        }, prepareSpeech: nil, publish: { _ in })
        worker.offer(end: 32_000); await worker.waitForIdle()
        worker.offer(end: 64_000)
        let result = await worker.finish()
        XCTAssertEqual(ranges, [0..<32_000, 0..<64_000])
        XCTAssertEqual(result.translatedText, "Do not cancel.")
    }
    func testCancelRejectsLateTranslation() async {
        var continuation: CheckedContinuation<TranslationResult, Never>?
        var published = false
        let worker = RecordingPreviewCoordinator(source: .russian, target: .english, snapshot: { _ in CapturedAudio(samples: [0.1]) },
            recognize: { _, _ in ASRResult(text: "Hello.", language: .russian, processingSeconds: 0) }, translate: { _, _, _ in
                await withCheckedContinuation { continuation = $0 }
            }, prepareSpeech: nil, publish: { _ in published = true })
        worker.offer(end: 32_000)
        while continuation == nil { await Task.yield() }
        worker.cancel()
        continuation?.resume(returning: TranslationResult(text: "late", firstTokenSeconds: nil, processingSeconds: 0, fragments: 1))
        let result = await worker.finish()
        XCTAssertEqual(result.committedSamples, 0); XCTAssertFalse(published)
    }
    func testFailedWorkLeavesAudioForFinalization() async {
        let worker = RecordingPreviewCoordinator(source: .russian, target: .english, snapshot: { _ in CapturedAudio(samples: [0.1]) },
            recognize: { _, _ in throw PipelineError.inference }, translate: { _, _, _ in XCTFail("No MT on ASR error"); throw PipelineError.inference }, prepareSpeech: nil, publish: { _ in })
        worker.offer(end: 32_000)
        let result = await worker.finish()
        XCTAssertEqual(result.committedSamples, 0); XCTAssertEqual(result.fallbackReason, "preview-error")
    }
    func testPressureDuringRecognitionDoesNotStartTranslation() async {
        var continuation: CheckedContinuation<ASRResult, Never>?
        var translated = false
        let worker = RecordingPreviewCoordinator(source: .russian, target: .english, snapshot: { _ in CapturedAudio(samples: [0.1]) },
            recognize: { _, _ in await withCheckedContinuation { continuation = $0 } },
            translate: { _, _, _ in translated = true; throw PipelineError.inference }, prepareSpeech: nil, publish: { _ in })
        worker.offer(end: 32_000)
        while continuation == nil { await Task.yield() }
        worker.suspend(reason: "memory-warning")
        continuation?.resume(returning: ASRResult(text: "Hello.", language: .russian, processingSeconds: 0.1))
        let result = await worker.finish()
        XCTAssertFalse(translated); XCTAssertEqual(result.committedSamples, 0)
        XCTAssertEqual(result.fallbackReason, "memory-warning")
    }
    func testBacklogCoalescesWithoutDroppingAudioRange() async {
        var continuation: CheckedContinuation<ASRResult, Never>?
        var ranges: [Range<Int>] = []; var count = 0
        let worker = RecordingPreviewCoordinator(source: .russian, target: .english, snapshot: { range in
            ranges.append(range); return CapturedAudio(samples: [0.1])
        }, recognize: { _, _ in
            count += 1
            if count == 1 { return await withCheckedContinuation { continuation = $0 } }
            return ASRResult(text: "Next.", language: .russian, processingSeconds: 0)
        }, translate: { text, _, _ in TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1) }, prepareSpeech: nil, publish: { _ in })
        worker.offer(end: 32_000)
        while continuation == nil { await Task.yield() }
        worker.offer(end: 64_000); worker.offer(end: 96_000)
        continuation?.resume(returning: ASRResult(text: "First.", language: .russian, processingSeconds: 0))
        let result = await worker.finish()
        XCTAssertEqual(ranges, [0..<32_000, 32_000..<96_000])
        XCTAssertEqual(result.committedSamples, 96_000)
        XCTAssertEqual(result.translatedText, "First. Next.")
    }
    func testTimedPreviewKeepsUnfinishedTailAndDoesNotTrustWindowEndPunctuation() async {
        var ranges: [Range<Int>] = []
        var translated: [String] = []
        var call = 0
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian, snapshot: { range in
            ranges.append(range); return CapturedAudio(samples: Array(repeating: 0.1, count: range.count))
        }, recognize: { _, _ in
            call += 1
            if call == 1 {
                return ASRResult(text: "First. And then.", language: .english, processingSeconds: 0,
                    segments: [.init(text: "First.", endSample: 32_000), .init(text: " And then.", endSample: 128_000)])
            }
            return ASRResult(text: "First. And then more", language: .english, processingSeconds: 0,
                segments: [.init(text: "First.", endSample: 32_000), .init(text: " And then more", endSample: 240_000)])
        }, translate: { text, _, _ in
            translated.append(text); return TranslationResult(text: "Первая.", firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)
        }, prepareSpeech: nil, publish: { _ in })
        worker.offer(end: 128_000, endsInSilence: false); await worker.waitForIdle()
        worker.offer(end: 256_000, endsInSilence: false); await worker.waitForIdle()
        let result = await worker.finish()
        XCTAssertEqual(translated, ["First."])
        XCTAssertEqual(result.committedSamples, 32_000)
        XCTAssertEqual(ranges, [0..<128_000, 0..<256_000])
    }
    func testChangedWordsAreNotConfirmedByAnIdenticalSentenceEnding() async {
        var call = 0
        var texts: [String] = []
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { range in CapturedAudio(samples: Array(repeating: 0.1, count: range.count)) },
            recognize: { _, _ in
                call += 1
                switch call {
                case 1: return ASRResult(text: "It was in the garden. Next", language: .english, processingSeconds: 0,
                    segments: [.init(text: "It was in the garden.", endSample: 64_000), .init(text: " Next", endSample: 128_000)])
                case 2: return ASRResult(text: "They were in the garden. Next words", language: .english, processingSeconds: 0,
                    segments: [.init(text: "They were in the garden. Next words", endSample: 256_000)])
                default: return ASRResult(text: "We were in the garden. Next words continue", language: .english, processingSeconds: 0,
                    segments: [.init(text: "We were in the garden.", endSample: 65_280), .init(text: " Next words continue", endSample: 384_000)])
                }
            }, translate: { text, _, _ in texts.append(text); return TranslationResult(text: "В саду.", firstTokenSeconds: nil, processingSeconds: 0, fragments: 1) },
            prepareSpeech: nil, publish: { _ in })
        for end in [128_000, 256_000, 384_000] { worker.offer(end: end, endsInSilence: false); await worker.waitForIdle() }
        let result = await worker.finish()
        XCTAssertTrue(texts.isEmpty)
        XCTAssertEqual(result.committedSamples, 0)
    }
    func testRetainsConfirmedAudioAsContextAndDoesNotDuplicateItsText() async {
        var ranges: [Range<Int>] = []
        var call = 0
        var translated: [String] = []
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { range in ranges.append(range); return CapturedAudio(samples: Array(repeating: 0.1, count: range.count)) },
            recognize: { _, _ in
                call += 1
                let first = ASRSegment(text: "Keep every word.", endSample: 32_000)
                let next = ASRSegment(text: " Next sentence.", endSample: 96_000)
                return ASRResult(text: call < 3 ? first.text : first.text + next.text, language: .english, processingSeconds: 0,
                    segments: call < 3 ? [first] : [first, next])
            }, translate: { text, _, _ in translated.append(text); return TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1) },
            prepareSpeech: nil, publish: { _ in })
        for end in [64_000, 96_000, 128_000, 160_000] { worker.offer(end: end, endsInSilence: false); await worker.waitForIdle() }
        let result = await worker.finish()
        XCTAssertEqual(ranges.map(\.lowerBound), [0, 0, 0, 0])
        XCTAssertEqual(translated, ["Keep every word.", "Next sentence."])
        XCTAssertEqual(result.sourceText, "Keep every word. Next sentence.")
    }
    func testRevisionInsideCommittedContextDoesNotBlockStableNewWords() async {
        var call = 0
        var texts: [String] = []
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { r in CapturedAudio(samples: Array(repeating: 0.1, count: r.count)) },
            recognize: { _, _ in
                call += 1
                let old = ASRSegment(text: call <= 2 ? "Their house is near the river." : "The house is near the river.", endSample: 32_000)
                let next = ASRSegment(text: " Do not sell it.", endSample: 96_000)
                return ASRResult(text: call <= 2 ? old.text : old.text + next.text, language: .english, processingSeconds: 0,
                    segments: call <= 2 ? [old] : [old, next])
            }, translate: { text, _, _ in texts.append(text); return TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1) },
            prepareSpeech: nil, publish: { _ in })
        for end in [64_000, 96_000, 128_000, 160_000] { worker.offer(end: end, endsInSilence: false); await worker.waitForIdle() }
        let result = await worker.finish()
        XCTAssertEqual(texts, ["Their house is near the river.", "Do not sell it."])
        XCTAssertEqual(result.committedSamples, 96_000)
    }
    func testLongBufferKeepsLastSentenceAfterTrimmingOlderContext() async {
        var call = 0; var ranges: [Range<Int>] = []
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { r in ranges.append(r); return CapturedAudio(samples: Array(repeating: 0.1, count: r.count)) },
            recognize: { _, _ in
                call += 1
                let spans: [ASRSegment] = call <= 2
                    ? [.init(text: "First sentence ends here.", endSample: 160_000),
                       .init(text: " Second sentence ends here.", endSample: 320_000),
                       .init(text: " Third sentence has five different words.", endSample: 480_000)]
                    : [.init(text: "Third sentence has five different words.", endSample: 160_000),
                       .init(text: " Fourth sentence.", endSample: 250_000)]
                return ASRResult(text: spans.map(\.text).joined(), language: .english, processingSeconds: 0, segments: spans)
            }, translate: { text, _, _ in TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1) },
            prepareSpeech: nil, publish: { _ in })
        for end in [600_000, 640_000, 700_000, 750_000] { worker.offer(end: end, endsInSilence: false); await worker.waitForIdle() }
        let result = await worker.finish()
        XCTAssertEqual(ranges.map(\.lowerBound), [0, 0, 320_000, 320_000])
        XCTAssertEqual(result.sourceText, "First sentence ends here. Second sentence ends here. Third sentence has five different words. Fourth sentence.")
    }
    func testFinalTailUsesRetainedContextWithoutRetranslatingConfirmedWords() async {
        var calls = 0
        var ranges: [Range<Int>] = []
        var translations: [String] = []
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { r in ranges.append(r); return CapturedAudio(samples: Array(repeating: 0.1, count: r.count)) },
            recognize: { _, _ in
                calls += 1
                let first = ASRSegment(text: "Do not cancel.", endSample: 32_000)
                let tail = ASRSegment(text: " Thank you", endSample: 112_000)
                return ASRResult(text: calls < 3 ? first.text : first.text + tail.text, language: .english, processingSeconds: 0,
                    segments: calls < 3 ? [first] : [first, tail])
            }, translate: { text, _, _ in translations.append(text); return TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1) },
            prepareSpeech: nil, publish: { _ in })
        for end in [64_000, 96_000] { worker.offer(end: end, endsInSilence: false); await worker.waitForIdle() }
        let result = await worker.finish(end: 128_000, speechEnd: 120_000)
        XCTAssertEqual(translations, ["Do not cancel.", "Thank you"])
        XCTAssertEqual(ranges.last, 0..<128_000)
        XCTAssertEqual(result.committedSamples, 128_000)
    }
    func testFinalContextOnlyDoesNotSendTinySilenceToAnotherRecognizer() async {
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { r in CapturedAudio(samples: Array(repeating: 0.1, count: r.count)) },
            recognize: { _, _ in ASRResult(text: "Finished.", language: .english, processingSeconds: 0,
                segments: [.init(text: "Finished.", endSample: 32_000)]) },
            translate: { text, _, _ in TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1) },
            prepareSpeech: nil, publish: { _ in })
        for end in [64_000, 96_000] { worker.offer(end: end, endsInSilence: false); await worker.waitForIdle() }
        let result = await worker.finish(end: 128_000, speechEnd: 33_000)
        XCTAssertEqual(result.committedSamples, 128_000)
        XCTAssertEqual(result.sourceText, "Finished.")
        XCTAssertEqual(result.blocks, 1)
    }
    func testEllipsisCannotConfirmAnUnfinishedSentence() async {
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { _ in CapturedAudio(samples: [0.1]) },
            recognize: { _, _ in ASRResult(text: "Do not...", language: .english, processingSeconds: 0,
                segments: [.init(text: "Do not...", endSample: 32_000)]) },
            translate: { _, _, _ in XCTFail("An ellipsis is not a completed sentence"); throw PipelineError.inference },
            prepareSpeech: nil, publish: { _ in })
        for end in [64_000, 96_000] { worker.offer(end: end); await worker.waitForIdle() }
        let result = await worker.finish()
        XCTAssertEqual(result.committedSamples, 0)
    }
    func testLongInitialSilenceDoesNotTriggerAnImmediateRecognitionWindow() {
        var policy = RecordingPreviewBoundary()
        for _ in 0..<500 { XCTAssertNil(policy.observe(speech: false, sampleCount: 512)) }
        XCTAssertNil(policy.observe(speech: true, sampleCount: 512))
    }
    func testPollingWithoutTimestampsDoesNotConsumeAnArbitraryCut() async {
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { _ in CapturedAudio(samples: [0.1]) },
            recognize: { _, _ in ASRResult(text: "Artificial ending.", language: .english, processingSeconds: 0) },
            translate: { _, _, _ in XCTFail("Cannot align unfinished audio without timestamps"); throw PipelineError.inference },
            prepareSpeech: nil, publish: { _ in XCTFail("No safe sentence yet") })
        worker.offer(end: 128_000, endsInSilence: false)
        let result = await worker.finish()
        XCTAssertEqual(result.committedSamples, 0)
    }
    func testMalformedTimestampsDoNotDiscardAudio() async {
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { _ in CapturedAudio(samples: [0.1]) },
            recognize: { _, _ in ASRResult(text: "First. Second.", language: .english, processingSeconds: 0,
                segments: [.init(text: "First.", endSample: 32_000), .init(text: " Second.", endSample: 16_000)]) },
            translate: { _, _, _ in XCTFail("Invalid timestamp order"); throw PipelineError.inference },
            prepareSpeech: nil, publish: { _ in XCTFail("No audio may be committed") })
        worker.offer(end: 128_000)
        let result = await worker.finish()
        XCTAssertEqual(result.committedSamples, 0)
    }
    func testContinuousSpeechDoesNotSplitAtClockIntervals() {
        var policy = RecordingPreviewBoundary()
        var ends: [Int] = []
        for _ in 0..<750 {
            if let end = policy.observe(speech: true, sampleCount: 512) { ends.append(end) }
        }
        XCTAssertTrue(ends.isEmpty)
    }
    func testBriefSpeechPauseOffersRecognitionWithoutWaitingForAFullSecond() {
        var policy = RecordingPreviewBoundary()
        for _ in 0..<100 { XCTAssertNil(policy.observe(speech: true, sampleCount: 512)) }
        for _ in 0..<4 { XCTAssertNil(policy.observe(speech: false, sampleCount: 512)) }
        XCTAssertEqual(policy.observe(speech: false, sampleCount: 512), 53_760)
        XCTAssertFalse(policy.endsInSilence, "A short pause alone does not confirm a sentence")
        for _ in 0..<20 { XCTAssertNil(policy.observe(speech: false, sampleCount: 512)) }
    }
    func testSustainedPauseConfirmsOnceWithoutPollingSilenceForever() {
        var policy = RecordingPreviewBoundary()
        for _ in 0..<100 { _ = policy.observe(speech: true, sampleCount: 512) }
        var events: [Bool] = []
        for _ in 0..<500 {
            if policy.observe(speech: false, sampleCount: 512) != nil { events.append(policy.endsInSilence) }
        }
        XCTAssertEqual(events, [false, true])
    }
    func testBoundaryOnlyAfterSpeechAndQuietInterval() {
        var policy = RecordingPreviewBoundary()
        for _ in 0..<100 { XCTAssertNil(policy.observe(speech: false, sampleCount: 512)) }
        for _ in 0..<100 { XCTAssertNil(policy.observe(speech: true, sampleCount: 512)) }
        var boundaries: [Int] = []
        for _ in 0..<100 { if let end = policy.observe(speech: false, sampleCount: 512) { boundaries.append(end) } }
        XCTAssertEqual(boundaries.count, 2)
        XCTAssertTrue(policy.endsInSilence)
        XCTAssertEqual(policy.lastSpeechEnd, 102_400)
        XCTAssertGreaterThan(boundaries[0], policy.lastSpeechEnd)
    }

    func testUltraLookaheadOverlapsAndPublishesInOrder() async {
        var ranges: [Range<Int>] = [], published: [String] = []
        var firstMT: CheckedContinuation<TranslationResult, Never>?
        var nextRecognized = false
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { range in ranges.append(range); return CapturedAudio(samples: [Float(range.lowerBound)]) },
            recognize: { audio, _ in
                if audio.samples[0] > 0 { nextRecognized = true }
                return ASRResult(text: audio.samples[0] == 0 ? "First." : "Second.", language: .english, processingSeconds: 0.1, engineID: RecognitionCatalog.ultraID)
            }, translate: { text, _, _ in
                if text == "First." { return await withCheckedContinuation { firstMT = $0 } }
                return TranslationResult(text: "Second translation.", firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1)
            }, prepareSpeech: nil, publish: { published.append($0.sourceText) }, allowIndependentOverlap: true)
        worker.offer(end: 32_000)
        while firstMT == nil { await Task.yield() }
        worker.offer(end: 64_000)
        for _ in 0..<1000 where !nextRecognized { await Task.yield() }
        XCTAssertTrue(nextRecognized, "Second ASR must finish while first MT is held")
        XCTAssertTrue(published.isEmpty)
        firstMT?.resume(returning: TranslationResult(text: "First translation.", firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1))
        let result = await worker.finish()
        XCTAssertEqual(ranges, [0..<32_000, 32_000..<64_000])
        XCTAssertEqual(published, ["First.", "First. Second."])
        XCTAssertEqual(result.committedSamples, 64_000)
        XCTAssertEqual(result.translatedText, "First translation. Second translation.")
    }

    func testUltraLookaheadDiscardsSupersededBoundary() async {
        var ranges: [Range<Int>] = []
        var firstMT: CheckedContinuation<TranslationResult, Never>?
        var draft: CheckedContinuation<ASRResult, Never>?
        var translated: [String] = []
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { range in ranges.append(range); return CapturedAudio(samples: [Float(range.upperBound)]) },
            recognize: { audio, _ in
                let end = Int(audio.samples[0])
                if end == 64_000 { return await withCheckedContinuation { draft = $0 } }
                return ASRResult(text: end == 32_000 ? "First." : "Second and third.", language: .english, processingSeconds: 0.1, engineID: RecognitionCatalog.ultraID)
            }, translate: { text, _, _ in
                translated.append(text)
                if text == "First." { return await withCheckedContinuation { firstMT = $0 } }
                return TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1)
            }, prepareSpeech: nil, publish: { _ in }, allowIndependentOverlap: true)
        worker.offer(end: 32_000)
        while firstMT == nil { await Task.yield() }
        worker.offer(end: 64_000)
        while draft == nil { await Task.yield() }
        worker.offer(end: 96_000)
        draft?.resume(returning: ASRResult(text: "Wrong draft.", language: .english, processingSeconds: 0.1, engineID: RecognitionCatalog.ultraID))
        firstMT?.resume(returning: TranslationResult(text: "First.", firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1))
        let result = await worker.finish()
        XCTAssertEqual(ranges, [0..<32_000, 32_000..<64_000, 32_000..<96_000])
        XCTAssertEqual(translated, ["First.", "Second and third."])
        XCTAssertEqual(result.sourceText, "First. Second and third.")
        XCTAssertEqual(result.committedSamples, 96_000)
    }

    func testUltraLookaheadCancellationJoinsBeforeIdle() async {
        var firstMT: CheckedContinuation<TranslationResult, Never>?
        var draft: CheckedContinuation<ASRResult, Never>?
        var published = false, idle = false
        let worker = RecordingPreviewCoordinator(source: .english, target: .russian,
            snapshot: { range in CapturedAudio(samples: [Float(range.lowerBound)]) },
            recognize: { audio, _ in
                if audio.samples[0] > 0 { return await withCheckedContinuation { draft = $0 } }
                return ASRResult(text: "First.", language: .english, processingSeconds: 0.1, engineID: RecognitionCatalog.ultraID)
            }, translate: { _, _, _ in await withCheckedContinuation { firstMT = $0 } },
            prepareSpeech: nil, publish: { _ in published = true }, allowIndependentOverlap: true)
        worker.offer(end: 32_000)
        while firstMT == nil { await Task.yield() }
        worker.offer(end: 64_000)
        while draft == nil { await Task.yield() }
        worker.cancel()
        firstMT?.resume(returning: TranslationResult(text: "Late.", firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1))
        let waiting = Task { await worker.waitForIdle(); idle = true }
        for _ in 0..<30 { await Task.yield() }
        XCTAssertFalse(idle)
        draft?.resume(returning: ASRResult(text: "Late draft.", language: .english, processingSeconds: 0.1, engineID: RecognitionCatalog.ultraID))
        await waiting.value
        let result = await worker.finish()
        XCTAssertTrue(idle)
        XCTAssertFalse(published)
        XCTAssertEqual(result.committedSamples, 0)
    }

    func testLookaheadNotUsedForWhisperOrAutomaticSource() async {
        for source: SpeechLanguage? in [.english, nil] {
            var firstMT: CheckedContinuation<TranslationResult, Never>?
            var ranges: [Range<Int>] = []
            let worker = RecordingPreviewCoordinator(source: source, target: .russian,
                snapshot: { range in ranges.append(range); return CapturedAudio(samples: [Float(range.lowerBound)]) },
                recognize: { audio, _ in ASRResult(text: audio.samples[0] == 0 ? "First." : "Second.", language: .english, processingSeconds: 0.1, engineID: source == nil ? RecognitionCatalog.ultraID : "whisper") },
                translate: { text, _, _ in
                    if text == "First." { return await withCheckedContinuation { firstMT = $0 } }
                    return TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1)
                }, prepareSpeech: nil, publish: { _ in }, allowIndependentOverlap: true)
            worker.offer(end: 32_000)
            while firstMT == nil { await Task.yield() }
            worker.offer(end: 64_000)
            for _ in 0..<30 { await Task.yield() }
            XCTAssertEqual(ranges, [0..<32_000])
            firstMT?.resume(returning: TranslationResult(text: "First.", firstTokenSeconds: nil, processingSeconds: 0.2, fragments: 1))
            let result = await worker.finish()
            XCTAssertEqual(ranges, [0..<32_000, 32_000..<64_000])
            XCTAssertEqual(result.committedSamples, 64_000)
        }
    }
}
