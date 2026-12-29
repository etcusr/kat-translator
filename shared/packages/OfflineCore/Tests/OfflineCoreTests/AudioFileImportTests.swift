import XCTest
import AVFoundation
@testable import OfflineCore

final class AudioFileImportTests: XCTestCase {
    private func fixture(seconds: Double, rate: Double = 48000, channels: AVAudioChannelCount = 2,
                         compressed: Bool = false, lastSample: Float? = nil) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(compressed ? "m4a" : "wav")
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false))
        let settings: [String: Any] = compressed
            ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 128000]
            : format.settings
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let count = AVAudioFrameCount((seconds * rate).rounded())
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: max(1, count)))
        pcm.frameLength = count
        for channel in 0..<Int(channels) {
            for frame in 0..<Int(count) {
                pcm.floatChannelData![channel][frame] = 0.25 * sin(Float(frame) * 2 * .pi * 440 / Float(rate))
            }
        }
        if let lastSample, count > 0 { pcm.floatChannelData![0][Int(count) - 1] = lastSample }
        if count > 0 { try file.write(from: pcm) }
        return url
    }

    func testNativeMonoPreservesEverySampleIncludingSingleFrameTailAtLimit() throws {
        for count in [4000, 4004, 4096, 8193] {
            let duration = Double(count) / 16000
            let url = try fixture(seconds: duration, rate: 16000, channels: 1, lastSample: -0.75)
            defer { try? FileManager.default.removeItem(at: url) }
            let audio = try AudioFileImport.read(url, maximumSeconds: duration)
            XCTAssertEqual(audio.samples.count, count)
            XCTAssertTrue(audio.samples.dropLast().enumerated().allSatisfy { frame, value in
                value == 0.25 * sin(Float(frame) * 2 * .pi * 440 / 16000)
            })
            XCTAssertEqual(audio.samples.last, -0.75)
            XCTAssertThrowsError(try AudioFileImport.read(url, maximumSeconds: duration.nextDown)) {
                guard case AudioFileImportError.tooLong = $0 else { return XCTFail("Expected duration rejection, got \($0)") }
            }
        }
    }

    func testNonFiniteFloatAudioFailsBeforeRecognitionEvenInLastBlock() throws {
        for invalid in [Float.nan, .infinity, -.infinity] {
            let url = try fixture(seconds: 0.5, rate: 16000, channels: 1, lastSample: invalid)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertThrowsError(try AudioFileImport.read(url)) {
                guard case AudioFileImportError.unreadable = $0 else { return XCTFail("Expected damaged recording rejection, got \($0)") }
            }
        }
    }

    func testStereoFilePreservesWholeRecordingAndConvertsTo16kMono() throws {
        let url = try fixture(seconds: 1.35, rate: 44100)
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try Data(contentsOf: url)
        let audio = try AudioFileImport.read(url)
        XCTAssertEqual(audio.samples.count, 21600, accuracy: 2)
        XCTAssertEqual(audio.durationSeconds, 1.35, accuracy: 0.001)
        XCTAssertGreaterThan(audio.samples.suffix(1000).map(abs).max() ?? 0, 0.2, "The final block/decoder tail must survive")
        XCTAssertTrue(audio.samples.allSatisfy(\.isFinite))
        XCTAssertEqual(try Data(contentsOf: url), original, "Import must not modify the user's file")
    }

    func testCompressedM4AIsDecodedBeforeRecognition() throws {
        let url = try fixture(seconds: 2, compressed: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let audio = try AudioFileImport.read(url)
        XCTAssertEqual(audio.durationSeconds, 2, accuracy: 0.06)
        XCTAssertGreaterThan(audio.samples.suffix(1600).map(abs).max() ?? 0, 0.15)
    }

    func testMP3DecodedDurationPreservesBothSentences() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "audio-import", withExtension: "mp3"))
        let audio = try AudioFileImport.read(url)
        XCTAssertEqual(audio.durationSeconds, 5.014, accuracy: 0.1)
        XCTAssertGreaterThan(audio.samples.map(abs).max() ?? 0, 0.1)
    }

    func testTooLongFileIsRejectedRatherThanSilentlyTruncated() throws {
        let url = try fixture(seconds: 2)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try AudioFileImport.read(url, maximumSeconds: 1)) {
            guard case AudioFileImportError.tooLong = $0 else { return XCTFail("Expected a duration error, got \($0)") }
        }
    }

    func testEmptyAndInvalidFilesFailWithoutStartingRecognition() throws {
        let empty = try fixture(seconds: 0)
        let invalid = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp3")
        defer { try? FileManager.default.removeItem(at: empty); try? FileManager.default.removeItem(at: invalid) }
        try Data("not an audio file".utf8).write(to: invalid)
        XCTAssertThrowsError(try AudioFileImport.read(empty)) {
            guard case AudioFileImportError.tooShort = $0 else { return XCTFail("Expected empty audio rejection") }
        }
        XCTAssertThrowsError(try AudioFileImport.read(invalid)) {
            guard case AudioFileImportError.unreadable = $0 else { return XCTFail("Expected unsupported/damaged file rejection") }
        }
    }

    func testCancelledImportDoesNotOpenTheFile() async {
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try AudioFileImport.read(URL(fileURLWithPath: "/nonexistent-audio.wav"))
        }
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch is CancellationError {}
        catch { XCTFail("Expected cancellation before file access, got \(error)") }
    }
}

@MainActor final class AudioImportPreparationTests: XCTestCase {
    func testInstalledColdModelPreparesOnFirstRequest() async {
        var ready = false, loads = 0
        // This is the old failing guard: there is no resident model, although
        // the verified package can be loaded on the explicit import action.
        let result = await AudioImportPreparation.ensureReady(isCurrent: { true }, isReady: { ready },
            canPrepare: { true }, prepare: { loads += 1; ready = true })
        XCTAssertEqual(result, .ready)
        XCTAssertEqual(loads, 1)
    }

    func testWarmModelDoesNotReloadOrRequirePackageAdmission() async {
        let result = await AudioImportPreparation.ensureReady(isCurrent: { true }, isReady: { true },
            canPrepare: { XCTFail("Warm local route must not be requalified"); return false },
            prepare: { XCTFail("Warm local route must not load") })
        XCTAssertEqual(result, .ready)
    }

    func testMissingPackageAndUnsuccessfulNativeLoadFailWithoutReadingAudio() async {
        var loads = 0
        let missing = await AudioImportPreparation.ensureReady(isCurrent: { true }, isReady: { false },
            canPrepare: { false }, prepare: { loads += 1 })
        XCTAssertEqual(missing, .unavailable)
        XCTAssertEqual(loads, 0)
        let failed = await AudioImportPreparation.ensureReady(isCurrent: { true }, isReady: { false },
            canPrepare: { true }, prepare: { loads += 1 })
        XCTAssertEqual(failed, .unavailable)
        XCTAssertEqual(loads, 1)
    }

    func testCancelledOrSupersededRequestCannotApplyLatePreparation() async {
        var current = true, ready = false
        let late = await AudioImportPreparation.ensureReady(isCurrent: { current }, isReady: { ready },
            canPrepare: { true }, prepare: {
                // Cancellation or direction/tab change as native load yields.
                await Task.yield(); current = false; ready = true
            })
        XCTAssertEqual(late, .cancelled)
        let obsolete = await AudioImportPreparation.ensureReady(isCurrent: { false }, isReady: { true },
            canPrepare: { XCTFail("Obsolete import proceeded"); return true },
            prepare: { XCTFail("Obsolete import started native work") })
        XCTAssertEqual(obsolete, .cancelled)
    }
}
