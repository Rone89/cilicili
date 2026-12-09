import Foundation
import XCTest

@testable import bili

final class VideoRangeCacheOptimizationTests: XCTestCase {
    func testCanonicalMediaIdentityUnifiesBilibiliCDNHostsAndSignatures() throws {
        let aliURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/567890123/567890123-1-30080.m4s?e=1700000100&deadline=1700000100&os=ali&sign=aaa111")
        )
        let cosURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/567890123/567890123-1-30080.m4s?e=1700009999&deadline=1700009999&os=cos&sign=bbb222")
        )
        let hwURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/12/34/567890123/567890123-1-30080.m4s?os=hw&uipk=5")
        )
        let akamaiURL = try XCTUnwrap(
            URL(string: "https://upos-hz-mirrorakam.akamaized.net/upgcxcode/12/34/567890123/567890123-1-30080.m4s?e=1700099999")
        )
        let otherStreamURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/567890123/567890123-1-30077.m4s?e=1700000100")
        )
        let nonBiliA = try XCTUnwrap(URL(string: "https://cdn-a.example.invalid/upgcxcode/12/34/567890123/567890123-1-30080.m4s?sig=1"))
        let nonBiliB = try XCTUnwrap(URL(string: "https://cdn-b.example.invalid/upgcxcode/12/34/567890123/567890123-1-30080.m4s?sig=2"))

        let aliID = VideoRangeCache.canonicalMediaIdentity(for: aliURL)
        XCTAssertEqual(aliID, "bili-media:/upgcxcode/12/34/567890123/567890123-1-30080.m4s")
        XCTAssertEqual(VideoRangeCache.canonicalMediaIdentity(for: cosURL), aliID)
        XCTAssertEqual(VideoRangeCache.canonicalMediaIdentity(for: hwURL), aliID)
        XCTAssertEqual(VideoRangeCache.canonicalMediaIdentity(for: akamaiURL), aliID)
        XCTAssertNotEqual(VideoRangeCache.canonicalMediaIdentity(for: otherStreamURL), aliID)
        XCTAssertNotEqual(
            VideoRangeCache.canonicalMediaIdentity(for: nonBiliA),
            VideoRangeCache.canonicalMediaIdentity(for: nonBiliB)
        )
    }

    func testHotMemoryCacheReusesExactAndSubrangeAcrossCDNHostsAndStaysSubMillisecond() async throws {
        let cache = makeCache()
        defer { Task { await cache.clear() } }

        let aliURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/98/76/123456789/123456789-1-30080.m4s?e=1700000100&sign=old")
        )
        let cosURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/98/76/123456789/123456789-1-30080.m4s?e=1700009999&sign=new")
        )
        let payload = Data((0..<4096).map { UInt8($0 & 0xFF) })
        let fullRange = HTTPByteRange(start: 0, endInclusive: 4095)

        let firstResult = try await cache.cachedOrFetchWithSource(url: aliURL, range: fullRange) { payload }
        XCTAssertEqual(firstResult.source, .remote)
        XCTAssertEqual(firstResult.data, payload)

        // Exact hit via a completely different CDN host & refreshed signature — zero loader invocation.
        let crossCDNHit = try await cache.cachedOrFetchWithSource(url: cosURL, range: fullRange) {
            XCTFail("Loader should not run when canonical media segment is hot in memory")
            return Data()
        }
        XCTAssertEqual(crossCDNHit.source, .cache)
        XCTAssertEqual(crossCDNHit.data, payload)

        // Subrange hit directly from hot memory across CDN hosts.
        let subrange = HTTPByteRange(start: 1024, endInclusive: 2047)
        let subrangeData = await cache.data(url: cosURL, range: subrange)
        XCTAssertEqual(subrangeData, payload.subdata(in: 1024..<2048))

        let statsBeforeBench = await cache.hotMemoryStatistics()
        XCTAssertEqual(statsBeforeBench.entryCount, 1)
        XCTAssertEqual(statsBeforeBench.bytes, 4096)
        XCTAssertGreaterThanOrEqual(statsBeforeBench.hits, 2)

        // Benchmark 200 hot-memory reads across CDN aliases.
        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<200 {
            let hit = await cache.data(url: cosURL, range: fullRange)
            XCTAssertEqual(hit?.count, 4096)
        }
        let averageMs = ((CFAbsoluteTimeGetCurrent() - start) * 1000.0) / 200.0
        XCTAssertLessThan(averageMs, 1.0, "Hot memory lookup should stay sub-millisecond (got \(averageMs) ms)")
    }

    func testDiskPersistenceReloadsCrossCDNAfterHotMemoryClearAndTracksBytes() async throws {
        let cache = makeCache()
        defer { Task { await cache.clear() } }

        let hwURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/11/22/223344556/223344556-1-30280.m4s?sign=alpha")
        )
        let aliURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/11/22/223344556/223344556-1-30280.m4s?sign=beta")
        )
        let range = HTTPByteRange(start: 4096, endInclusive: 8191)
        let payload = Data(repeating: 0x5A, count: 4096)

        await cache.store(payload, url: hwURL, range: range)
        await cache.waitForPendingDiskWrites()

        let diskStats = await cache.statistics()
        XCTAssertEqual(diskStats.entryCount, 1)
        XCTAssertEqual(diskStats.estimatedBytes, 4096)

        // Simulate memory pressure eviction of hot RAM layer.
        await cache.clearHotMemoryCache()
        let emptyHot = await cache.hotMemoryStatistics()
        XCTAssertEqual(emptyHot.entryCount, 0)
        XCTAssertEqual(emptyHot.bytes, 0)

        // Reading via a different CDN host reloads from disk and promotes back into hot RAM.
        let reloaded = await cache.data(url: aliURL, range: range)
        XCTAssertEqual(reloaded, payload)
        let repopulatedHot = await cache.hotMemoryStatistics()
        XCTAssertEqual(repopulatedHot.entryCount, 1)
        XCTAssertEqual(repopulatedHot.bytes, 4096)
    }

    func testInvalidatePurgesHotMemoryAndDiskAcrossCDNAliases() async throws {
        let cache = makeCache()
        defer { Task { await cache.clear() } }

        let aliURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/55/66/667788990/667788990-1-30080.m4s?sign=1")
        )
        let cosURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/55/66/667788990/667788990-1-30080.m4s?sign=2")
        )
        let range = HTTPByteRange(start: 0, endInclusive: 2047)
        let payload = Data(repeating: 0x3C, count: 2048)

        await cache.store(payload, url: aliURL, range: range)
        await cache.waitForPendingDiskWrites()
        let preInvalidation = await cache.data(url: cosURL, range: range)
        XCTAssertEqual(preInvalidation, payload)

        await cache.invalidate(urls: [aliURL.absoluteString])
        let postInvalidation = await cache.data(url: cosURL, range: range)
        XCTAssertNil(postInvalidation)

        let hotStats = await cache.hotMemoryStatistics()
        XCTAssertEqual(hotStats.entryCount, 0)
        let diskStats = await cache.statistics()
        XCTAssertEqual(diskStats.estimatedBytes, 0)
    }

    private func makeCache() -> VideoRangeCache {
        VideoRangeCache(
            rootURL: FileManager.default.temporaryDirectory.appendingPathComponent(
                "VideoRangeCacheOpt-\(UUID().uuidString)", isDirectory: true
            )
        )
    }
}
