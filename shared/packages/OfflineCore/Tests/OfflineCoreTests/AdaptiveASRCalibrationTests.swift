import XCTest
@testable import OfflineCore

private actor FixtureBackend: ASRBackend {
    let clips: [AdaptiveASRClip]
    var engine: AdaptiveASREngine?
    var index = 0, unloads = 0
    var critical = false
    init(_ clips: [AdaptiveASRClip], critical: Bool = false) { self.clips = clips; self.critical = critical }
    func load(modelURL: URL) async throws {
        engine = AdaptiveASREngine.allCases.first(where: { $0.matches(modelURL) })
        index = 0
    }
    func transcribe(_ audio: CapturedAudio, language: SpeechLanguage?) async throws -> ASRResult {
        guard let engine, let language, clips.indices.contains(index), clips[index].audio.samples == audio.samples else {
            throw AdaptiveASRError.identity
        }
        let text = engine == .tinyEast && critical ? "<unk>" : clips[index].reference
        index += 1
        return ASRResult(text: text, language: language, processingSeconds: 0.01, engineID: engine.modelID)
    }
    nonisolated func cancel() {}
    func unload() async { engine = nil; unloads += 1 }
}

@MainActor final class AdaptiveASRCalibrationTests: XCTestCase {
    let key = AdaptiveASRKey(language: .english, platformClass: "test", appVersion: "0", settingsIdentity: "fixed-short")
    func score(_ engine: AdaptiveASREngine, _ errors: Int, _ warm: Double, cold: Double = 0.1,
               completed: Int = 4, critical: Int = 0, initial: Double? = nil) -> AdaptiveASRScore {
        AdaptiveASRScore(engine: engine, referenceWords: 100, wordErrors: errors, completed: completed,
                         criticalFailures: critical, coldSeconds: cold, medianSeconds: warm, worstSeconds: warm, initialLoadSeconds: initial)
    }
    func winner(_ tiny: AdaptiveASRScore, _ whisper: AdaptiveASRScore, prior: [AdaptiveASREngine: Double] = [:]) -> AdaptiveASREngine? {
        AdaptiveASRPolicy.winner(AdaptiveASRProfile(key: key, scores: [tiny, whisper]), prior: prior)
    }
    func testQualityPriorityAndActualSpeedThresholds() {
        XCTAssertEqual(winner(score(.tinyEast, 2, 0.2), score(.whisper, 1, 0.3)), .whisper)
        XCTAssertEqual(winner(score(.tinyEast, 2, 0.03), score(.whisper, 1, 0.06)), .whisper)
        XCTAssertEqual(winner(score(.tinyEast, 2, 0.05), score(.whisper, 1, 0.4)), .tinyEast)
        XCTAssertEqual(winner(score(.tinyEast, 5, 0.05), score(.whisper, 1, 0.4)), .whisper)
        XCTAssertEqual(winner(score(.tinyEast, 5, 0.05), score(.whisper, 1, 1.5)), .tinyEast)
        XCTAssertEqual(winner(score(.tinyEast, 7, 0.05), score(.whisper, 1, 1.5)), .whisper)
        // Once-only Metal compilation is retained for diagnosis but must not
        // inflate recurring route cost on an already-warm Apple process.
        XCTAssertEqual(winner(score(.tinyEast, 5, 0.10, cold: 0.25), score(.whisper, 1, 0.49, cold: 0.57, initial: 25)), .whisper)
        XCTAssertEqual(winner(score(.tinyEast, 0, 0.05, cold: 2), score(.whisper, 0, 0.15)), .whisper)
        XCTAssertEqual(winner(score(.tinyEast, 0, 0.05), score(.whisper, 1, 1.5), prior: [.tinyEast: 0.12]), .whisper)
        XCTAssertEqual(winner(score(.tinyEast, 0, 0.05, critical: 1), score(.whisper, 1, 1.5)), .whisper)
        XCTAssertNil(winner(score(.tinyEast, 0, 0.05, completed: 3), score(.whisper, 1, 1.5)))
        XCTAssertNil(winner(score(.tinyEast, 0, 0.05, critical: 1), score(.whisper, 21, 1.5)))
    }
    func testOnlyCompleteQualifiedPriorCanRouteWithoutCalibration() {
        XCTAssertEqual(AdaptiveASRPolicy.preferredQualifiedPrior([.tinyEast: 0.10, .whisper: 0.07]), .whisper)
        XCTAssertEqual(AdaptiveASRPolicy.preferredQualifiedPrior([.tinyEast: 0.05, .whisper: 0.08]), .tinyEast)
        XCTAssertNil(AdaptiveASRPolicy.preferredQualifiedPrior([.tinyEast: 0.10, .whisper: 0.10]))
        XCTAssertNil(AdaptiveASRPolicy.preferredQualifiedPrior([.tinyEast: 0.10]))
        XCTAssertNil(AdaptiveASRPolicy.preferredQualifiedPrior([.tinyEast: 0.21, .whisper: 0.07]))
        XCTAssertNil(AdaptiveASRPolicy.preferredQualifiedPrior([.tinyEast: .nan, .whisper: 0.07]))
    }
    func testIndependentMacHoldoutConservativePrior() throws {
        #if os(macOS)
        let ru = try XCTUnwrap(AdaptiveASRPolicy.macPrior(.russian))
        let en = try XCTUnwrap(AdaptiveASRPolicy.macPrior(.english))
        XCTAssertEqual(try XCTUnwrap(ru[.tinyEast]), 12.0 / 187, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(ru[.whisper]), 8.0 / 187, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(en[.tinyEast]), 9.0 / 88, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(en[.whisper]), 6.0 / 88, accuracy: 1e-12)
        let tiny = score(.tinyEast, 0, 0.092, cold: 0.210)
        let whisper = score(.whisper, 0, 0.481, cold: 0.671)
        // The small local RU sample was a tie, independent eight matched
        // samples gave 2.14 percentage points worse for Tiny. Do not select
        // it at these measured M1 latencies; extreme delay still allows
        // a genuinely faster eligible route on another device.
        XCTAssertEqual(winner(tiny, whisper), .tinyEast)
        XCTAssertEqual(winner(tiny, whisper, prior: ru), .whisper)
        XCTAssertEqual(winner(tiny, score(.whisper, 0, 1.5, cold: 0.671), prior: ru), .tinyEast)
        #else
        XCTAssertNil(AdaptiveASRPolicy.macPrior(.russian))
        #endif
        XCTAssertNil(AdaptiveASRPolicy.macPrior(.lang_uk))
        XCTAssertEqual(AdaptiveASRPolicy.revision, 3)
        XCTAssertEqual(winner(score(.tinyEast, 0, 0.05), score(.whisper, 0, 1.5), prior: [.tinyEast: 0.21]), .whisper)
        XCTAssertEqual(winner(score(.tinyEast, 0, 0.05), score(.whisper, 0, 1.5), prior: [.tinyEast: .nan]), .whisper)
        XCTAssertNil(winner(score(.tinyEast, 0, 0.05), score(.whisper, 0, 1.5), prior: [.tinyEast: 0.21, .whisper: 0.22]))
    }
    func testShortRouteAndCriticalGuards() throws {
        XCTAssertEqual(AdaptiveASRPolicy.tokens("Ёж, ONE 10."), ["еж", "one", "10"])
        XCTAssertEqual(AdaptiveASRPolicy.editDistance(["do", "not", "pay"], ["do", "pay"]), 1)
        XCTAssertFalse(AdaptiveASRPolicy.criticalPreserved(["not"], in: ["do", "pay"]))
        XCTAssertFalse(AdaptiveASRPolicy.criticalPreserved(["10","10"], in: ["10"]))
        XCTAssertFalse(AdaptiveASRPolicy.usable("<unk>", language: .english))
        XCTAssertFalse(AdaptiveASRPolicy.usable("Деньги", language: .english))
        XCTAssertTrue(AdaptiveASRPolicy.usable("Don't pay 10 euros", language: .english))
        XCTAssertTrue(AdaptiveASRPolicy.qualifiesForShortAudio(language: .english, duration: 30, fixedSingleDirection: true, local: true, hasPreview: false))
        XCTAssertFalse(AdaptiveASRPolicy.qualifiesForShortAudio(language: .english, duration: 30.01, fixedSingleDirection: true, local: true, hasPreview: false))
        XCTAssertFalse(AdaptiveASRPolicy.qualifiesForShortAudio(language: .english, duration: 10, fixedSingleDirection: false, local: true, hasPreview: false))
        XCTAssertFalse(AdaptiveASRPolicy.qualifiesForShortAudio(language: nil, duration: 10, fixedSingleDirection: true, local: true, hasPreview: false))
        XCTAssertFalse(AdaptiveASRPolicy.qualifiesForShortAudio(language: .english, duration: 10, fixedSingleDirection: true, local: false, hasPreview: false))
        XCTAssertFalse(AdaptiveASRPolicy.qualifiesForShortAudio(language: .english, duration: 10, fixedSingleDirection: true, local: true, hasPreview: true))
    }
    func testRealBundledFixtureIntegrityAndSequentialRunner() async throws {
        for language in [SpeechLanguage.english, .russian, .lang_uk] {
            let clips = try AdaptiveASRCorpus.clips(for: language)
            XCTAssertEqual(clips.count, 4)
            XCTAssertGreaterThanOrEqual(clips.filter { !$0.criticalTokens.isEmpty }.count, 1)
            XCTAssertTrue(clips.allSatisfy { $0.audio.durationSeconds <= 30 && $0.audio.samples.allSatisfy { $0.isFinite && abs($0) <= 1 } })
        }
        let clips = try AdaptiveASRCorpus.clips(for: .english), backend = FixtureBackend(clips, critical: true)
        let installed = [AdaptiveASREngine.tinyEast: URL(fileURLWithPath: "/test/" + AdaptiveASREngine.tinyEast.modelID, isDirectory: true),
                         .whisper: URL(fileURLWithPath: "/test/" + AdaptiveASREngine.whisper.modelID + ".bin")]
        let profile = try await AdaptiveASRCalibration.run(key: key, installed: installed, backend: backend) { true }
        XCTAssertTrue(profile.complete)
        XCTAssertEqual(profile.scores.first?.criticalFailures, 4)
        XCTAssertEqual(profile.scores.last?.wordErrors, 0)
        XCTAssertEqual(AdaptiveASRPolicy.winner(profile), .whisper)
        let unloads = await backend.unloads
        XCTAssertEqual(unloads, 4)
        do {
            _ = try await AdaptiveASRCalibration.run(key: key, installed: installed, backend: backend) { false }
            XCTFail("An interrupted run must not create a profile")
        } catch is CancellationError {}
        do {
            _ = try await AdaptiveASRCalibration.run(key: key, installed: installed, backend: backend, budgetSeconds: 0.000000001) { true }
            XCTFail("An expired run must not create a profile")
        } catch AdaptiveASRError.budget {}
    }
}
