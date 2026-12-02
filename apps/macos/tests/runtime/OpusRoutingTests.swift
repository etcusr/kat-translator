import XCTest
import OfflineCore
@testable import Kat_translator

private final class TranslationRouteSpy: TranslationBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []
    private func append(_ value: String) { lock.lock(); defer { lock.unlock() }; calls.append(value) }
    var recorded: [String] { lock.lock(); defer { lock.unlock() }; return calls }
    func load(modelURL: URL) async throws { append("load") }
    func translate(text: String, source: SpeechLanguage, target: SpeechLanguage) async throws -> TranslationResult {
        append("translate"); return .init(text: text, firstTokenSeconds: nil, processingSeconds: 0, fragments: 1)
    }
    func translateReady(texts: [String], source: SpeechLanguage, target: SpeechLanguage,
                        progress: @escaping @Sendable (Int, TranslationProgress) -> Void,
                        completed: @escaping @Sendable (Int, TranslationReadyItem) -> Void) async throws -> TranslationReadyResult {
        append("ready")
        return TranslationReadyResult(items: texts.map { TranslationReadyItem(text: $0, fragments: 1) }, processingSeconds: 0)
    }
    func cancel() { append("cancel") }
    func unload() async { append("unload") }
}

final class OpusRoutingTests: XCTestCase {
    func testSwitchingRoutesTranslationAndUnloadsPreviousEngine() async throws {
        let llama = TranslationRouteSpy(), opus = TranslationRouteSpy()
        let router = RoutedTranslationBackend(llama: llama, opus: opus)
        try await router.load(modelURL: URL(fileURLWithPath: "/test/opus"), model: .opusBig)
        _ = try await router.translate(text: "Test", source: .english, target: .russian)
        XCTAssertEqual(opus.recorded.filter { $0 == "translate" }.count, 1)
        XCTAssertFalse(llama.recorded.contains("translate"))
        let ready = try await router.translateReady(texts: ["One.", "Two."], source: .english, target: .russian,
            progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(ready.items.map(\.text), ["One.", "Two."])
        XCTAssertEqual(opus.recorded.filter { $0 == "ready" }.count, 1)
        XCTAssertEqual(opus.recorded.filter { $0 == "translate" }.count, 1, "Routing must preserve the batch method")
        try await router.load(modelURL: URL(fileURLWithPath: "/test/index"), model: .index9B)
        _ = try await router.translate(text: "Test", source: .english, target: .russian)
        XCTAssertEqual(llama.recorded.filter { $0 == "translate" }.count, 1)
        XCTAssertEqual(opus.recorded.filter { $0 == "unload" }.count, 2)
        await router.unload()
        XCTAssertEqual(llama.recorded.last, "unload"); XCTAssertEqual(opus.recorded.last, "unload")
    }
}


private final class OpusStoreHandle {
    let id: Int
    let key: OpusDirectionKey
    var prepared = false
    var freed = false
    init(id: Int, key: OpusDirectionKey) { self.id = id; self.key = key }
}

private final class OpusStoreFixture {
    enum Failure: Error { case usedUnpreparedOrFreedHandle }
    private var nextID = 0
    private(set) var alive: [Int: OpusStoreHandle] = [:]
    private(set) var peak = 0
    private(set) var freed: [Int] = []

