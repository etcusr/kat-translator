import AVFoundation
public struct CapturedAudio: Sendable {
    public let samples: [Float]
    public var durationSeconds: Double { Double(samples.count) / 16000 }
    public init(samples: [Float]) { self.samples = samples }
}
public enum AudioError: LocalizedError {
    case invalidFormat, conversionFailed
    public var errorDescription: String? { L10n.text("Не удалось обработать формат записи микрофона.") }
}
public final class AudioNormalizer {
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private var scratch: AVAudioPCMBuffer?
    private var inputFormat: AVAudioFormat?
    public init() {}
    public func finish() throws -> [Float] {
        guard let converter else { return [] }
        defer { self.converter = nil; inputFormat = nil; scratch = nil }
        var result: [Float] = []
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: 4096) else { throw AudioError.invalidFormat }
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, state in
                state.pointee = .endOfStream; return nil
            }
            if let error { throw error }
            guard status != .error else { throw AudioError.conversionFailed }
            if let samples = output.floatChannelData?[0] {
                result.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
            }
            if status == .endOfStream || output.frameLength == 0 { return result }
        }
    }
    public func convert(_ buffer: AVAudioPCMBuffer) throws -> [Float] {
        var result: [Float] = []
        try convert(buffer) { result.append(contentsOf: $0) }
        return result
    }

    /// The samples are borrowed only during consume. A format change may
    /// produce two blocks: the previous converter's tail and the new audio.
    func convert(_ buffer: AVAudioPCMBuffer, consume: (UnsafeBufferPointer<Float>) throws -> Void) throws {
        guard buffer.frameLength > 0 else { return }
        let format = buffer.format
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else { throw AudioError.invalidFormat }
        if let inputFormat, inputFormat != format {
            // Flush before the native mono shortcut too, or the tail will be
            // delayed until the recording ends, after the next device's audio.
            try finish().withUnsafeBufferPointer(consume)
        }
        if format == target, let samples = buffer.floatChannelData?[0] {
            return try consume(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
        }
        if converter == nil {
            inputFormat = format
            converter = AVAudioConverter(from: format, to: target)
            // Mix every input channel: interfaces and aggregate devices may carry the microphone on any channel.
            converter?.downmix = true
        }
        guard let converter,
              let capacity = AVAudioFrameCount(exactly: ceil(Double(buffer.frameLength) * 16000 / format.sampleRate) + 64)
        else { throw AudioError.invalidFormat }
        if (scratch?.frameCapacity ?? 0) < capacity {
            scratch = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity)
        }
        guard let output = scratch else { throw AudioError.invalidFormat }
        output.frameLength = 0
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, status in
            guard !supplied else { status.pointee = .noDataNow; return nil }
            supplied = true; status.pointee = .haveData; return buffer
        }
        if let error { throw error }
        guard status != .error, let samples = output.floatChannelData?[0] else { throw AudioError.conversionFailed }
        try consume(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
    }
}
