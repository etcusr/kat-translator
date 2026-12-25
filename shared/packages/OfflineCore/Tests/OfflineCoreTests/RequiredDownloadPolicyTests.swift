import XCTest
@testable import OfflineCore

final class RequiredDownloadPolicyTests: XCTestCase {
    func testFreshLocalAndExplicitWiFiConsent() {
        XCTAssertTrue(RequiredDownloadPolicy.canStart(fresh: true, allLocal: true,
            includesUncachedODR: false, approved: false, network: .offline))
        XCTAssertFalse(RequiredDownloadPolicy.canStart(fresh: false, allLocal: true,
            includesUncachedODR: false, approved: true, network: .wifi))
        for network in [DownloadNetworkState.unknown, .offline, .cellular, .expensive] {
            XCTAssertFalse(RequiredDownloadPolicy.canStart(fresh: true, allLocal: false,
                includesUncachedODR: false, approved: true, network: network))
        }
        XCTAssertFalse(RequiredDownloadPolicy.canStart(fresh: true, allLocal: false,
            includesUncachedODR: false, approved: false, network: .wifi))
        XCTAssertTrue(RequiredDownloadPolicy.canStart(fresh: true, allLocal: false,
            includesUncachedODR: false, approved: true, network: .wired))
        XCTAssertTrue(RequiredDownloadPolicy.canStart(fresh: true, allLocal: false,
            includesUncachedODR: false, approved: true, network: .wifi))
        XCTAssertFalse(RequiredDownloadPolicy.canStart(fresh: true, allLocal: false,
            includesUncachedODR: true, approved: true, network: .wifi))
    }
    func testAutomaticWiFiPolicyPersistsUntilExplicitConsent() {
        XCTAssertTrue(RequiredDownloadPolicy.wiFiOnly(previous: false, initiation: .automaticWiFiOnly))
        XCTAssertTrue(RequiredDownloadPolicy.wiFiOnly(previous: true, initiation: nil))
        XCTAssertFalse(RequiredDownloadPolicy.wiFiOnly(previous: true, initiation: .userConfirmed))
        XCTAssertFalse(RequiredDownloadPolicy.wiFiOnly(previous: false, initiation: nil))
    }
}
