import AVFoundation

public enum AudioFileImportError: LocalizedError {
    case unreadable, tooShort, tooLong(minutes: Int)
    public var errorDescription: String? {
        switch self {
        case .unreadable: return L10n.text("Не удалось прочитать аудиофайл. Выберите другую запись, например MP3, M4A или WAV.")
        case .tooShort: return L10n.text("Аудиофайл пустой или слишком короткий.")
        case .tooLong(let minutes): return L10n.text("Аудиофайл слишком длинный. Максимальная длительность — \(minutes) мин.")
        }
    }
}

/// A file selection is itself the explicit request. An installed model may have
/// been unloaded by memory saving or idle teardown, and must be prepared before
/// any audio is opened. Recheck request ownership on either side of suspension.
public enum AudioImportPreparation: Equatable, Sendable {
    case ready, unavailable, cancelled

    @MainActor public static func ensureReady(isCurrent: () -> Bool, isReady: () -> Bool,
                                               canPrepare: () -> Bool, prepare: () async -> Void) async -> Self {
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        if isReady() { return .ready }
        guard canPrepare() else { return .unavailable }
        await prepare()
        guard isCurrent(), !Task.isCancelled else { return .cancelled }
        return isReady() ? .ready : .unavailable
    }
}

public enum AudioFileImport {
    /// Decode in bounded blocks on a worker task. Keep the entire recording at
    /// recognition's 16 kHz mono rate; never silently trim a file to the limit.
    public static func read(_ url: URL, maximumSeconds: Double = RecordingPolicy.maximumMinutes * 60) throws -> CapturedAudio {
        try Task.checkCancellation()
        guard maximumSeconds.isFinite, maximumSeconds > 0, maximumSeconds <= RecordingPolicy.maximumMinutes * 60 else {
            throw AudioFileImportError.unreadable
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            let format = file.processingFormat
            guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else { throw AudioFileImportError.unreadable }
            let frames = file.length
            let duration = Double(frames) / format.sampleRate
            guard duration.isFinite, duration >= 0.25 else { throw AudioFileImportError.tooShort }
            let tooLong = AudioFileImportError.tooLong(minutes: Int(ceil(maximumSeconds / 60)))
            guard duration <= maximumSeconds else { throw tooLong }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { throw AudioFileImportError.unreadable }
            let normalizer = format.sampleRate == 16000 && format.channelCount == 1 ? nil : AudioNormalizer()
            // The division used to express a sample-aligned limit in seconds can
            // round down on multiplication (e.g. 4004 / 16000). Allow one ULP.
            let maximumSamples = Int((maximumSeconds * 16000).nextUp)
            var samples: [Float] = []
            // Leave room for the resampler tail without growing a long array
            // just to accommodate a few rounding frames.
            let tailRoom = normalizer == nil ? 0 : 64
            samples.reserveCapacity(min(maximumSamples, Int(ceil(duration * 16000)) + tailRoom))
            func append(_ block: UnsafeBufferPointer<Float>) throws {
                // Check the decoded length before a final block can force a
                // second allocation of the entire recording at the limit.
                guard block.count <= maximumSamples - samples.count else { throw tooLong }
                guard block.allSatisfy({ $0.isFinite }) else { throw AudioFileImportError.unreadable }
                samples.append(contentsOf: block)
            }
            while file.framePosition < frames {
                try Task.checkCancellation()
                try file.read(into: buffer, frameCount: buffer.frameCapacity)
                guard buffer.frameLength > 0 else { throw AudioFileImportError.unreadable }
                if let normalizer {
                    try normalizer.convert(buffer).withUnsafeBufferPointer(append)
                } else {
                    // The file reader already supplies planar Float32. Copy
                    // mono 16 kHz directly before the buffer is reused.
                    guard let mono = buffer.floatChannelData?[0] else { throw AudioFileImportError.unreadable }
                    try append(UnsafeBufferPointer(start: mono, count: Int(buffer.frameLength)))
                }
            }
            if let normalizer { try normalizer.finish().withUnsafeBufferPointer(append) }
            try Task.checkCancellation()
            guard samples.count >= 4000 else { throw AudioFileImportError.tooShort }
            return CapturedAudio(samples: samples)
        } catch is CancellationError { throw CancellationError() }
        catch let error as AudioFileImportError { throw error }
        catch { throw AudioFileImportError.unreadable }
    }
}
