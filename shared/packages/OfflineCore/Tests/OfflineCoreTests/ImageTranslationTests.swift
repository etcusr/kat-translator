import XCTest
@testable import OfflineCore

private actor CameraMT: TranslationBackend {
    var readyInputs: [[String]] = []
    var readySeconds: Double?
    func setReadySeconds(_ value: Double) { readySeconds = value }
    func translateReady(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                        progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                        completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult {
        readyInputs.append(texts)
        let result = try await translateReadySequentially(texts: texts, source: source, target: target, progress: progress, completed: completed)
        return TranslationReadyResult(items: result.items, processingSeconds: readySeconds ?? result.processingSeconds)
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage,
                   progress: @escaping @Sendable (TranslationProgress) -> Void) async throws -> TranslationResult {
        progressCallback = progress
        return try await translate(text: text, source: source, target: target)
    }
    var progressCallback: (@Sendable (TranslationProgress) -> Void)?
    func emitProgress(_ value: TranslationProgress) { progressCallback?(value) }
    var holdEveryRequest = false
    func holdRequests() { holdEveryRequest = true }
    var partial: (@Sendable (String) -> Void)?
    func emitPartial(_ text: String) { partial?(text) }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, progress: @escaping @Sendable (TranslationProgress) -> Void, partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        self.progressCallback = progress
        self.partial = partial
        return try await translate(text: text, source: source, target: target)
    }
    var documents: [TranslationDocument] = []
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage, document: TranslationDocument,
                   progress: @escaping @Sendable (TranslationProgress) -> Void, partial: @escaping @Sendable (String) -> Void) async throws -> TranslationResult {
        documents.append(document)
        return try await translate(text: text, source: source, target: target, progress: progress, partial: partial)
    }
    var inputs: [String] = []
    var targets: [SpeechLanguage] = []
    var models: [TranslationModel] = []
    var pending: CheckedContinuation<TranslationResult, Error>?
    var shouldWait = true
    var unloaded = false
    func load(modelURL: URL) async throws {}
    func load(modelURL: URL, model: TranslationModel) async throws { models.append(model) }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        inputs.append(source.rawValue + ":" + text); targets.append(target)
        if shouldWait || holdEveryRequest { return try await withCheckedThrowingContinuation { pending = $0 } }
        return TranslationResult(text: "translated " + text, firstTokenSeconds: nil, processingSeconds: 0.25, fragments: 1)
    }
    func finish() { shouldWait = false; pending?.resume(returning: TranslationResult(text: "old translation", firstTokenSeconds: nil, processingSeconds: 0.25, fragments: 1)); pending = nil }
    func fail(_ error: Error) { shouldWait = false; pending?.resume(throwing: error); pending = nil }
    var waiting: Bool { pending != nil }
    nonisolated func cancel() {}
    func unload() async { unloaded = true }
}
@MainActor final class ImageTranslationTests: XCTestCase {


    private var captionBlocks: [ImageTextBlock] {
        [ImageTextBlock(text: "Travel News 15h", box: .init(x: 0.02, y: 0.02, width: 0.20, height: 0.03)),
         ImageTextBlock(text: "THE FIRST FLIGHT", box: .init(x: 0.2, y: 0.12, width: 0.60, height: 0.06)),
         ImageTextBlock(text: "THE LAST TRAIN", box: .init(x: 0.22, y: 0.5, width: 0.56, height: 0.07))]
    }

