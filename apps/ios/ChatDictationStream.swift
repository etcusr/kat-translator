import Foundation
import OfflineCore

#if KAT_CHAT_SHORTCUT
/// Only the processed prefix is eligible for copying. Speculative words in
/// the recording card never enter the final response or the translator.
struct RecordedReply {
    let original: String
    let translated: String?
    let target: SpeechLanguage?
}

/// One consumer per recording. A single cursor into RecordingSink's bounded
/// PCM buffer replaces a queue of audio copies when a model falls behind.
@MainActor final class ChatDictationStream {
    private let languages = AppModel.savedLanguages()
    private var selected: (backend: any ASRBackend, url: URL, id: String)?
    private var loaded = false
    private var translationAvailable = true
    private var lastPreview = 0
    private var afterPause = false
    // Only a committed phrase must run through Stop, including its translation.
    // Polling, model selection and speculative recognition are disposable.
    private(set) var committing = false
    private var provisional = ""
    private(set) var cursor = 0
    private(set) var original = ""
    private(set) var translated = ""
    private(set) var parts = 0

    var target: SpeechLanguage? { try? ChatTranslateReply.destination(languages) }
    var draft: String {
        DictationSegmenter.join(String(original.suffix(280)), provisional, afterPause: afterPause)
    }
    private var whisper: Bool { selected?.id == ModelDescriptor.turbo.id }
    private var minimumSeconds: Int { whisper ? 12 : 6 }

    private func recognizer() async throws -> any ASRBackend {
        if selected == nil { selected = try await RussianDictation.selectedModel() }
        guard let selected else { throw PipelineError.modelLoad }
        if !loaded {
            try await selected.backend.load(modelURL: selected.url)
            loaded = true
        }
        try Task.checkCancellation()
        return selected.backend
    }

    func unload() async {
        if let selected { await selected.backend.unload() }
        loaded = false
    }

    /// Return true if we may already have another complete chunk to process.
    func advance(_ sink: RecordingSink, update: () -> Void) async throws -> Bool {
        if selected == nil { selected = try await RussianDictation.selectedModel() }
        try Task.checkCancellation()
        let window = await sink.dictationWindow(from: cursor)
        try Task.checkCancellation()
        let samples = window.samples
        guard !samples.isEmpty else { return false }
        if window.speechEnd <= cursor {
            // Quiet speech can be below the VAD threshold. Only discard
            // digital silence and keep one second of pre-roll.
            let prefix = samples.prefix(max(0, samples.count - 16_000))
            if prefix.allSatisfy({ $0 == 0 }) {
                cursor += prefix.count
                return false
            }
            if samples.count < DictationSegmenter.lookaheadSamples { return false }
        }
        if let cut = DictationSegmenter.boundary(in: samples[...], final: false, pause: window.pause,
                                                  minimumSeconds: minimumSeconds) {
            committing = true
            defer { committing = false }
            let text = try await accept(samples.prefix(cut.length), isPause: cut.isPause)
            update()
            if let text { try await translate([text], final: false, update: update) }
            return true
        }
        // Give Whisper one early draft. Repeating the encoder for every word
        // would starve the complete phrases that replace it.
        let end = min(window.speechEnd, cursor + samples.count)
        guard end - max(lastPreview, cursor) >= (whisper ? 48_000 : 12_800) else { return false }
        if whisper && (lastPreview > 0 || parts > 0) { return false }
        lastPreview = end
        let slice = samples.prefix(end - cursor).suffix(8 * 16_000)
        let text = try await recognize(slice) ?? ""
        if text != provisional { provisional = text; update() }
        return false
    }

    private func recognize(_ samples: ArraySlice<Float>) async throws -> String? {
        try Task.checkCancellation()
        guard let first = samples.firstIndex(where: { $0 != 0 }) else { return nil }
        let backend = try await recognizer()
        // Poll timing changes how much digital silence leads the next phrase.
        // TinyASR supplies its own fixed lead-in. Only trim exact leading zeros
        // in the decoder input, never in the recording or its sample cursor.
        let input = selected?.id == TinyASRPack.east.id ? samples[first...] : samples
        do {
            return try await RussianDictation.transcribe(CapturedAudio(samples: Array(input)), using: backend)
        } catch PipelineError.noSpeech {
            return nil
        } catch WhisperError.noSpeech {
            return nil
        }
    }

    private func accept(_ samples: ArraySlice<Float>, isPause: Bool) async throws -> String? {
        let text = try await recognize(samples)
        try Task.checkCancellation()
        cursor += samples.count
        provisional = ""
        guard let text else { return nil }
        original = DictationSegmenter.join(original, text, afterPause: afterPause)
        afterPause = isPause
        parts += 1
        return text
    }

    private func translate(_ phrases: [String], final: Bool, update: () -> Void = {}) async throws {
        guard !phrases.isEmpty, translationAvailable, target != nil else { return }
        // Never keep a large speech model resident while loading VoxNexus.
        if final || whisper || selected?.id == RecognitionCatalog.ultraID { await unload() }
        do {
            let result = try await ChatTranslateReply.translate(phrases, languages: languages)
            try Task.checkCancellation()
            if !translated.isEmpty { translated.append(" ") }
            translated.append(result)
        } catch {
            try Task.checkCancellation()
            // Never offer a partial translation as a complete reply. Once the
            // speech model is released the normal final choice can retry.
            translationAvailable = false
            translated = ""
        }
        update()
    }

    /// Stop closes the microphone but does not cancel an in-flight phrase.
    /// The caller joins that task before handing us the final PCM snapshot.
    func finish(_ audio: CapturedAudio) async throws -> RecordedReply {
        try Task.checkCancellation()
        guard cursor <= audio.samples.count else { throw AudioError.invalidFormat }
        // The card is closed. Drain ASR first, then load Vox once for the
        // backlog. Preserve the same phrase boundaries and committed prefix.
        var pending: [String] = []
        while let cut = DictationSegmenter.boundary(in: audio.samples[cursor...], final: true,
                                                      minimumSeconds: minimumSeconds) {
            if let text = try await accept(audio.samples[cursor..<(cursor + cut.length)], isPause: cut.isPause) {
                pending.append(text)
            }
        }
        guard !original.isEmpty else { throw PipelineError.noSpeech }
        try await translate(pending, final: true)
        return RecordedReply(original: original, translated: translated.isEmpty ? nil : translated, target: target)
    }
}
#endif
