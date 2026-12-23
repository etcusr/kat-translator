import XCTest
@testable import OfflineCore

final class CompactVoiceCacheTests: XCTestCase {
    func testReuseAndLRUEvictionReturnEachRetiredResourceOnce() {
        var cache = CompactVoiceCache<String, Int>()
        XCTAssertEqual(cache.insert(1, for: "ru"), [])
        XCTAssertEqual(cache.insert(2, for: "en"), [])
        XCTAssertEqual(cache.reuse("ru"), 1)
        XCTAssertEqual(cache.insert(3, for: "es"), [2])
        XCTAssertNil(cache.reuse("en"))
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.discard(except: "ru"), [3])
        XCTAssertEqual(cache.reuse("ru"), 1)
        XCTAssertEqual(cache.insert(4, for: "ru"), [1])
        XCTAssertEqual(cache.discard(), [4])
        XCTAssertEqual(cache.discard(), [])
        XCTAssertEqual(cache.count, 0)
    }

    func testPressureKeepsOnlyActiveAndNextDrainClearsIt() {
        var cache = CompactVoiceCache<String, Int>()
        _ = cache.insert(10, for: "ru"); _ = cache.insert(20, for: "en")
        XCTAssertEqual(cache.discard(except: "en"), [10])
        XCTAssertNil(cache.reuse("ru"))
        XCTAssertEqual(cache.reuse("en"), 20)
        XCTAssertEqual(cache.discard(except: "en"), [])
        XCTAssertEqual(cache.discard(), [20])
        XCTAssertNil(cache.reuse("en"))
    }

    func testCacheRequiresHeadroomAndRespectsMemorySaving() {
        func allowed(_ memory:UInt64 = 16_000_000_000, saving:Bool = false, low:Bool = false,
                     thermal:Bool = true, elapsed:Double = 120) -> Bool {
            CompactVoiceResidencyPolicy.allows(physicalMemory:memory,memorySaving:saving,lowPower:low,
                                               thermalHeadroom:thermal,secondsSinceMemoryPressure:elapsed)
        }
        XCTAssertTrue(allowed())
        XCTAssertFalse(allowed(8_000_000_000))
        XCTAssertFalse(allowed(saving:true))
        XCTAssertFalse(allowed(low:true))
        XCTAssertFalse(allowed(thermal:false))
        XCTAssertFalse(allowed(elapsed:119))
    }
}