    func testCaptionGroupRejectsLostLinesMovedNumbersAndUnsupportedLayouts() throws {
        let group = try XCTUnwrap(ImageCaptionGroup(captionBlocks))
        XCTAssertEqual(group.input, "Travel News 15h\nThe first flight\nThe last train")
        XCTAssertEqual(group.aligned("Новости 15 ч\nПервый рейс\nПоследний поезд"),
                       ["Новости 15 ч", "ПЕРВЫЙ РЕЙС", "ПОСЛЕДНИЙ ПОЕЗД"])
        XCTAssertNil(group.aligned("Новости 15 ч\nПервый рейс и последний поезд"))
        XCTAssertNil(group.aligned("Новости\nПервый рейс 15 ч\nПоследний поезд"))
        XCTAssertNil(group.aligned("Новости 15 ч\n\nПоследний поезд"))
        XCTAssertNil(group.aligned("Новости 15 ч\nПервый рейс\nПервый рейс"))
        XCTAssertNil(ImageCaptionGroup(Array(captionBlocks.reversed())))
        XCTAssertNil(ImageCaptionGroup(captionBlocks + [captionBlocks[1]]))
    }

    func testCaptionGroupPreservesBoxesAndDoesNotLeakAcrossScenes() async throws {
        let backend = CameraMT()
        await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/synthetic"))
        session.submit(captionBlocks, source: .english, target: .russian, contextualCaptions: true)
        await session.waitForIdle()
        XCTAssertTrue(session.complete)
        XCTAssertEqual(session.translated.map(\.original), captionBlocks.map(\.text))
        XCTAssertEqual(session.translated.map(\.box), captionBlocks.map(\.box))
        let first = await backend.inputs
        XCTAssertEqual(first, ["en:Travel News 15h\nThe first flight\nThe last train"])
        session.submit(captionBlocks, source: .english, target: .russian)
        await session.waitForIdle()
        let all = await backend.inputs
        XCTAssertEqual(all.count, 4)
        XCTAssertEqual(session.translated.last?.translation, "translated THE LAST TRAIN")
        await session.close()
    }

    func testSupersededCaptionGroupCannotFillNewImage() async {
        let backend = CameraMT()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/synthetic"))
        session.submit(captionBlocks, source: .english, target: .russian, contextualCaptions: true)
        while !(await backend.waiting) { await Task.yield() }
        session.submit([captionBlocks[1]], source: .english, target: .spanish)
        await backend.finish()
        await session.waitForIdle()
        XCTAssertTrue(session.complete)
        XCTAssertEqual(session.translated.map(\.translation), ["translated THE FIRST FLIGHT"])
        let targets = await backend.targets
        XCTAssertEqual(targets, [.russian, .spanish])
        await session.close()
    }

    func testCaptionContextIsOptInAndIndexOnly() async {
        let backend = CameraMT()
        await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/synthetic"), model: .voxNexus)
        session.submit(captionBlocks, source: .english, target: .russian, contextualCaptions: true)
        await session.waitForIdle()
        let requests = await backend.inputs
        XCTAssertEqual(requests, captionBlocks.map { "en:" + $0.text })
        await session.close()
    }

    func testCaptionGroupFallsBackAfterTranslationFailure() async {
        let backend = CameraMT()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/synthetic"))
        session.submit(captionBlocks, source: .english, target: .russian, contextualCaptions: true)
        while !(await backend.waiting) { await Task.yield() }
        await backend.fail(PipelineError.inference)
        await session.waitForIdle()
        XCTAssertTrue(session.complete)
        XCTAssertNil(session.error)
        XCTAssertEqual(session.translated.map(\.translation), captionBlocks.map { "translated " + $0.text })
        await session.close()
    }

    func testDenseDisplayKeepsFirstExactDuplicateAndIndependentPositions() async {
        let session = ImageTranslationSession(backend: CameraMT())
        let boxes = (0..<80).map { i in ImageTextBox(x: Double(i % 10)/10, y: Double(i / 10)/10, width: 0.05, height: 0.05) }
        var translated = boxes.enumerated().map { i, box in TranslatedImageBlock(original: "Same label", translation: "Result \(i)", box: box) }
        translated.append(.init(original: "Same label", translation: "Later exact duplicate", box: boxes[0]))
        session.acceptPlanImage(.init(language: .english, blocks: translated), target: .russian, seconds: 0.5)
        XCTAssertEqual(session.displayedBlocks.map(\.translation), (0..<80).map { "Result \($0)" } + ["Result 0"])
        XCTAssertEqual(session.displayedBlocks.map(\.box), translated.map(\.box))
        XCTAssertEqual(session.translated.last?.translation, "Later exact duplicate")
        XCTAssertTrue(session.complete)
        await session.close(preservingResult: true)
        XCTAssertEqual(session.displayedBlocks.last?.translation, "Result 0")
        session.clearScene()
        XCTAssertTrue(session.displayedBlocks.isEmpty)
        session.acceptPlanImage(.init(language: .english, blocks: [.init(original: "New", translation: "New result", box: boxes[0])]), target: .russian, seconds: 0.1)
        XCTAssertEqual(session.displayedBlocks.map(\.translation), ["New result"])
    }

