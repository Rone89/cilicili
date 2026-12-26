import Foundation
import XCTest

@testable import bili

final class BiliAPIResponseMemoryCacheTests: XCTestCase {
    func testFreshMissPreservesStaleFallbackAndAccounting() async {
        let cache = BiliAPIResponseMemoryCache()
        let start = Date(timeIntervalSince1970: 1_000)
        let payload = Data("cached profile".utf8)
        await cache.store(
            payload, for: "profile", policy: BiliAPIResponseCachePolicy(freshTTL: 30, staleTTL: 300), now: start)
        // This is the transport's actual lookup order: fresh, then stale.
        let fresh = await cache.freshData(for: "profile", now: start.addingTimeInterval(31))
        let stale = await cache.staleData(for: "profile", now: start.addingTimeInterval(31))
        let statistics = await cache.statistics(now: start.addingTimeInterval(31))
        XCTAssertNil(fresh)
        XCTAssertEqual(stale, payload)
        XCTAssertEqual(statistics.count, 1)
        XCTAssertEqual(statistics.estimatedBytes, payload.count)
        XCTAssertEqual(statistics.freshCount, 0)
        XCTAssertEqual(statistics.staleCount, 1)
        XCTAssertEqual(statistics.staleHits, 1)
        XCTAssertEqual(statistics.misses, 1)
        XCTAssertEqual(statistics.evictions, 0)
    }
    func testDataIsEvictedOnlyAfterFinalExpiration() async {
        let cache = BiliAPIResponseMemoryCache()
        let start = Date(timeIntervalSince1970: 1_000)
        let payload = Data("cached profile".utf8)
        await cache.store(
            payload, for: "profile", policy: BiliAPIResponseCachePolicy(freshTTL: 30, staleTTL: 300), now: start)
        let boundary = await cache.staleData(for: "profile", now: start.addingTimeInterval(300))
        let expiredFresh = await cache.freshData(for: "profile", now: start.addingTimeInterval(301))
        let expiredStale = await cache.staleData(for: "profile", now: start.addingTimeInterval(301))
        let statistics = await cache.statistics(now: start.addingTimeInterval(301))
        XCTAssertEqual(boundary, payload)
        XCTAssertNil(expiredFresh)
        XCTAssertNil(expiredStale)
        XCTAssertEqual(statistics.count, 0)
        XCTAssertEqual(statistics.estimatedBytes, 0)
        XCTAssertEqual(statistics.evictions, 1)
    }
    func testFreshBoundaryAndReplacementUseTheNewLifetime() async {
        let cache = BiliAPIResponseMemoryCache()
        let start = Date(timeIntervalSince1970: 1_000)
        let policy = BiliAPIResponseCachePolicy(freshTTL: 30, staleTTL: 300)
        await cache.store(Data("old".utf8), for: "profile", policy: policy, now: start)
        let boundary = await cache.freshData(for: "profile", now: start.addingTimeInterval(30))
        XCTAssertEqual(boundary, Data("old".utf8))
        let replacement = Data("new profile".utf8)
        await cache.store(replacement, for: "profile", policy: policy, now: start.addingTimeInterval(31))
        let fresh = await cache.freshData(for: "profile", now: start.addingTimeInterval(60))
        let statistics = await cache.statistics(now: start.addingTimeInterval(60))
        XCTAssertEqual(fresh, replacement)
        XCTAssertEqual(statistics.estimatedBytes, replacement.count)
        XCTAssertEqual(statistics.count, 1)
        XCTAssertEqual(statistics.freshCount, 1)
    }
    func testStatisticsDoesNotTrimStillReusableStaleData() async {
        let cache = BiliAPIResponseMemoryCache()
        let start = Date(timeIntervalSince1970: 1_000)
        let payload = Data("cached profile".utf8)
        await cache.store(
            payload, for: "profile", policy: BiliAPIResponseCachePolicy(freshTTL: 30, staleTTL: 300), now: start)
        let statistics = await cache.statistics(now: start.addingTimeInterval(31))
        let stale = await cache.staleData(for: "profile", now: start.addingTimeInterval(31))
        XCTAssertEqual(statistics.staleCount, 1)
        XCTAssertEqual(statistics.evictions, 0)
        XCTAssertEqual(stale, payload)
    }

    func testPromotionPreservesOriginalDeadlines() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = BiliAPIResponseDiskCache(directoryURL: directory)
        let memory = BiliAPIResponseMemoryCache()
        let objects = BiliAPIDecodedObjectCache()
        let start = Date(timeIntervalSince1970: 1_000)
        let payload = Data([7])
        disk.store(payload, for: "key", policy: .detail, now: start)
        await disk.waitForPendingWrites()
        let promotion = start.addingTimeInterval(299)
        let hit = try XCTUnwrap(disk.load(for: "key", allowingStale: false, now: promotion))
        let remaining = hit.remainingPolicy(cappedBy: .detail, at: promotion)
        XCTAssertEqual(remaining.freshTTL, 1)
        XCTAssertEqual(remaining.staleTTL, 3301)
        await memory.store(hit.data, for: "key", policy: remaining, now: promotion)
        let cached = await memory.freshEntry(for: "key", now: promotion)
        let entry = try XCTUnwrap(cached)
        XCTAssertEqual(entry.data, payload)
        let decodedAt = promotion.addingTimeInterval(0.5)
        objects.store(7, for: "key", policy: entry.remainingPolicy(cappedBy: .detail, at: decodedAt), now: decodedAt)
        XCTAssertEqual(objects.freshValue(for: "key", as: Int.self, now: start.addingTimeInterval(300)), 7)

        let stale = start.addingTimeInterval(301)
        let expired = start.addingTimeInterval(3601)
        let freshBytes = await memory.freshData(for: "key", now: stale)
        let staleBytes = await memory.staleData(for: "key", now: expired)
        XCTAssertNil(freshBytes)
        XCTAssertNil(staleBytes)
        XCTAssertNil(objects.freshValue(for: "key", as: Int.self, now: stale))
        XCTAssertEqual(objects.staleValue(for: "key", as: Int.self, now: stale), 7)
        XCTAssertNil(objects.staleValue(for: "key", as: Int.self, now: expired))
    }
}
