import XCTest
@testable import OfflineCore

final class VoiceResultVisibilityTests: XCTestCase {
    func testRoutineRecordingHintDoesNotSuppressTemporaryProblems() {
        for reason in ["model", "recognizer", "memory-saving"] {
            XCTAssertEqual(RecordingPreviewHint.forCapture(fallback: reason, seen: false), .afterStop)
            XCTAssertNil(RecordingPreviewHint.forCapture(fallback: reason, seen: true))
        }
        XCTAssertEqual(RecordingPreviewHint.forCapture(fallback: "thermal", seen: true), .thermal)
        XCTAssertNil(RecordingPreviewHint.forCapture(fallback: nil, seen: false))
        XCTAssertNil(RecordingPreviewHint.forCapture(fallback: "online", seen: false))
        XCTAssertNil(RecordingPreviewHint.forCapture(fallback: "busy", seen: false))
    }

    func testTimingUsesActualRecognizerAndExcludesSynthesis() {
        let saved = TranslationTiming(recognitionSeconds: 0.1, translationSeconds: 0.15, recognitionEngineID: TinyASRPack.east.id)
        XCTAssertEqual(saved.recognitionName, "TinyASR")
        XCTAssertEqual(saved.totalSeconds, 0.25, accuracy: 0.0001)
        XCTAssertEqual(TranslationTiming(recognitionSeconds: 0.92, translationSeconds: 0.15, recognitionEngineID: ModelDescriptor.turbo.id).recognitionName, "Whisper")
        XCTAssertNil(TranslationTiming(recognitionSeconds: nil, translationSeconds: 0.15).recognitionName)
    }

    func testFirstTranslationAppearsBeforeFinishingWorkflowReturns() {
        XCTAssertTrue(VoiceResultVisibility.shouldShow(hasOriginal: true, hasTranslation: true,
            capturing: false, finishing: true, processing: true, preview: false, alreadyShown: false))
        XCTAssertFalse(VoiceResultVisibility.shouldShow(hasOriginal: true, hasTranslation: false,
            capturing: false, finishing: true, processing: true, preview: false, alreadyShown: false))
    }
    func testPreviousResultStaysHiddenDuringCaptureAndStop() {
        XCTAssertFalse(VoiceResultVisibility.shouldShow(hasOriginal: true, hasTranslation: true,
            capturing: true, finishing: false, processing: false, preview: false, alreadyShown: true))
        XCTAssertFalse(VoiceResultVisibility.shouldShow(hasOriginal: true, hasTranslation: true,
            capturing: false, finishing: true, processing: false, preview: false, alreadyShown: false))
    }
    func testCurrentPreviewAppearsDuringCaptureAndFinalization() {
        for capturing in [true, false] {
            XCTAssertTrue(VoiceResultVisibility.shouldShow(hasOriginal: true, hasTranslation: true,
                capturing: capturing, finishing: !capturing, processing: true, preview: true, alreadyShown: false))
        }
        XCTAssertFalse(VoiceResultVisibility.shouldShow(hasOriginal: false, hasTranslation: false,
            capturing: true, finishing: false, processing: true, preview: true, alreadyShown: false))
    }
    func testRevealedResultPersistsThroughAudioGapsAndHistoryRefresh() {
        for processing in [true, false] {
            XCTAssertTrue(VoiceResultVisibility.shouldShow(hasOriginal: true, hasTranslation: true,
                capturing: false, finishing: true, processing: processing, preview: false, alreadyShown: true))
        }
        XCTAssertFalse(VoiceResultVisibility.shouldShow(hasOriginal: false, hasTranslation: false,
            capturing: false, finishing: false, processing: false, preview: false, alreadyShown: true))
    }
}