    func testDocumentContextAcrossBlocksAndNoCacheFromDifferentScene() async throws {
        let backend = CameraMT(); await backend.finish()
        let session = ImageTranslationSession(backend: RetainedTranslationBackend(base: backend))
        await session.prepare(URL(fileURLWithPath: "/synthetic"))
        session.usesDocumentContext = true
        let blocks = [ImageTextBlock(text: "Насос работает.", box: .init(x: 0, y: 0, width: 1, height: 0.2)),
                      ImageTextBlock(text: "Проверка насоса.", box: .init(x: 0, y: 0.3, width: 1, height: 0.2))]
        session.submit(blocks, source: .russian, target: .english)
        await session.waitForIdle()
        var docs = await backend.documents
        XCTAssertEqual(docs.count, 2)
        XCTAssertEqual(docs[0].id, docs[1].id)
        XCTAssertEqual(docs[0].text, "Насос работает.\n\nПроверка насоса.")
        session.submit(blocks, source: .russian, target: .english)
        await session.waitForIdle()
        docs = await backend.documents
        XCTAssertEqual(docs.count, 4)
        XCTAssertNotEqual(docs[0].id, docs[2].id)
        session.usesDocumentContext = false
        session.submit(blocks, source: .russian, target: .english)
        await session.waitForIdle()
        let finalDocs = await backend.documents
        XCTAssertEqual(finalDocs.count, 4, "Disabled option uses the original overload")
        XCTAssertTrue(session.complete)
        await session.close()
    }

    func testUnchangedLiveFramesRetainProgressAndLabelsButMovedBoxesUpdate() async {
        let backend = CameraMT()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        let page = [block("café"), block("café", x: 0.5), block("Exit")]
        func submit(_ lines: [ImageTextBlock], seconds: Double = 0.1) {
            session.submitLiveFrame(lines, source: .english, target: .russian, recognitionSeconds: seconds)
        }
        submit(page)
        while !(await backend.waiting) { await Task.yield() }
        func report(_ value: Int) async {
            await backend.emitProgress(.init(completedCharacters: value, totalCharacters: 4, completedParts: 0, totalParts: 1, revision: value))
            for _ in 0..<20 { await Task.yield() }
        }
        await report(2)
        XCTAssertEqual(session.progress?.completedCharacters, 4)
        let revision = session.progress?.revision
        submit(page)
        await report(2)
        XCTAssertEqual(session.progress?.revision, revision)
        await report(3)
        XCTAssertEqual(session.progress?.completedCharacters, 6)
        await backend.finish()
        await session.waitForIdle()
        XCTAssertTrue(session.complete)
        submit(page, seconds: 0.8)
        XCTAssertEqual(session.timing?.recognitionSeconds, 0.1)
        XCTAssertEqual(session.translated.count, 3)
        submit([block("Exit", x: 0.3)], seconds: 0.5)
        XCTAssertEqual(session.translated.first?.box.x, 0.3)
        XCTAssertEqual(session.timing?.recognitionSeconds, 0.5)
        let calls = await backend.inputs
        XCTAssertEqual(calls, ["en:café", "en:Exit"])
        await session.close()
    }

