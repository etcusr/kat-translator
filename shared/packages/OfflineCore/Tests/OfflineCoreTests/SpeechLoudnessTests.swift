import XCTest
@testable import OfflineCore
final class SpeechLoudnessTests: XCTestCase {
    func testQuietSpeechIsRaisedWithoutChangingTiming() {
        let samples = (0..<24000).map { Float(sin(Double($0) * 0.12)) * 0.04 }
        let result = SpeechLoudness.normalize(SpeechPCM(samples: samples, sampleRate: 24000))
        XCTAssertEqual(result.samples.count, samples.count); XCTAssertEqual(result.sampleRate, 24000)
        XCTAssertGreaterThan(result.samples.map(abs).max()!, 0.14)
        XCTAssertLessThanOrEqual(result.samples.map(abs).max()!, 0.161)
    }
    func testIsolatedPeaksDoNotPreventGainAndRemainBelowCeiling() {
        var samples = (0..<24000).map { Float(sin(Double($0) * 0.12)) * 0.04 }
        samples[100] = 0.99; samples[101] = -0.99
        let result = SpeechLoudness.normalize(SpeechPCM(samples: samples, sampleRate: 24000))
        XCTAssertGreaterThan(abs(result.samples[20]), abs(samples[20]) * 2)
        XCTAssertTrue(result.samples.allSatisfy { $0.isFinite && abs($0) <= 0.89 })
        XCTAssertGreaterThan(result.samples[100], 0); XCTAssertLessThan(result.samples[101], 0)
    }
    func testSilenceRemainsSilentAndAlreadyLoudAudioIsNotAmplified() {
        XCTAssertEqual(SpeechLoudness.normalize(SpeechPCM(samples: [Float](repeating: 0, count: 1000), sampleRate: 24000)).samples, [Float](repeating: 0, count: 1000))
        let loud = [Float](repeating: 0.3, count: 1000)
        let result = SpeechLoudness.normalize(SpeechPCM(samples: loud, sampleRate: 24000))
        XCTAssertEqual(result.samples, loud)
        loud.withUnsafeBufferPointer { input in
            result.samples.withUnsafeBufferPointer { output in XCTAssertEqual(input.baseAddress, output.baseAddress) }
        }
    }
    func testUnityGainStillLimitsHighPeaksAndRejectsInvalidWindows() {
        var samples = [Float](repeating: 0.3, count: 1000)
        samples[600] = -0.97
        let result = SpeechLoudness.normalize(SpeechPCM(samples: samples, sampleRate: 24000))
        XCTAssertEqual(result.samples[0], 0.3)
        XCTAssertGreaterThanOrEqual(result.samples[600], -0.89)
        XCTAssertLessThan(result.samples[600], -0.75)
        for invalid: Float in [.nan, .infinity, -.infinity] {
            samples[999] = invalid
            XCTAssertNil(SpeechLoudness.gain(for: samples, sampleRate: 24000))
        }
    }
    func testRecordingGainCoversQuietLevelsAndPreservesRelativeDynamics() throws {
        for amplitude: Float in [0.002, 0.006, 0.025, 0.1] {
            var input = (0..<32000).map { sin(Float($0) * 0.17) * amplitude }
            input[100] = 0.9; input[101] = -0.9
            let gain = try XCTUnwrap(SpeechLoudness.recordingGain(for: input, sampleRate: 16000))
            XCTAssertGreaterThan(gain, 1)
            XCTAssertLessThanOrEqual(gain, 100)
            let result = input.map { SpeechLoudness.recordingAdjusted($0, gain: gain) }
            let voice = result[1000..<30000]
            let rms = sqrt(voice.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(voice.count))
            XCTAssertGreaterThan(rms, 0.13)
            XCTAssertLessThan(rms, 0.18)
            XCTAssertTrue(result.allSatisfy { $0.isFinite && abs($0) <= 0.70 })
            // Appending silence must not make the same phrase louder.
            let padded = try XCTUnwrap(SpeechLoudness.recordingGain(for: input + [Float](repeating: 0, count: 640000), sampleRate: 16000))
            XCTAssertEqual(gain, padded, accuracy: gain * 0.01)
        }
    }
    func testRecordingLeavesSilenceNoiseFloorAndLoudInputAlone() throws {
        for value: Float in [0, 0.0001, 0.0009, 0.3] {
            XCTAssertNil(try SpeechLoudness.recordingGain(for: [Float](repeating: value, count: 32000), sampleRate: 16000))
        }
        var nearSilent = [Float](repeating: 0.0001, count: 32000)
        nearSilent[100] = 0.9
        XCTAssertNil(try SpeechLoudness.recordingGain(for: nearSilent, sampleRate: 16000))
        XCTAssertThrowsError(try SpeechLoudness.recordingGain(for: [.nan], sampleRate: 16000))
        XCTAssertThrowsError(try SpeechLoudness.recordingGain(for: [.infinity], sampleRate: 16000))
        XCTAssertThrowsError(try SpeechLoudness.recordingGain(for: [0.1], sampleRate: 0))
    }

    func testRecordingGainRequiresAFullHundredMillisecondsAboveFloor() throws {
        for count in [1281, 1599, 1600] {
            let input = [Float](repeating: 0.02, count: count)
            let gain = try SpeechLoudness.recordingGain(for: input, sampleRate: 16_000)
            XCTAssertEqual(gain != nil, count == 1600)
        }
        let sound = [Float](repeating: 0.02, count: 1280)
        let silence = [Float](repeating: 0, count: 16_000)
        XCTAssertNil(try SpeechLoudness.recordingGain(for: sound + silence + [0.01], sampleRate: 16_000))
    }

    func testUnityGainStillLimitsPeaksAndRejectsLateNonFiniteData() throws {
        var samples = [Float](repeating: 0.3, count: 3200)
        samples.append(-0.99)
        let result = try SpeechLoudness.normalizeValidated(SpeechPCM(samples: samples, sampleRate: 16000))
        XCTAssertEqual(result.samples.first, 0.3)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(result.samples.last), -0.89)
        for value in [Float.nan, .infinity, -.infinity] {
            let bad = samples + [value]
            XCTAssertThrowsError(try SpeechLoudness.normalizeValidated(SpeechPCM(samples: bad, sampleRate: 16000)))
            XCTAssertThrowsError(try SpeechLoudness.recordingGain(for: bad, sampleRate: 16000))
        }
    }
}
