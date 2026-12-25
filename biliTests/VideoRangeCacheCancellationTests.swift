import Foundation
import XCTest

@testable import bili

final class VideoRangeCacheCancellationTests: XCTestCase {
    func testCancelledJoinedConsumerDoesNotCancelExternalOwner() async throws {
        let cache = makeCache()
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/\(UUID().uuidString).m4s"))
        let range = HTTPByteRange(start: 0, endInclusive: 15)
        let owner = await cache.reserveExternalFetch(url: url, range: range, maxCacheBytes: 100)
        guard case .reserved(let token) = owner else { return XCTFail("Missing owner") }
        let joined = await cache.reserveExternalFetch(url: url, range: range, maxCacheBytes: 100)
        guard case .pending(let lease) = joined else { return XCTFail("Missing join") }
        let cancelled = expectation(description: "Joined consumer exits before owner completes")
        let consumer = Task {
            do {
                _ = try await lease.value
                XCTFail("Cancelled consumer returned data")
            } catch { XCTAssertTrue(error is CancellationError) }
            cancelled.fulfill()
        }
        consumer.cancel()
        await fulfillment(of: [cancelled], timeout: 2)
        let next = await cache.reserveExternalFetch(url: url, range: range, maxCacheBytes: 100)
        guard case .pending(let nextLease) = next else { return XCTFail("Owner was cancelled") }
        let data = Data(repeating: 4, count: 16)
        await cache.finishExternalFetch(token, data: data)
        let received = try await nextLease.value
        XCTAssertEqual(received, data)
        await cache.clear()
    }
    func testLateExternalCompletionCannotOverwriteReplacementGeneration() async throws {
        let cache = makeCache()
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/\(UUID().uuidString).m4s"))
        let range = HTTPByteRange(start: 0, endInclusive: 15)
        let first = await cache.reserveExternalFetch(url: url, range: range, maxCacheBytes: 100)
        guard case .reserved(let old) = first else { return XCTFail("Missing old owner") }
        await cache.invalidate(urls: [url.absoluteString])
        let second = await cache.reserveExternalFetch(url: url, range: range, maxCacheBytes: 100)
        guard case .reserved(let new) = second else { return XCTFail("Missing new owner") }
        await cache.finishExternalFetch(old, data: Data(repeating: 1, count: 16))
        let next = await cache.reserveExternalFetch(url: url, range: range, maxCacheBytes: 100)
        guard case .pending(let lease) = next else { return XCTFail("Stale completion entered cache") }
        await cache.failExternalFetch(old, error: CancellationError())
        let expected = Data(repeating: 2, count: 16)
        await cache.finishExternalFetch(new, data: expected)
        let received = try await lease.value
        XCTAssertEqual(received, expected)
        await cache.clear()
    }
    func testVideoRangeStreamCacheCollectorConcurrentAppendCancelAndFinishDoNotLeakFiles() async throws {
        let fm = FileManager.default
        let cacheDirectory = fm.temporaryDirectory.appendingPathComponent(
            "cc.bili.hls-stream-cache", isDirectory: true)
        let beforeFiles = Set(
            (try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil).map(\.lastPathComponent))
                ?? [])
        let chunk = Data(repeating: 0xAB, count: 8 * 1024)

        for iteration in 0..<40 {
            let isFileBacked = iteration.isMultiple(of: 2)
            let range = isFileBacked
                ? HTTPByteRange(start: 0, endInclusive: 1_600_000 - 1)
                : HTTPByteRange(start: 0, endInclusive: 64 * 1024 - 1)
            let cacheLimit: Int64 = isFileBacked ? 2_000_000 : 128 * 1024
            let collector = try XCTUnwrap(VideoRangeStreamCacheCollector(range: range, cacheLimit: cacheLimit))
            let finishedPayload = await withTaskGroup(of: VideoRangeStreamCachePayload?.self) { group in
                for _ in 0..<8 {
                    group.addTask {
                        try? collector.append(chunk)
                        return nil
                    }
                }
                group.addTask {
                    collector.cancel()
                    return nil
                }
                group.addTask {
                    try? collector.finish()
                }
                var payload: VideoRangeStreamCachePayload?
                for await item in group where item != nil {
                    payload = item
                }
                return payload
            }
            finishedPayload?.cleanup()
            collector.cancel()
        }

        // Verify deterministic concurrent appends produce exact byte count without corruption.
        let exactCollector = try XCTUnwrap(
            VideoRangeStreamCacheCollector(
                range: HTTPByteRange(start: 0, endInclusive: 1_600_000 - 1), cacheLimit: 2_000_000))
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<12 {
                group.addTask {
                    try? exactCollector.append(chunk)
                }
            }
        }
        let exactPayload = try XCTUnwrap(try exactCollector.finish())
        defer { exactPayload.cleanup() }
        XCTAssertEqual(try exactPayload.loadData().count, 12 * chunk.count)
        XCTAssertNil(try exactCollector.finish())
        exactCollector.cancel()
        XCTAssertEqual(exactPayload.byteCount, 12 * chunk.count)
        exactPayload.cleanup()

        let afterFiles = Set(
            (try? fm.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: nil).map(\.lastPathComponent))
                ?? [])
        XCTAssertEqual(afterFiles.subtracting(beforeFiles), [], "Temp files leaked from VideoRangeStreamCacheCollector")
    }
    private func makeCache() -> VideoRangeCache {
        VideoRangeCache(
            rootURL: FileManager.default.temporaryDirectory.appendingPathComponent(
                "RangeCancellation-\(UUID().uuidString)"))
    }
}
