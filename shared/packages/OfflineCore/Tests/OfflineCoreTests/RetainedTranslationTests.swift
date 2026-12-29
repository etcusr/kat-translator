import XCTest
@testable import OfflineCore

private actor ResidencySpy: TranslationBackend {
    var loads = 0, frees = 0, calls = 0
    var readyCalls = 0
    var loaded = false
    var failLoad = false
    private var gate: CheckedContinuation<Void, Never>?
    private var loading: XCTestExpectation?
    func holdNextLoad(_ started: XCTestExpectation) { loading = started }
    private var entered: XCTestExpectation?
    func holdNextTranslation(_ started: XCTestExpectation) { entered = started }
    func resumeEngine() { gate?.resume(); gate = nil; entered = nil; loading = nil }

    func failNextLoad() { failLoad = true }
    func load(modelURL: URL) async throws {
        loads += 1
        if let loading {
            await withCheckedContinuation { gate = $0; loading.fulfill() }
        }
        if failLoad { failLoad = false; throw PipelineError.modelLoad }
        loaded = true
    }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        XCTAssertTrue(loaded); calls += 1
        if let entered {
            await withCheckedContinuation { gate = $0; entered.fulfill() }
        } else {
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        XCTAssertTrue(loaded, "Idle expiry must not unload during inference")
        return TranslationResult(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)
    }
    func translateReady(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                        progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                        completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult {
        readyCalls += 1
        return try await translateReadySequentially(texts: texts, source: source, target: target, progress: progress, completed: completed)
    }
    nonisolated func cancel() {}
    func unload() async { frees += 1; loaded = false }
    func counts() -> [Int] { [loads, frees, calls] }
}

final class RetainedTranslationTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/synthetic/model")
    func testPressureReleasesIdleWeightsOnceAndPreservesTheRoute() async throws {
        let spy = ResidencySpy()
        let backend = RetainedTranslationBackend(base: spy, idleSeconds: 300)
        try await backend.load(modelURL: url, model: .voxNexus)
        await backend.releaseIdleMemory()
        await backend.releaseIdleMemory()
        let idle = await spy.counts()
        XCTAssertEqual(idle, [1, 1, 0])
        let first = try await backend.translate(text: "first", source: .english, target: .russian)
        XCTAssertEqual(first.text, "first")
        let second = try await backend.translate(text: "second", source: .english, target: .russian)
        XCTAssertEqual(second.text, "second")
        let reloaded = await spy.counts()
        XCTAssertEqual(reloaded, [2, 1, 2])
        await backend.unload()
    }

    func testPressureDuringTranslationWaitsForIdleWithoutCancellingWork() async throws {
        let spy = ResidencySpy()
        let backend = RetainedTranslationBackend(base: spy, idleSeconds: 300)
        try await backend.load(modelURL: url)
        let started = expectation(description: "Translating")
        await spy.holdNextTranslation(started)
        let task = Task { try await backend.translate(text: "active", source: .english, target: .russian) }
        await fulfillment(of: [started], timeout: 2)
        await backend.releaseIdleMemory()
        let active = await spy.counts()
        XCTAssertEqual(active, [1, 0, 1])
        await spy.resumeEngine()
        let result = try await task.value
        XCTAssertEqual(result.text, "active")
        _ = try await backend.translate(text: "adjacent", source: .english, target: .russian)
        let second = await spy.counts()
        XCTAssertEqual(second, [1, 0, 2])
        for _ in 0..<90 {
            if await spy.counts()[1] == 1 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let expired = await spy.counts()
        XCTAssertEqual(expired, [1, 1, 2])
        await backend.unload()
    }

    func testReuseExpiryReloadAndExplicitUnload() async throws {
        let spy = ResidencySpy()
        let cache = RetainedTranslationBackend(base: spy, idleSeconds: 0.03)
        try await cache.load(modelURL: url, model: .index9B)
        let ready = try await cache.translateReady(texts: ["hello", "again"], source: .english, target: .russian,
            progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(ready.items.map(\.text), ["hello", "again"])
        let readyCalls = await spy.readyCalls; XCTAssertEqual(readyCalls, 1, "The retained wrapper must forward the opt-in method")
        let warm = await spy.counts(); XCTAssertEqual(warm, [1, 0, 2])
        try await Task.sleep(nanoseconds: 100_000_000)
        let idle = await spy.counts(); XCTAssertEqual(idle, [1, 1, 2])
        _ = try await cache.translate(text: "again", source: .english, target: .russian)
        let reloaded = await spy.counts(); XCTAssertEqual(reloaded, [2, 1, 3])
        await cache.unload()
        do { _ = try await cache.translate(text: "bad", source: .english, target: .russian); XCTFail("Explicit unload must forget selection") } catch {}
    }
    func testConfigureAndConcurrentRequestsDoNotUnloadActiveModel() async throws {
        let spy = ResidencySpy(), url = self.url
        let cache = RetainedTranslationBackend(base: spy, idleSeconds: 10)
        try await cache.load(modelURL: url, model: .index9B)
        async let a = cache.translateReady(texts: ["a"], source: .english, target: .russian, progress: { _, _ in }, completed: { _, _ in })
        async let b = cache.translate(text: "b", source: .english, target: .russian)
        try await Task.sleep(nanoseconds: 10_000_000)
        await cache.setIdleTimeout(0.02)
        _ = try await (a, b)
        let active = await spy.counts(); XCTAssertEqual(active, [1, 0, 2])
        try await Task.sleep(nanoseconds: 100_000_000)
        let idle = await spy.counts(); XCTAssertEqual(idle, [1, 1, 2])
        try await cache.load(modelURL: url, model: .index2B)
        _ = try await cache.translate(text: "new", source: .english, target: .russian)
        let switched = await spy.counts(); XCTAssertEqual(switched[0], 2)
        await cache.unload()
    }
    func testFailedReloadCanRecoverAndCancelledWaiterDoesNotRun() async throws {
        let spy = ResidencySpy()
        let backend = RetainedTranslationBackend(base: spy, idleSeconds: 0.02)
        try await backend.load(modelURL: url, model: .index9B)
        try await Task.sleep(nanoseconds: 80_000_000)
        await spy.failNextLoad()
        do { _ = try await backend.translate(text: "failure", source: .english, target: .russian); XCTFail("Load should fail") } catch {}
        await backend.setIdleTimeout(300)
        let active = Task { try await backend.translate(text: "active", source: .english, target: .russian) }
        try await Task.sleep(nanoseconds: 10_000_000)
        let queued = Task { try await backend.translateReady(texts: ["cancelled"], source: .english, target: .russian,
            progress: { _, _ in }, completed: { _, _ in }) }
        queued.cancel()
        _ = try await active.value
        do { _ = try await queued.value; XCTFail("Cancelled request must not run") } catch is CancellationError {} catch { XCTFail("Unexpected error") }
        let counts = await spy.counts(); XCTAssertEqual(counts[0], 3); XCTAssertEqual(counts[2], 1)
        await backend.unload()
    }
    func testCancelledNativeLoadReleasesContextAndClearsSelection() async throws {
        let spy = ResidencySpy(), url = self.url
        let backend = RetainedTranslationBackend(base: spy)
        let started = expectation(description: "Native load began")
        await spy.holdNextLoad(started)
        let load = Task { try await backend.load(modelURL: url) }
        await fulfillment(of: [started], timeout: 2)
        load.cancel()
        await spy.resumeEngine()
        do { try await load.value; XCTFail("Cancelled load was retained") }
        catch is CancellationError {}
        do {
            _ = try await backend.translate(text: "old", source: .english, target: .russian)
            XCTFail("Abandoned selection was reused")
        } catch PipelineError.modelLoad {}
        let counts = await spy.counts()
        XCTAssertEqual(counts, [1, 1, 0])
        try await backend.load(modelURL: url)
        let next = try await backend.translate(text: "new", source: .english, target: .russian)
        XCTAssertEqual(next.text, "new")
        await backend.unload()
    }

    func testCancelledWaitersFinishBeforeActiveTranslationAndDoNotBreakUnload() async throws {
        let spy = ResidencySpy(), url = self.url
        let backend = RetainedTranslationBackend(base: spy)
        try await backend.load(modelURL: url)
        let started = expectation(description: "Running translation owns the engine")
        await spy.holdNextTranslation(started)
        let active = Task { try await backend.translate(text: "active", source: .english, target: .russian) }
        await fulfillment(of: [started], timeout: 2)
        let cancelled = expectation(description: "Queue drains without waiting for the active translation")
        cancelled.expectedFulfillmentCount = 3
        let queued = (0..<3).map { request in
            Task {
                do {
                    switch request {
                    case 0:
                        try await backend.load(modelURL: url, model: .voxNexus)
                    case 1:
                        _ = try await backend.translateReady(texts: ["batch"], source: .english,
                            target: .russian, progress: { _, _ in }, completed: { _, _ in })
                    default:
                        _ = try await backend.translate(text: "pending", source: .english, target: .russian)
                    }
                    XCTFail("Cancelled work started")
                } catch is CancellationError { cancelled.fulfill() }
                catch { XCTFail("Unexpected error: \(error)") }
            }
        }
        try await Task.sleep(nanoseconds: 10_000_000)
        queued.forEach { $0.cancel() }
        await fulfillment(of: [cancelled], timeout: 2)
        let held = await spy.counts()
        XCTAssertEqual(held, [1, 0, 1])
        let cleanup = Task { await backend.unload() }
        cleanup.cancel()
        await spy.resumeEngine()
        let result = try await active.value
        XCTAssertEqual(result.text, "active")
        for task in queued { await task.value }
        await cleanup.value
        let final = await spy.counts()
        XCTAssertEqual(final, [1, 1, 1])
    }

    func testChangingModelReleasesPreviousAndSameSelectionReuses() async throws {
        let spy = ResidencySpy()
        let backend = RetainedTranslationBackend(base: spy, idleSeconds: 300)
        try await backend.load(modelURL: url, model: .index9B)
        try await backend.load(modelURL: url, model: .index9B)
        let same = await spy.counts(); XCTAssertEqual(same, [1, 0, 0])
        try await backend.load(modelURL: url, model: .index2B)
        let changed = await spy.counts(); XCTAssertEqual(changed, [2, 1, 0])
        await backend.unload()
    }
    func testChunkPlanPreservesEveryCharacterAndBudget() throws {
        for input in ["First sentence. Second sentence.\nThird line.\n\nNext paragraph.", String(repeating: "猫🙂", count: 40), "  leading and trailing  ", ""] {
            let chunks = try TranslationChunks.plan(input, limit: 17, count: { $0.count })
            XCTAssertEqual(chunks.joined(), input)
            XCTAssertTrue(chunks.allSatisfy { !$0.isEmpty && $0.count <= 17 })
        }
        XCTAssertThrowsError(try TranslationChunks.plan("x", limit: 1, count: { _ in 2 }))
    }
}
