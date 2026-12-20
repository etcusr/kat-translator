import XCTest
import OfflineCore
@testable import Kat_translator

final class CompactModelsIntegrationTests: XCTestCase {
    @MainActor func testDeviceProbeAndBundledVox() async throws {
        guard ProcessInfo.processInfo.environment["KAT_COMPACT_INTEGRATION"] == "1" else { throw XCTSkip("Opt-in compact model integration") }
        let probe = await DeviceProbe.run()
        XCTAssertGreaterThan(probe.cpuGbps, 0)
        XCTAssertGreaterThan(probe.gpuGbps, 0)
        XCTAssertGreaterThan(probe.estimate9B, 0)
        let url = try XCTUnwrap(Bundle.main.url(forResource: VoxNexus.filename, withExtension: nil))
        let router = RoutedTranslationBackend()
        try await router.load(modelURL: url, model: .voxNexus)
        let english = try await router.translate(text: "Поезд отправляется завтра.", source: .russian, target: .english)
        let russian = try await router.translate(text: "The train leaves tomorrow.", source: .english, target: .russian)
        await router.unload()
        XCTAssertTrue(english.text.localizedCaseInsensitiveContains("train"), english.text)
        XCTAssertTrue(russian.text.localizedCaseInsensitiveContains("поезд"), russian.text)
    }
}
