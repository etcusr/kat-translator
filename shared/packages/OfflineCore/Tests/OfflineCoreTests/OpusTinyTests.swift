import XCTest
@testable import OfflineCore

final class OpusTinyTests: XCTestCase {
    func testAutomaticFallbackAndExactDirections() {
        let tiny = TranslationModel.opusTiny
        XCTAssertEqual(TranslationModel.restoredSelection(tiny.rawValue), tiny)
        XCTAssertEqual(Set(TranslationLanguage.supported(by: tiny).map(\.id)), ["ru", "en"])
        XCTAssertNil(OpusTiny.route(.english, .chinese))
        XCTAssertNil(OpusTiny.route(.russian, .russian))
        for (src, dst, direction) in [(SpeechLanguage.english, SpeechLanguage.russian, "en-ru"), (.russian, .english, "ru-en")] {
            let route = OpusTiny.route(src, dst)
            XCTAssertEqual(route?.direction, direction)
            XCTAssertEqual(route?.marker(dst.rawValue), "")
            for strong in [false, true] {
                XCTAssertEqual(AutoTranslation.resolve(source: src, target: dst, strongDevice: strong,
                                                      installed: { $0 == tiny }, directionInstalled: { _, _ in false }), tiny)
                XCTAssertEqual(AutoTranslation.resolve(source: src, target: dst, strongDevice: strong, memory: 8_000_000_000,
                                                     installed: { _ in true }, directionInstalled: { _, _ in true }),
                               strong ? .index9B : .voxNexus)
            }
        }
        XCTAssertEqual(OpusTiny.archiveBytes, 35_352_200)
        XCTAssertGreaterThan(OpusTiny.installedBytes, 41_519_550)
    }

    func testImportRejectsUnexpectedArchive() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let url = base.appendingPathComponent(OpusTiny.filename)
        try Data("invalid".utf8).write(to: url)
        let store = PackageStore(root: base)
        do {
            _ = try await OpusTiny.install(url, in: store)
            XCTFail("Accepted invalid archive")
        } catch PackageError.integrity {}
        let installed = try await OpusTiny.installed(in: store)
        XCTAssertNil(installed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }
}
