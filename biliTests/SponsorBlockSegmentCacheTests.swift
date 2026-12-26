import XCTest

@testable import bili

final class SponsorBlockSegmentCacheTests: XCTestCase {
    func testUpdatingAtCapacityKeepsUnrelatedSegments() {
        let cache = SponsorBlockSegmentCache()
        for index in 0..<64 { cache.set(key: String(index), segments: []) }
        let segment = SponsorBlockSegment(
            uuid: "updated", category: "sponsor", actionType: "skip", startTime: 0, endTime: 10)
        cache.set(key: "1", segments: [segment])
        XCTAssertEqual(cache.get(key: "1"), [segment])
        XCTAssertEqual((0..<64).filter { cache.get(key: String($0)) != nil }.count, 64)
    }

    func testOverflowOnlyEvictsTheEntryExpiringFirst() {
        let cache = SponsorBlockSegmentCache()
        let segment = SponsorBlockSegment(
            uuid: "keep", category: "sponsor", actionType: "skip", startTime: 0, endTime: 10)
        for index in 0..<64 { cache.set(key: String(index), segments: index == 32 ? [] : [segment]) }
        cache.set(key: "next", segments: [segment])
        XCTAssertNil(cache.get(key: "32"))
        XCTAssertEqual(cache.get(key: "next"), [segment])
        XCTAssertEqual((0..<64).filter { cache.get(key: String($0)) != nil }.count, 63)
        cache.clear()
        XCTAssertNil(cache.get(key: "next"))
    }
}