    func testWholeImageProgressSurvivesLocalChunkResetsAndCachedBlocks() async throws {
        for model in [TranslationModel.index9B, .voxNexus] {
            let backend = CameraMT(); await backend.holdRequests()
            let session = ImageTranslationSession(backend: backend)
            await session.prepare(URL(fileURLWithPath: "/fixture"), model: model)
            session.submit([block("aaaa"), block("bbbbbbbbbbbb", x: 0.5)], source: .english, target: .russian)
            while !(await backend.waiting) { await Task.yield() }
            XCTAssertEqual(session.progress?.totalCharacters, 16)
            XCTAssertEqual(session.progress?.totalParts, 2)
            await backend.emitProgress(.init(completedCharacters: 2, totalCharacters: 4, completedParts: 1, totalParts: 2, revision: 1))
            for _ in 0..<20 { await Task.yield() }
            XCTAssertEqual(session.progress?.completedCharacters, 2)
            XCTAssertEqual(session.progress?.completedParts, 0, "Inner chunks are not image blocks")
            await backend.finish()
            while await backend.inputs.count < 2 { await Task.yield() }
            for _ in 0..<20 where session.progress?.completedCharacters != 4 { await Task.yield() }
            XCTAssertEqual(session.progress?.completedCharacters, 4, "Do not hide progress between blocks")
            await backend.emitProgress(.init(completedCharacters: 0, totalCharacters: 12, completedParts: 0, totalParts: 1, revision: 0))
            for _ in 0..<20 { await Task.yield() }
            XCTAssertEqual(session.progress?.completedCharacters, 4, "Next local request must not reset global progress")
            XCTAssertEqual(session.progress?.completedParts, 1)
            await backend.emitProgress(.init(completedCharacters: 6, totalCharacters: 12, completedParts: 1, totalParts: 2, revision: 1))
            for _ in 0..<20 { await Task.yield() }
            XCTAssertEqual(session.progress?.completedCharacters, 10)
            await backend.emitProgress(.init(completedCharacters: 0, totalCharacters: 12, completedParts: 0, totalParts: 3, revision: 2))
            for _ in 0..<20 { await Task.yield() }
            XCTAssertEqual(session.progress?.completedCharacters, 10, "Retries must not rewind progress")
            await backend.finish(); await session.waitForIdle()
            XCTAssertTrue(session.complete)
            session.submit([block("aaaa"), block("cccccccccccc", x: 0.5)], source: .english, target: .russian)
            while !(await backend.waiting) { await Task.yield() }
            XCTAssertEqual(session.progress?.completedCharacters, 4, "Cached work counts immediately")
            XCTAssertEqual(session.progress?.totalCharacters, 16)
            session.clearScene()
            await backend.emitProgress(.init(completedCharacters: 12, totalCharacters: 12, completedParts: 1, totalParts: 1, revision: 1))
            for _ in 0..<20 { await Task.yield() }
            XCTAssertNil(session.progress, "Old callbacks must not revive a cleared scene")
            await backend.finish(); await session.waitForIdle(); await session.close()
        }
    }

    func testImagePartialsNeverBecomeCompletedOrCachedAndIgnoreLateCallbacks() async {
        let backend = CameraMT()
        let active = ImageTranslationSession(backend: backend)
        active.showsTranslationPartials = true
        await active.prepare(URL(fileURLWithPath: "/fixture"))
        active.submit([block("first")], source: .english, target: .russian)
        while !(await backend.waiting) { await Task.yield() }
        await backend.emitPartial("unfinished")
        for _ in 0..<100 { if active.partialTranslation != nil { break }; await Task.yield() }
        XCTAssertEqual(active.displayedBlocks.map(\.translation), ["unfinished"])
        XCTAssertTrue(active.translated.isEmpty)
        XCTAssertFalse(active.complete)
        active.clearScene()
        await backend.emitPartial("late")
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(active.displayedBlocks.isEmpty)
        XCTAssertNil(active.partialTranslation)
        await backend.finish(); await active.waitForIdle()
        active.submit([block("second")], source: .english, target: .russian)
        await active.waitForIdle()
        XCTAssertTrue(active.complete)
        await backend.emitPartial("too late")
        for _ in 0..<10 { await Task.yield() }
        XCTAssertNil(active.partialTranslation)
        await active.close(preservingResult: true)
        XCTAssertEqual(active.displayedBlocks.map(\.translation), active.translated.map(\.translation))
        XCTAssertFalse(active.displayedBlocks.isEmpty)
    }