    func open(_ key: OpusDirectionKey) -> OpusStoreHandle {
        nextID += 1
        let value = OpusStoreHandle(id: nextID, key: key)
        alive[value.id] = value
        peak = max(peak, alive.count)
        return value
    }
    func prepare(_ value: OpusStoreHandle) { value.prepared = true }
    func free(_ value: OpusStoreHandle) {
        XCTAssertNotNil(alive.removeValue(forKey: value.id), "A context must be freed exactly once")
        XCTAssertFalse(value.freed)
        value.freed = true
        freed.append(value.id)
    }
    func output(_ value: OpusStoreHandle, marker: String = "") throws -> String {
        guard value.prepared, !value.freed, alive[value.id] != nil else { throw Failure.usedUnpreparedOrFreedHandle }
        return "\(value.key.canonicalRoot)|\(value.key.packageID)|\(value.key.direction)|\(value.key.receiptSHA256)|\(marker)"
    }
}

private func opusCacheKey(_ name: String, generation: UInt64 = 1, root: String = "/fixtures/one",
                          package: String? = nil, direction: String? = nil, receipt: String = "receipt-v1") -> OpusDirectionKey {
    OpusDirectionKey(generation: generation, canonicalRoot: root, packageID: package ?? name,
                     direction: direction ?? name, receiptSHA256: receipt)
}

extension OpusRoutingTests {
    func testDirectionLRURetainsPreparedOutputsAndNeverCreatesThirdContext() throws {
        for capacity in [1, 2] {
            let fixture = OpusStoreFixture()
            let store = OpusDirectionStore<OpusStoreHandle>(capacity: capacity, recordEvents: true, free: fixture.free)
            var ids: [Int] = []
            for name in ["A", "B", "A", "C", "B"] {
                let key = opusCacheKey(name)
                let handle = try store.acquire(key: key, create: { fixture.open(key) }, prepare: fixture.prepare)
                ids.append(handle.id)
                XCTAssertEqual(try fixture.output(handle), "/fixtures/one|\(name)|\(name)|receipt-v1|")
                store.release()
            }
            let snapshot = store.snapshot
            XCTAssertEqual(ids, capacity == 2 ? [1, 2, 1, 3, 4] : [1, 2, 3, 4, 5])
            XCTAssertEqual(snapshot.creates, capacity == 2 ? 4 : 5)
            XCTAssertEqual(snapshot.prepareCalls, snapshot.creates)
            XCTAssertEqual(snapshot.prepareSuccesses, snapshot.creates)
            XCTAssertEqual(snapshot.cacheHits, capacity == 2 ? 1 : 0)
            XCTAssertEqual(snapshot.peakLiveContexts, capacity)
            XCTAssertEqual(fixture.peak, capacity, "The bound includes the provisional handle before prepare")
            if capacity == 2 {
                XCTAssertEqual(snapshot.events.filter { $0.kind == "evict" }.compactMap { $0.key?.packageID }, ["B", "A"])
                let firstEvictionFree = try XCTUnwrap(snapshot.events.firstIndex { $0.kind == "free" && $0.contextID == 2 })
                let thirdCreate = try XCTUnwrap(snapshot.events.firstIndex { $0.kind == "create" && $0.contextID == 3 })
                XCTAssertLessThan(firstEvictionFree, thirdCreate)
            }
            store.removeAll(reason: "test_unload")
            XCTAssertEqual(store.snapshot.liveContexts, 0)
            XCTAssertEqual(store.snapshot.frees, store.snapshot.creates)
            XCTAssertTrue(fixture.alive.isEmpty)
        }
    }

