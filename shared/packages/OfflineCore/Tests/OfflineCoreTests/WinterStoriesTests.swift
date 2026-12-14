import XCTest
@testable import OfflineCore

final class WinterStoriesTests: XCTestCase {
    func testEveryCycleCoversAllSevenWithoutAdjacentSettings() {
        for start in WinterStories.Clip.allCases {
            var deck = WinterStories(previous: start)
            var last = start.setting
            for _ in 0..<100 {
                var set = Set<Int>()
                for _ in 0..<7 {
                    let pick = deck.next()
                    XCTAssertNotEqual(pick.setting, last)
                    XCTAssertTrue(set.insert(pick.rawValue).inserted)
                    last = pick.setting
                }
                XCTAssertEqual(set, Set(0...6))
            }
        }
    }

    func testLocalMotionAndReducedMotionResources() throws {
        for clip in WinterStories.Clip.allCases {
            let video = try XCTUnwrap(clip.movie)
            let poster = try XCTUnwrap(clip.still)
            XCTAssertTrue(video.isFileURL && poster.isFileURL)
            XCTAssertGreaterThan(try video.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, 0)
            XCTAssertGreaterThan(try poster.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, 0)
        }
    }
}