    func testStructuredReadingOrderReachesTranslatorAndCopyTextWithoutChangingBoxes() async throws {
        let backend = CameraMT(); await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/synthetic"))
        let lines = [0.03, 0.55].flatMap { x in
            (0..<3).map { i in
                ImageTextBlock(text: "\(x)-\(i)", box: ImageTextBox(x: x, y: 0.1 + Double(i) * 0.1, width: 0.3, height: 0.04))
            }
        }
        let rowMajor = lines.sorted { $0.box.y == $1.box.y ? $0.box.x < $1.box.x : $0.box.y < $1.box.y }
        let ordered = try XCTUnwrap(ImageTextLayout.structuredBlocks(rowMajor, order: .columns))
        XCTAssertEqual(ordered, lines)
        session.submit(ordered, source: .english, target: .russian)
        await session.waitForIdle()
        XCTAssertTrue(session.complete)
        let calls = await backend.inputs
        XCTAssertEqual(calls, lines.map { "en:" + $0.text })
        XCTAssertEqual(session.translated.map(\.original), lines.map(\.text))
        XCTAssertEqual(session.translated.map(\.box), lines.map(\.box))
        XCTAssertEqual(ImageTextLayout.plainText(session.translated), lines.map { "translated " + $0.text }.joined(separator: "\n\n"))
        await session.close()
    }

    func testReconstructedParagraphReachesTranslatorAsOneRequest() async {
        let backend = CameraMT(); await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        let rows = [ImageTextBlock(text: "A company builds housing,", box: ImageTextBox(x: 0.02, y: 0.3, width: 0.9, height: 0.18)),
                    ImageTextBlock(text: "community and technology.", box: ImageTextBox(x: 0.02, y: 0.5, width: 0.9, height: 0.18))]
        session.submit(ImageTextLayout.paragraphs(rows), source: .english, target: .russian)
        await session.waitForIdle()
        XCTAssertTrue(session.complete)
        XCTAssertEqual(session.translated.map(\.original), ["A company builds housing, community and technology."])
        let inputs = await backend.inputs
        XCTAssertEqual(inputs, ["en:A company builds housing, community and technology."])
        await session.close()
    }

    func testImageTimingSumsCurrentTranslationWorkAndClearsForNewScene() async {
        let backend = CameraMT(); await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        XCTAssertNil(session.timing)
        session.submit([block("first"), block("second", x: 0.5)], source: .english, target: .russian, recognitionSeconds: 0.1)
        await session.waitForIdle()
        XCTAssertEqual(session.timing?.recognitionSeconds, 0.1)
        XCTAssertEqual(session.timing?.translationSeconds, 0.5)
        session.submit([block("first"), block("second", x: 0.5)], source: .english, target: .russian, recognitionSeconds: 0.2)
        await session.waitForIdle()
        XCTAssertEqual(session.timing?.recognitionSeconds, 0.2)
        XCTAssertEqual(session.timing?.translationSeconds, 0, "Cached translations do not run inference again")
        await session.close(preservingResult: true)
        XCTAssertNotNil(session.timing)
        session.clearScene()
        XCTAssertNil(session.timing)
    }

