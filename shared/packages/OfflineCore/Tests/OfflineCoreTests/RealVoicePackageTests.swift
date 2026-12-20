import XCTest
@testable import OfflineCore
final class RealVoicePackageTests: XCTestCase {
    func testPinnedVoiceArchivesWithProductionManifests() async throws {
        guard let project = ProcessInfo.processInfo.environment["OFFLINE_ASSET_TEST_ROOT"] else { throw XCTSkip("Optional verified upstream assets are not downloaded in ordinary unit tests") }
        let root = URL(fileURLWithPath: project)
        let packages = try JSONDecoder().decode([ModelPackage].self, from: Data(contentsOf: root.appendingPathComponent("assets/catalogs/voice-manifests.json")))
        let definitions = try JSONDecoder().decode([VoicePackageDefinition].self,
            from: Data(contentsOf: root.appendingPathComponent("assets/catalogs/additional-voices.json")))
        let downloads = root.appendingPathComponent("model-store/downloads")
        let additional = downloads.appendingPathComponent("tts-round2")
        let store = PackageStore(root: root.appendingPathComponent(".build/verified-voices"))
        for package in packages {
            let definition = definitions.first { $0.id == package.id }
            let directory: URL
            if let existing = try await store.readyDirectory(for: package) {
                directory = existing
            } else if let preparation = definition?.piperPreparation {
                let name = String(package.id.dropFirst("piper-".count))
                let model = additional.appendingPathComponent(name).appendingPathComponent(name + ".onnx")
                directory = try await store.installPiper(model: model, preparation: preparation, package: package)
            } else if definition?.kind == .files || package.id == "mms-tts-ban-onnx" {
                let files = Dictionary(uniqueKeysWithValues: package.files.map { file in
                    (file.path, downloadedFile(package.id, file.path, downloads: downloads))
                })
                directory = try await store.install(files: files, package: package)
            } else {
                let base = definition == nil ? downloads : additional
                let archive = base.appendingPathComponent(package.archiveRoot + ".tar.bz2")
                directory = try await store.install(archive: archive, package: package)
            }
            let ready = try await store.readyDirectory(for: package)
            XCTAssertEqual(ready, directory, package.id)
            XCTAssertFalse(package.files.isEmpty, package.id)
            for file in package.files {
                XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent(file.path).path), file.path)
            }
        }
    }

    private func downloadedFile(_ id: String, _ path: String, downloads: URL) -> URL {
        if id == "mms-tts-ban-onnx" { return downloads.appendingPathComponent("mms-ban-" + path) }
        if id == "omnivoice-q8-base" { return downloads.appendingPathComponent("omnivoice/" + path) }
        let folder = id.replacingOccurrences(of: "mms-tts-", with: "mms-").replacingOccurrences(of: "-onnx", with: "")
        return downloads.appendingPathComponent("tts-round2/" + folder + "/" + path)
    }
}
