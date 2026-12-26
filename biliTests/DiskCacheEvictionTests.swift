import Foundation
import XCTest

@testable import bili

final class DiskCacheEvictionTests: XCTestCase {
    func testScanDoesNotOverwriteAConcurrentReadOrDoubleCountReplacements() {
        var index = DiskCacheFileIndex(capacityBytes: 100)
        index.record("active", bytes: 12)
        index.mergeScannedFiles([
            "active": .init(bytes: 10, lastAccess: .distantPast),
            "idle": .init(bytes: 20, lastAccess: .distantPast),
        ])
        XCTAssertEqual(index.totalBytes, 32)
        index.record("active", bytes: 5)
        XCTAssertEqual(index.totalBytes, 25)
        XCTAssertEqual(index.evict(to: 5), ["idle"])
        XCTAssertEqual(index.totalBytes, 5)
        index.clear()
        XCTAssertTrue(index.isIndexed)
        XCTAssertEqual(index.totalBytes, 0)
    }

    func testImageReadAfterReopeningProtectsOlderFileFromEviction() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let initial = RemoteImageFastDiskCache(directoryURL: directory)
        for key in ["read", "untouched"] { initial.store(Data([1, 2, 3]), forIdentity: key) }
        await initial.waitForPendingWrites()
        for (key, age) in [("read", 600), ("untouched", 300)] {
            let url = directory.appending(path: RemoteImageFastDiskCache.fileKey(for: key))
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-Double(age))],
                ofItemAtPath: url.path)
        }
        let cache = RemoteImageFastDiskCache(directoryURL: directory)
        await cache.waitForPendingWrites()
        XCTAssertNotNil(cache.existingFileURL(forIdentity: "read"))
        cache.trim(to: 3)
        await cache.waitForPendingWrites()
        XCTAssertNotNil(cache.existingFileURL(forIdentity: "read"))
        XCTAssertNil(cache.existingFileURL(forIdentity: "untouched"))
        XCTAssertEqual(cache.currentDiskUsage, 3)
    }

    func testImageCacheRecoversAfterDirectoryPurge() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = RemoteImageFastDiskCache(directoryURL: directory)
        cache.store(Data([1]), forIdentity: "old")
        await cache.waitForPendingWrites()
        try FileManager.default.removeItem(at: directory)
        cache.store(Data([2, 3]), forIdentity: "new")
        await cache.waitForPendingWrites()
        XCTAssertNil(cache.existingFileURL(forIdentity: "old"))
        XCTAssertEqual(cache.currentDiskUsage, 2)
        let url = try XCTUnwrap(cache.existingFileURL(forIdentity: "new"))
        XCTAssertEqual(try Data(contentsOf: url), Data([2, 3]))
    }

    func testAPICacheRecoversAfterDirectoryPurge() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = BiliAPIResponseDiskCache(directoryURL: directory)
        cache.store(Data([1]), for: "old", policy: .detail)
        await cache.waitForPendingWrites()
        try FileManager.default.removeItem(at: directory)
        cache.store(Data([2, 3]), for: "new", policy: .detail)
        await cache.waitForPendingWrites()
        XCTAssertEqual(cache.currentDiskUsage, 18)
        XCTAssertEqual(cache.load(for: "new", allowingStale: false)?.data, Data([2, 3]))
    }

    func testExpiredReadCannotDeleteQueuedReplacement() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = DispatchQueue(label: "test.api-cache.replacement")
        let cache = BiliAPIResponseDiskCache(directoryURL: directory, targetQueue: target)
        let now = Date()
        cache.store(Data([1]), for: "key", policy: .detail, now: now.addingTimeInterval(-4000))
        await cache.waitForPendingWrites()

        target.suspend()
        let replacement = Data([2, 3])
        cache.store(replacement, for: "key", policy: .detail, now: now)
        let expired = cache.load(for: "key", allowingStale: true, now: now)
        target.resume()
        await cache.waitForPendingWrites()

        XCTAssertNil(expired)
        XCTAssertEqual(cache.load(for: "key", allowingStale: false, now: now)?.data, replacement)
        XCTAssertEqual(cache.currentDiskUsage, replacement.count + 16)
    }

    func testNewAPIResponseSurvivesAutomaticTrimAfterReopening() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let payload = Data(repeating: 7, count: 1_600_000)
        let initial = BiliAPIResponseDiskCache(directoryURL: directory)
        for key in ["a", "b", "c"] { initial.store(payload, for: key, policy: .detail) }
        await initial.waitForPendingWrites()
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-600)], ofItemAtPath: file.path)
        }
        let cache = BiliAPIResponseDiskCache(directoryURL: directory, capacityBytes: 2 * 1024 * 1024)
        await cache.waitForPendingWrites()
        cache.store(payload, for: "new", policy: .detail)
        await cache.waitForPendingWrites()
        XCTAssertTrue(cache.load(for: "new", allowingStale: false)?.data == payload)
        XCTAssertLessThanOrEqual(cache.currentDiskUsage, cache.capacityBytes)
    }

    func testVideoRangeCacheRecoversAfterDirectoryPurge() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = VideoRangeCache(rootURL: directory)
        let oldURL = try XCTUnwrap(URL(string: "https://fixture.invalid/video-old.m4s"))
        let newURL = try XCTUnwrap(URL(string: "https://fixture.invalid/video-new.m4s"))
        let range = HTTPByteRange(start: 0, endInclusive: 2)
        await cache.store(Data([1, 2, 3]), url: oldURL, range: range)
        await cache.waitForPendingDiskWrites()
        await cache.clearHotMemoryCache()

        try FileManager.default.removeItem(at: directory)
        await cache.store(Data([4, 5]), url: newURL, range: HTTPByteRange(start: 0, endInclusive: 1))
        await cache.waitForPendingDiskWrites()
        await cache.clearHotMemoryCache()

        let stats = await cache.statistics()
        XCTAssertEqual(stats.entryCount, 1)
        XCTAssertEqual(stats.estimatedBytes, 2)
        let missing = await cache.data(url: oldURL, range: range)
        XCTAssertNil(missing)
        let reloaded = await cache.data(url: newURL, range: HTTPByteRange(start: 0, endInclusive: 1))
        XCTAssertEqual(reloaded, Data([4, 5]))
    }

    func testVideoRangeCacheReadAfterReopeningProtectsOlderFileFromEviction() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let readURL = try XCTUnwrap(URL(string: "https://fixture.invalid/range-read.m4s"))
        let untouchedURL = try XCTUnwrap(URL(string: "https://fixture.invalid/range-untouched.m4s"))
        let range = HTTPByteRange(start: 0, endInclusive: 2)
        let initial = VideoRangeCache(rootURL: directory)
        await initial.store(Data([1, 2, 3]), url: readURL, range: range)
        await initial.store(Data([4, 5, 6]), url: untouchedURL, range: range)
        await initial.waitForPendingDiskWrites()

        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2)
        for file in files {
            let data = try Data(contentsOf: file)
            let age: TimeInterval = data == Data([1, 2, 3]) ? 600 : 300
            try FileManager.default.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: file.path)
        }

        let reopened = VideoRangeCache(rootURL: directory)
        await reopened.waitForPendingDiskWrites()
        let hit = await reopened.data(url: readURL, range: range)
        XCTAssertEqual(hit, Data([1, 2, 3]))
        await reopened.clearHotMemoryCache()
        await reopened.trim(to: 3)
        let stats = await reopened.statistics()
        XCTAssertEqual(stats.estimatedBytes, 3)
        let readAfterTrim = await reopened.data(url: readURL, range: range)
        let untouchedAfterTrim = await reopened.data(url: untouchedURL, range: range)
        XCTAssertEqual(readAfterTrim, Data([1, 2, 3]))
        XCTAssertNil(untouchedAfterTrim)
    }

    func testVideoRangeCacheMissingFileReadDoesNotRemoveQueuedReplacement() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = DispatchQueue(label: "test.video-range-cache.replacement")
        let cache = VideoRangeCache(rootURL: directory, targetQueue: target)
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/range-replace.m4s"))
        let range = HTTPByteRange(start: 0, endInclusive: 1)
        await cache.store(Data([1, 2]), url: url, range: range)
        await cache.waitForPendingDiskWrites()
        await cache.clearHotMemoryCache()

        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: file)
        }
        target.suspend()
        await cache.store(Data([8, 9]), url: url, range: range)
        await cache.clearHotMemoryCache()
        let missDuringSuspend = await cache.data(url: url, range: range)
        target.resume()
        await cache.waitForPendingDiskWrites()

        XCTAssertNil(missDuringSuspend)
        let stats = await cache.statistics()
        XCTAssertEqual(stats.estimatedBytes, 2)
        let reloaded = await cache.data(url: url, range: range)
        XCTAssertEqual(reloaded, Data([8, 9]))
    }
}