    func testImageTimingIgnoresWorkFromSupersededScene() async {
        let backend = CameraMT()
        // A controllable backend keeps the first scene in flight while it is replaced.
        let active = ImageTranslationSession(backend: backend)
        await active.prepare(URL(fileURLWithPath: "/fixture"))
        active.submit([block("old")], source: .english, recognitionSeconds: 9)
        while !(await backend.waiting) { await Task.yield() }
        active.submit([block("new")], source: .english, recognitionSeconds: 0.2)
        await backend.finish(); await active.waitForIdle()
        XCTAssertEqual(active.timing?.recognitionSeconds, 0.2)
        XCTAssertEqual(active.timing?.translationSeconds, 0.25)
        await active.close()
    }

    func testSupersededImageFailureCannotBlockNextImport() async {
        for failure: Error in [PipelineError.inference, CancellationError()] {
            let backend = CameraMT()
            let session = ImageTranslationSession(backend: backend)
            await session.prepare(URL(fileURLWithPath: "/fixture"))
            session.submit([block("previous")], source: .english)
            while !(await backend.waiting) { await Task.yield() }
            session.clearScene()
            session.submit([block("current")], source: .english)
            await backend.fail(failure)
            await session.waitForIdle()
            XCTAssertNil(session.error)
            XCTAssertTrue(session.complete)
            XCTAssertEqual(session.translated.map(\.translation), ["translated current"])
            await session.close()
        }
    }

    func testCompletedReplacementImageDoesNotRunAnExtraRequest() async {
        let backend = CameraMT()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        session.submit([block("previous")], source: .english)
        while !(await backend.waiting) { await Task.yield() }
        session.submit([block("current")], source: .english, target: .english)
        await backend.finish()
        await session.waitForIdle()
        XCTAssertEqual(session.translated.map(\.translation), ["current"])
        let inputs = await backend.inputs
        XCTAssertEqual(inputs, ["en:previous"])
        await session.close()
    }

    func testLargePageKeepsAllLabelsAndReleasesOldestAfterClear() async {
        let backend = CameraMT()
        await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        let page = (0..<264).map { block("label-\($0)") }
        session.submit(page, source: .english)
        await session.waitForIdle()
        XCTAssertTrue(session.complete)
        XCTAssertEqual(session.translated.count, page.count)
        session.clearScene()
        session.submit([page[0], page[263]], source: .english)
        await session.waitForIdle()
        let inputs = await backend.inputs
        XCTAssertEqual(inputs.count, page.count + 1)
        XCTAssertEqual(inputs.last, "en:label-0")
        XCTAssertTrue(session.complete)
        await session.close()
    }

    func testAlreadyInTargetLanguageDoesNotRunTranslation() async {
        let backend = CameraMT(); await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        session.submit([block("Hello")], source: .english, target: .english)
        await session.waitForIdle()
        XCTAssertTrue(session.complete)
        XCTAssertEqual(session.translated.map(\.translation), ["Hello"])
        let inputs = await backend.inputs
        XCTAssertTrue(inputs.isEmpty)
        await session.close()
    }
    func testVoxChecksOnlyCompletedLocalScenes() async {
        let backend = CameraMT()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"), model: .voxNexus)
        session.submit([block("Room 208")], source: .english, target: .russian)
        XCTAssertTrue(session.review.isEmpty)
        while !(await backend.waiting) { await Task.yield() }
        await backend.finish()
        await session.waitForIdle()
        XCTAssertEqual(session.review, [.figures])
        session.acceptPlanImage(.init(language: .english, blocks: session.translated), target: .russian, seconds: 1)
        XCTAssertTrue(session.review.isEmpty)
        session.clearScene()
        XCTAssertTrue(session.review.isEmpty)
        await session.close()
    }

    func testCameraPassesSelectedModelAndCanSwitchAfterClosing() async {
        let backend = CameraMT(), url = URL(fileURLWithPath: "/fixture")
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(url, model: .index9B)
        XCTAssertTrue(session.ready)
        await session.close()
        await session.prepare(url, model: .gemma4B)
        let models = await backend.models
        XCTAssertEqual(models, [.index9B, .gemma4B])
    }

