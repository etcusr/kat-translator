// Research-only source for a future isolated MacRuntimeTests host.
// No production Xcode project registration, build, model download, or run is implied.
import XCTest
import AVFoundation
import CryptoKit
import OfflineCore
@testable import Kat_translator

final class OmniAudioBaselineTests: XCTestCase {
    struct FixtureSet: Decodable { let cases: [Fixture] }
    struct Fixture: Decodable {
        let id: String, source: String, target: String, wav: String
        let wav_sha256: String
        let origin: String
    }
    struct CandidateSet: Decodable { let cases: [Candidate] }
    struct Candidate: Decodable {
        let fixture_id: String, task: String, text: String
        let repeatIndex: Int
        enum CodingKeys: String, CodingKey { case fixture_id, task, text; case repeatIndex = "repeat" }
    }
    private func digest(_ url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }
    private func writePCM(_ pcm: SpeechPCM, to url: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32,
            sampleRate: Double(pcm.sampleRate), channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(pcm.samples.count)))
        buffer.frameLength = buffer.frameCapacity
        pcm.samples.withUnsafeBufferPointer {
            buffer.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }
    @MainActor func testFileClosedTurnBaselineAndSharedTTS() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["KAT_OMNI_AUDIO_BASELINE"] == "1" else { throw XCTSkip("Opt-in research file audio only") }
        let mode = try XCTUnwrap(env["KAT_OMNI_RUN_KIND"])
        XCTAssertTrue(["baseline", "candidate-tts"].contains(mode))
        guard ["baseline", "candidate-tts"].contains(mode) else { throw PipelineError.inference }
        let fixtureURL = URL(fileURLWithPath: try XCTUnwrap(env["KAT_OMNI_FIXTURES"]))
        let output = URL(fileURLWithPath: try XCTUnwrap(env["KAT_OMNI_OUTPUT"]))
        // Caller gives a fresh owned host directory; no user ModelStore, defaults, or history.
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        guard !FileManager.default.fileExists(atPath: output.path) else { throw PipelineError.inference }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let fixtures = try JSONDecoder().decode(FixtureSet.self, from: Data(contentsOf: fixtureURL)).cases
        XCTAssertFalse(fixtures.isEmpty)
        let asr = RoutedASRBackend(), translator = RoutedTranslationBackend(), speech = SherpaSpeechBackend()
        var results: [[String: Any]] = []
        var load: [String: Double] = [:]
        func save() throws {
            let report: [String: Any] = ["schema": "kat.omni.file-baseline.v1", "mode": mode,
                "liveMicrophone": false, "speakerPlayback": false, "closedTurn": true,
                "appEndToEndAcceptance": false, "fixtureSHA256": try digest(fixtureURL),
                "inputReceipt": try XCTUnwrap(env["KAT_OMNI_INPUT_RECEIPT"]),
                "loadSeconds": load, "cases": results]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent("report.json"), options: .atomic)
        }
        do {
            if mode == "baseline" {
                var t = ProcessInfo.processInfo.systemUptime
                try await asr.load(modelURL: URL(fileURLWithPath: try XCTUnwrap(env["KAT_OMNI_ASR_PATH"])))
                load["asr"] = ProcessInfo.processInfo.systemUptime - t
                t = ProcessInfo.processInfo.systemUptime
                try await translator.load(modelURL: URL(fileURLWithPath: try XCTUnwrap(env["KAT_MLX_MODEL_PATH"])), model: .index9B)
                load["index9B"] = ProcessInfo.processInfo.systemUptime - t
            }
            var candidates: [Candidate] = []
            if mode == "candidate-tts" {
                candidates = try JSONDecoder().decode(CandidateSet.self,
                    from: Data(contentsOf: URL(fileURLWithPath: try XCTUnwrap(env["KAT_OMNI_RESULTS"])))).cases
                    .filter { $0.task == "en_to_zh" || $0.task == "zh_to_en" }
                XCTAssertFalse(candidates.isEmpty)
            }
            let repeats = mode == "baseline" ? 2 : 1
            var loadedVoice: String?
            for pass in 0..<repeats {
                for fixture in fixtures {
                    let source = try XCTUnwrap(SpeechLanguage(rawValue: fixture.source))
                    let target = try XCTUnwrap(SpeechLanguage(rawValue: fixture.target))
                    let wav = fixture.wav.hasPrefix("/") ? URL(fileURLWithPath: fixture.wav)
                        : fixtureURL.deletingLastPathComponent().appendingPathComponent(fixture.wav)
                    let inputHash = try digest(wav)
                    XCTAssertEqual(inputHash, fixture.wav_sha256)
                    guard inputHash == fixture.wav_sha256 else { throw PipelineError.inference }
                    let selected = mode == "baseline" ? [Candidate(fixture_id: fixture.id, task: "baseline", text: "", repeatIndex: pass)]
                        : candidates.filter { $0.fixture_id == fixture.id }
                    XCTAssertFalse(selected.isEmpty, "Candidate report must cover each fixture")
                    guard !selected.isEmpty else { throw PipelineError.inference }
                    for candidate in selected {
                        if loadedVoice != fixture.target {
                            await speech.unload()
                            let voiceKey = fixture.target == "zh" ? "KAT_HUAYAN_PATH" : "KAT_LESSAC_PATH"
                            let t = ProcessInfo.processInfo.systemUptime
                            try await speech.load(directory: URL(fileURLWithPath: try XCTUnwrap(env[voiceKey])), language: target)
                            load["tts-" + fixture.target] = ProcessInfo.processInfo.systemUptime - t
                            loadedVoice = fixture.target
                        }
                        var asrSeconds = 0.0, mtSeconds = 0.0
                        var transcript = "", translated = candidate.text
                        var firstToken: Double?
                        let audio = try AudioFileImport.read(wav)
                        let chainStart = ProcessInfo.processInfo.systemUptime
                        if mode == "baseline" {
                            var t = ProcessInfo.processInfo.systemUptime
                            let recognition = try await asr.transcribe(audio, language: source)
                            asrSeconds = ProcessInfo.processInfo.systemUptime - t
                            transcript = recognition.text
                            XCTAssertFalse(transcript.isEmpty)
                            t = ProcessInfo.processInfo.systemUptime
                            let translation = try await translator.translate(text: transcript, source: source, target: target)
                            mtSeconds = ProcessInfo.processInfo.systemUptime - t
                            translated = translation.text; firstToken = translation.firstTokenSeconds
                        }
                        XCTAssertFalse(translated.isEmpty)
                        let t = ProcessInfo.processInfo.systemUptime
                        let pcm = try await speech.synthesize(text: translated)
                        let ttsSeconds = ProcessInfo.processInfo.systemUptime - t
                        let chainSeconds = ProcessInfo.processInfo.systemUptime - chainStart
                        XCTAssertGreaterThan(pcm.samples.count, 0)
                        XCTAssertTrue(pcm.samples.allSatisfy(\.isFinite))
                        let name = fixture.id + "-r" + String(candidate.repeatIndex) + "-" + mode + ".wav"
                        try writePCM(pcm, to: output.appendingPathComponent(name))
                        var row: [String: Any] = ["id": fixture.id, "pass": candidate.repeatIndex,
                            "origin": fixture.origin, "source": fixture.source, "target": fixture.target,
                            "inputSHA256": fixture.wav_sha256, "transcript": transcript, "translation": translated,
                            "asrSeconds": asrSeconds, "mtSeconds": mtSeconds, "ttsSeconds": ttsSeconds,
                            "closedTurnSeconds": chainSeconds, "voice": fixture.target == "zh" ? "Huayan" : "Lessac",
                            "outputAudio": name, "outputSHA256": try digest(output.appendingPathComponent(name)),
                            "outputSampleRate": pcm.sampleRate, "outputSamples": pcm.samples.count]
                        if let firstToken { row["mtFirstTokenSeconds"] = firstToken }
                        results.append(row); try save()
                    }
                }
            }
            await asr.unload(); await translator.unload(); await speech.unload()
            try save()
            print("OMNI_FILE_BASELINE_OK mode=\(mode) cases=\(results.count) live=false playback=false")
        } catch {
            await asr.unload(); await translator.unload(); await speech.unload()
            try? save()
            throw error
        }
    }
}
