import CryptoKit
import XCTest
@testable import OfflineCore
final class ExpandedVoiceIntegrationTests: XCTestCase {
    private var root: URL { (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() } }
    func testBundledCatalogHasManifestPreviewAndMatchingLanguageCapability() throws {
        let url = root.appendingPathComponent("assets/catalogs/additional-voices.json")
        let voices = try JSONDecoder().decode([VoicePackageDefinition].self, from: Data(contentsOf: url))
        _ = try VoicePackageCatalog(voices)
        XCTAssertGreaterThan(voices.count, 15)
        let packages = try JSONDecoder().decode([ModelPackage].self, from: Data(contentsOf: root.appendingPathComponent("assets/catalogs/voice-manifests.json")))
        for voice in voices {
            XCTAssertEqual(SpeechLanguage(rawValue: voice.language)?.hasVoice, true, voice.id)
            XCTAssertTrue(packages.contains { $0.id == voice.id }, voice.id)
            for code in voice.languageAliases?.keys.map({ $0 }) ?? [voice.language] {
                XCTAssertEqual(SpeechLanguage(rawValue: code)?.hasVoice, true, code)
                let suffix = voice.languageAliases == nil ? "" : "-" + code
                XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("assets/bundled/VoicePreviews/" + voice.id + suffix + ".m4a").path), voice.id + suffix)
            }
        }
        // Existing assignments retain their stable model IDs and are not replaced by expansion.
        XCTAssertTrue(Set(voices.filter { $0.languageAliases == nil }.map(\.language)).isDisjoint(with: ["ru", "en", "th", "zh", "ban"]))
    }
    func testRealMMSPreviewTextSurvivesNativeAlphabetValidation() throws {
        guard ProcessInfo.processInfo.environment["OT_TTS_FIXTURES"] == "1" else { throw XCTSkip("Downloaded voice fixtures are opt-in") }
        let voices = try JSONDecoder().decode([VoicePackageDefinition].self, from: Data(contentsOf: root.appendingPathComponent("assets/catalogs/additional-voices.json")))
        // The preparation script writes one local report per language.
        // The published repository intentionally does not contain transcripts.
        struct Sample: Decodable {
            let id, language, status, text: String
            let missingLetters: [String]
            let parts: [VoicePackagePart]
        }
        let reports = ProcessInfo.processInfo.environment["OT_TTS_REPORTS"].map { URL(fileURLWithPath: $0) }
            ?? root.appendingPathComponent(".build/tts-round2")
        let assets = ProcessInfo.processInfo.environment["OFFLINE_ASSET_TEST_ROOT"]
            .map { URL(fileURLWithPath: $0) } ?? root
        for voice in voices where voice.kind == .files && voice.id.hasPrefix("mms-tts-") {
            let code = voice.id.replacingOccurrences(of: "mms-tts-", with: "").replacingOccurrences(of: "-onnx", with: "")
            let report = reports.appendingPathComponent(voice.language + "-result.json")
            let sample = try JSONDecoder().decode(Sample.self, from: Data(contentsOf: report))
            XCTAssertEqual(sample.id, voice.id)
            XCTAssertEqual(sample.language, voice.language)
            XCTAssertEqual(sample.parts, voice.parts, voice.id)
            XCTAssertEqual(sample.status, "ok", voice.id)
            XCTAssertTrue(sample.missingLetters.isEmpty, voice.id)
            XCTAssertFalse(sample.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, voice.id)
            let file = assets.appendingPathComponent("model-store/downloads/tts-round2/mms-" + code + "/tokens.txt")
            let data = try Data(contentsOf: file)
            let part = try XCTUnwrap(voice.parts.first { $0.path == "tokens.txt" })
            XCTAssertEqual(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), part.sha256, voice.id)
            let tokens = try XCTUnwrap(String(data: data, encoding: .utf8))
            XCTAssertNoThrow(try MMSSpeechText.prepare(sample.text, tokens: tokens, language: voice.language), voice.id)
        }
    }
}