    func testFailedPreparationDoesNotBecomeAHitOrDestroyUnrelatedWarmDirection() throws {
        let fixture = OpusStoreFixture()
        let store = OpusDirectionStore<OpusStoreHandle>(capacity: 2, recordEvents: true, free: fixture.free)
        let a = opusCacheKey("A"), b = opusCacheKey("B")
        let first = try store.acquire(key: a, create: { fixture.open(a) }, prepare: fixture.prepare)
        store.release()
        XCTAssertThrowsError(try store.acquire(key: b, create: { fixture.open(b) }, prepare: { _ in throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(store.snapshot.liveContexts, 1)
        XCTAssertEqual(store.snapshot.prepareSuccesses, 1)
        XCTAssertEqual(fixture.freed, [2])
        let recovered = try store.acquire(key: a, create: { fixture.open(a) }, prepare: fixture.prepare)
        XCTAssertEqual(recovered.id, first.id)
        XCTAssertFalse(try fixture.output(recovered).isEmpty)
        store.release()
        let newB = try store.acquire(key: b, create: { fixture.open(b) }, prepare: fixture.prepare)
        XCTAssertEqual(newB.id, 3)
        XCTAssertFalse(try fixture.output(newB).isEmpty)
        store.release()
        XCTAssertEqual(store.snapshot.prepareCalls, 3)
        XCTAssertEqual(store.snapshot.prepareSuccesses, 2)
        XCTAssertEqual(store.snapshot.cacheHits, 1)
        store.removeAll(reason: "test_unload")
        XCTAssertEqual(Set(fixture.freed), Set([1, 2, 3]))
    }

    func testDirectionIdentityChangesCannotReuseStalePreparedWeights() throws {
        let fixture = OpusStoreFixture()
        let store = OpusDirectionStore<OpusStoreHandle>(capacity: 2, recordEvents: true, free: fixture.free)
        let keys = [
            opusCacheKey("A"),
            opusCacheKey("A", receipt: "receipt-v2"),
            opusCacheKey("A", root: "/fixtures/two", receipt: "receipt-v2"),
            opusCacheKey("A", root: "/fixtures/two", package: "other-package", receipt: "receipt-v2"),
            opusCacheKey("A", root: "/fixtures/two", package: "other-package", direction: "reverse", receipt: "receipt-v2"),
            opusCacheKey("A", generation: 2, root: "/fixtures/two", package: "other-package", direction: "reverse", receipt: "receipt-v2")
        ]
        for (index, key) in keys.enumerated() {
            let value = try store.acquire(key: key, create: { fixture.open(key) }, prepare: fixture.prepare)
            XCTAssertEqual(value.id, index + 1)
            XCTAssertEqual(try fixture.output(value), "\(key.canonicalRoot)|\(key.packageID)|\(key.direction)|\(key.receiptSHA256)|")
            store.release()
        }
        let sameWeights = try XCTUnwrap(keys.last)
        let value = try store.acquire(key: sameWeights, create: { fixture.open(sameWeights) }, prepare: fixture.prepare)
        XCTAssertTrue(try fixture.output(value, marker: ">>rus<<").hasSuffix(">>rus<<"))
        store.release()
        let markerChange = try store.acquire(key: sameWeights, create: { fixture.open(sameWeights) }, prepare: fixture.prepare)
        XCTAssertEqual(markerChange.id, value.id, "Target markers share the already prepared model")
        XCTAssertTrue(try fixture.output(markerChange, marker: ">>ukr<<").hasSuffix(">>ukr<<"))
        store.release()
        XCTAssertEqual(store.snapshot.creates, keys.count)
        XCTAssertEqual(store.snapshot.peakLiveContexts, 2)
        store.removeAll(reason: "test_model_switch")
        XCTAssertTrue(fixture.alive.isEmpty)
    }

    func testPressureKeepsActiveOutputAndTrimsSpareThenIdleContextWithoutCancellation() throws {
        let fixture = OpusStoreFixture()
        let store = OpusDirectionStore<OpusStoreHandle>(capacity: 2, recordEvents: true, free: fixture.free)
        let latch = OpusPressureLatch()
        let a = opusCacheKey("A"), b = opusCacheKey("B")
        for key in [a, b] {
            _ = try store.acquire(key: key, create: { fixture.open(key) }, prepare: fixture.prepare)
            store.release()
        }
        let active = try store.acquire(key: a, create: { fixture.open(a) }, prepare: fixture.prepare)
        XCTAssertTrue(latch.receive(.critical, origin: "injected"))
        store.servicePressure(latch.checkpoint())
        XCTAssertEqual(store.snapshot.effectiveCapacity, 1)
        XCTAssertEqual(store.snapshot.activeContextID, active.id)
        XCTAssertEqual(store.snapshot.liveContexts, 1)
        XCTAssertEqual(fixture.freed, [2], "Only the inactive context may be freed while output is pending")
        XCTAssertFalse(try fixture.output(active).isEmpty, "Pressure must not cancel or invalidate the active request")
        store.release()
        XCTAssertEqual(store.snapshot.liveContexts, 0)
        XCTAssertEqual(fixture.freed, [2, 1])
        let pressuredNext = try store.acquire(key: b, create: { fixture.open(b) }, prepare: fixture.prepare)
        XCTAssertFalse(try fixture.output(pressuredNext).isEmpty)
        store.release()
        XCTAssertEqual(store.snapshot.liveContexts, 0, "Sustained pressure must not accumulate idle models")
        XCTAssertTrue(latch.receive(.normal, origin: "injected"))
        store.servicePressure(latch.checkpoint())
        XCTAssertEqual(store.snapshot.effectiveCapacity, 2)
        XCTAssertEqual(store.snapshot.liveContexts, 0, "Normal does not prefetch weights")
        XCTAssertEqual(store.snapshot.systemPressureEvents, 0)
        XCTAssertEqual(store.snapshot.injectedPressureEvents, 2)
    }

    func testCoalescedWarningThenNormalStillTrimsIdleCache() throws {
        let fixture = OpusStoreFixture()
        let store = OpusDirectionStore<OpusStoreHandle>(capacity: 2, recordEvents: true, free: fixture.free)
        let latch = OpusPressureLatch()
        for name in ["A", "B"] {
            let key = opusCacheKey(name)
            _ = try store.acquire(key: key, create: { fixture.open(key) }, prepare: fixture.prepare)
            store.release()
        }
        XCTAssertTrue(latch.receive(.warning, origin: "injected"))
        XCTAssertFalse(latch.receive(.normal, origin: "injected"), "One pending wakeup is sufficient")
        store.servicePressure(latch.checkpoint())
        XCTAssertEqual(store.snapshot.pressureState, .normal)
        XCTAssertEqual(store.snapshot.effectiveCapacity, 2)
        XCTAssertEqual(store.snapshot.liveContexts, 0, "The earlier warning remains an owed trim")
        XCTAssertEqual(store.snapshot.creates, 2, "Returning to normal must not recreate models")
        store.servicePressure(latch.checkpoint())
        XCTAssertEqual(store.snapshot.frees, 2, "Repeated checkpoints must not free a handle twice")
        let key = opusCacheKey("A")
        let value = try store.acquire(key: key, create: { fixture.open(key) }, prepare: fixture.prepare)
        XCTAssertEqual(value.id, 3)
        XCTAssertFalse(try fixture.output(value).isEmpty)
        store.release()
        store.removeAll(reason: "test_unload")
    }

    func testDirectionOwnerDefaultsAndPressureSubscriptionReleaseWithoutWeights() async throws {
        let single = OpusTranslationBackend(recordCacheEvents: true)
        let initial = await single.cacheDiagnostics()
        XCTAssertEqual(initial.configuredCapacity, 1)
        XCTAssertFalse(initial.memoryPressureSourceRegistered)
        single.injectMemoryPressureForTesting(.warning)
        single.injectMemoryPressureForTesting(.normal)
        let injected = await single.cacheDiagnostics()
        XCTAssertEqual(injected.injectedPressureEvents, 2)
        XCTAssertEqual(injected.systemPressureEvents, 0)
        XCTAssertEqual(injected.liveContexts, 0)
        await single.unload()

        weak var released: OpusTranslationBackend?
        var owned: OpusTranslationBackend? = OpusTranslationBackend(directionCapacity: 2, recordCacheEvents: true)
        released = owned
        let registered = await owned!.cacheDiagnostics()
        XCTAssertTrue(registered.memoryPressureSourceRegistered)
        owned!.injectMemoryPressureForTesting(.normal)
        await owned!.unload()
        owned = nil
        // An event handler may briefly own self while it reads the source; it must not form a cycle.
        for _ in 0..<100 {
            if released == nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(released)
    }

    func testCatalogDirectionLeaseForwardsReadyAndUnloadsOnModelSwitch() async throws {
        let directions = TranslationRouteSpy(), opus = TranslationRouteSpy()
        let router = RoutedTranslationBackend(llama: TranslationRouteSpy(), opus: opus, opusDirections: directions)
        try await router.load(modelURL: URL(fileURLWithPath: "/test/directions"), model: .opusDirections)
        let ready = try await router.translateReady(texts: ["One.", "Two."], source: .english, target: .spanish,
            progress: { _, _ in }, completed: { _, _ in })
        XCTAssertEqual(ready.items.map(\.text), ["One.", "Two."])
        XCTAssertEqual(directions.recorded.filter { $0 == "ready" }.count, 1)
        XCTAssertFalse(directions.recorded.contains("translate"))
        try await router.load(modelURL: URL(fileURLWithPath: "/test/big"), model: .opusBig)
        XCTAssertEqual(directions.recorded.last, "unload")
        _ = try await router.translate(text: "Hello.", source: .english, target: .russian)
        XCTAssertEqual(opus.recorded.filter { $0 == "translate" }.count, 1)
        await router.unload()
    }
}


private final class OpusPendingActivationGate: @unchecked Sendable {
    let entered = XCTestExpectation(description: "Request reached the queue before activation")
    private let lock = NSLock()
    private var first = true
    private var expired = false
    private let permit = DispatchSemaphore(value: 0)

    func enterOnce() {
        lock.lock()
        let block = first
        first = false
        lock.unlock()
        guard block else { return }
        entered.fulfill()
        if permit.wait(timeout: .now() + 5) == .timedOut {
            lock.lock(); expired = true; lock.unlock()
        }
    }
    func release() { permit.signal() }
    var timedOut: Bool { lock.lock(); defer { lock.unlock() }; return expired }
}

extension OpusRoutingTests {
    func testPendingCancellationRejectsOutputAndAllowsTheNextSubmission() async throws {
        for cancelBackend in [true, false] {
            let gate = OpusPendingActivationGate()
            let backend = OpusTranslationBackend(directionCapacity: 2, recordCacheEvents: true, observeMemoryPressure: false,
                beforeRequestActivationForTesting: { gate.enterOnce() })
            try await backend.load(modelURL: URL(fileURLWithPath: "/test/unloaded-directions"), model: .opusDirections)
            // The test work has an observable successful passthrough result if cancellation is lost.
            // Detached submission and the backend queue keep the semaphore away from MainActor.
            let pending = Task.detached {
                try await backend.translate(text: "Keep this complete sentence.", source: .english, target: .english)
            }
            defer { gate.release() }
            await fulfillment(of: [gate.entered], timeout: 3)
            if cancelBackend { backend.cancel() } else { pending.cancel() }
            gate.release()
            do {
                _ = try await pending.value
                XCTFail("A cancelled pending request must not publish the passthrough result")
            } catch is CancellationError {
            } catch { XCTFail("Unexpected cancellation error: \(error)") }
            XCTAssertFalse(gate.timedOut)
            let cancelled = await backend.cacheDiagnostics()
            XCTAssertEqual(cancelled.creates, 0)
            XCTAssertEqual(cancelled.prepareCalls, 0)
            let next = try await backend.translate(text: "Next request succeeds.", source: .english, target: .english)
            XCTAssertEqual(next.text, "Next request succeeds.")
            await backend.unload()
        }
    }
}