    func testResultSurvivesModelUnloadUntilExplicitClear() async {
        let backend = CameraMT(); await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        session.submit([block("hello")], source: .english, target: .russian)
        await session.waitForIdle()
        let result = session.translated.map(\.translation)
        await session.close(preservingResult: true)
        XCTAssertFalse(session.ready)
        XCTAssertTrue(session.complete)
        XCTAssertEqual(session.translated.map(\.translation), result)
        let unloaded = await backend.unloaded; XCTAssertTrue(unloaded)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        XCTAssertEqual(session.translated.map(\.translation), result)
        session.clearScene()
        XCTAssertTrue(session.translated.isEmpty); XCTAssertFalse(session.complete)
        await session.close()
    }
    private func block(_ text: String, x: Double = 0) -> ImageTextBlock {
        ImageTextBlock(text: text, box: ImageTextBox(x: x, y: 0.2, width: 0.4, height: 0.1))
    }
    func testLatestSceneNeverGetsOldLabelsAndRepeatedTextUsesCache() async {
        for model in [TranslationModel.index9B, .voxNexus] {
            let backend = CameraMT(); let session = ImageTranslationSession(backend: backend)
            await session.prepare(URL(fileURLWithPath: "/fixture"), model: model)
            session.submit([block("old")], source: .english)
            while !(await backend.waiting) { await Task.yield() }
            session.submit([block("new")], source: .english)
            XCTAssertTrue(session.translated.isEmpty)
            await backend.finish(); await session.waitForIdle()
            XCTAssertEqual(session.translated.map(\.translation), ["translated new"])
            session.submit([block("new", x: 0.5)], source: .english)
            await session.waitForIdle()
            let inputs = await backend.inputs
            XCTAssertEqual(inputs, ["en:old", "en:new"])
            XCTAssertEqual(session.translated.first?.box.x, 0.5)
            session.clearScene(); XCTAssertTrue(session.translated.isEmpty)
        }
    }
    func testLanguageChangeDoesNotReuseOppositeTranslation() async {
        let backend = CameraMT(); await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        session.submit([block("text")], source: .english); await session.waitForIdle()
        session.submit([block("text")], source: .russian); await session.waitForIdle()
        let inputs = await backend.inputs
        XCTAssertEqual(inputs, ["en:text", "ru:text"])
        XCTAssertTrue(session.complete)
    }
    func testCloseWaitsForNativeWorkAndDoesNotPublishItsResult() async {
        for model in [TranslationModel.index9B, .voxNexus] {
            let backend = CameraMT(); let session = ImageTranslationSession(backend: backend)
            await session.prepare(URL(fileURLWithPath: "/fixture"), model: model)
            session.submit([block("old")], source: .english)
            while !(await backend.waiting) { await Task.yield() }
            let closing = Task { await session.close() }
            for _ in 0..<20 { await Task.yield() }
            let early = await backend.unloaded
            XCTAssertFalse(early)
            await backend.finish(); await closing.value
            XCTAssertTrue(session.translated.isEmpty); XCTAssertFalse(session.ready)
        }
    }
    func testTargetChangeInvalidatesCameraCache() async {
        let backend = CameraMT(); await backend.finish()
        let session = ImageTranslationSession(backend: backend)
        await session.prepare(URL(fileURLWithPath: "/fixture"))
        session.submit([block("hello")], source: .english, target: .french); await session.waitForIdle()
        session.submit([block("hello")], source: .english, target: .japanese); await session.waitForIdle()
        let targets = await backend.targets
        XCTAssertEqual(targets, [.french, .japanese])
        XCTAssertTrue(session.complete)
    }
    func testBoxesClipToImageWithoutNegativeArea() {
        let b = ImageTextBox(x: -0.1, y: 0.9, width: 0.5, height: 0.4)
        XCTAssertEqual(b.x, 0); XCTAssertEqual(b.width, 0.4, accuracy: 0.00001)
        XCTAssertEqual(b.height, 0.1, accuracy: 0.00001)
    }
}
