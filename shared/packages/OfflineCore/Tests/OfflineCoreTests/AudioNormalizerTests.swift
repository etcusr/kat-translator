import XCTest
import AVFoundation
@testable import OfflineCore
final class AudioNormalizerTests: XCTestCase {
    func testStereo48kBecomesMono16kWithSignalPreserved() throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000)!
        buffer.frameLength = 48000
        for channel in 0..<2 {
            for frame in 0..<48000 { buffer.floatChannelData![channel][frame] = 0.25 * sin(Float(frame) * 2 * .pi * 440 / 48000) }
        }
        let normalizer = AudioNormalizer()
        let output = try normalizer.convert(buffer) + normalizer.finish()
        XCTAssertEqual(output.count, 16000, accuracy: 100)
        XCTAssertTrue(output.allSatisfy(\.isFinite))
        XCTAssertGreaterThan(output.map { abs($0) }.max() ?? 0, 0.2)
    }
    func testMono16kIsNotDroppedOrDuplicated() throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
        buffer.frameLength = 1600
        for i in 0..<1600 { buffer.floatChannelData![0][i] = 0.125 }
        let converter = AudioNormalizer()
        let first = try converter.convert(buffer); let second = try converter.convert(buffer)
        XCTAssertEqual(first.count + second.count, 3200)
        XCTAssertEqual(first.first ?? 0, 0.125, accuracy: 0.001)
    }
    private func block(rate: Double, count: Int, value: Float) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)))
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<count { buffer.floatChannelData![0][i] = value }
        return buffer
    }

    func testFormatChangeDrainsPreviousTailBeforeFirstFrameOfNewInput() throws {
        let first = try block(rate: 48000, count: 4096, value: 0.5)
        for rate in [16000.0, 44100.0] {
            let second = try block(rate: rate, count: 4096, value: -0.75)
            let reference = AudioNormalizer()
            let expected = try reference.convert(first) + reference.finish()
                + reference.convert(second) + reference.finish()
            let stream = AudioNormalizer()
            let actual = try stream.convert(first) + stream.convert(second) + stream.finish()
            XCTAssertTrue(actual.elementsEqual(expected), "Dropped or reordered tail when switching to \(rate) Hz")
            XCTAssertTrue(try stream.finish().isEmpty)
        }
    }

    func testBorrowedSamplesMatchOneShotConversionAcrossChangingBlockSizes() throws {
        let sizes = [3, 516, 4096, 901, 4031, 1024, 17, 1]
        for rate in [8000.0, 16000.0, 44100.0, 48000.0, 96000.0] {
            let stream = AudioNormalizer()
            let whole = try block(rate: rate, count: sizes.reduce(0, +), value: 0)
            var actual: [Float] = []
            var position = 0
            for (index, count) in sizes.enumerated() {
                let value = Float(index + 1) / 10
                let input = try block(rate: rate, count: count, value: value)
                for i in 0..<count { whole.floatChannelData![0][position + i] = value }
                position += count
                try stream.convert(input) { actual.append(contentsOf: $0) }
            }
            actual += try stream.finish()
            let reference = AudioNormalizer()
            let expected = try reference.convert(whole) + reference.finish()
            XCTAssertEqual(actual.count, expected.count)
            XCTAssertTrue(zip(actual, expected).allSatisfy { abs($0 - $1) < 0.00001 }, "Wrong PCM at \(rate) Hz")
        }
    }

    func testEmptyBufferDoesNotInventSamples() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 100)!
        XCTAssertTrue(try AudioNormalizer().convert(buffer).isEmpty)
    }
}
