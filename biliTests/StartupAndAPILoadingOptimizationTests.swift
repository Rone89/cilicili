import Foundation
import QuartzCore
import XCTest

@testable import bili

final class StartupAndAPILoadingOptimizationTests: XCTestCase {
    private struct SamplePayload: Equatable, Sendable, Codable {
        let bvid: String
        let title: String
        let viewCount: Int
    }

    @MainActor func testThreadSafeRequestSnapshotReflectsSessionAndLibraryChangesOffMainActor() async throws {
        let suiteName = "cc.bili.tests.phase2.defaults.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let keychain = KeychainStore.inMemory(service: "cc.bili.tests.phase2.kc.\(UUID().uuidString)")
        let sessionStore = SessionStore(keychain: keychain)
        let libraryStore = LibraryStore(userDefaults: defaults)
        let client = BiliAPIClient(
            session: .shared, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)

        try sessionStore.saveLoginCookies(
            ["buvid3": "buvid-p2", "DedeUserID": "1001", "SESSDATA": "main-sess", "bili_jct": "main-csrf"],
            credentialKind: .web)
        _ = try sessionStore.saveAdditionalAccount(
            [
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "buvid3", .value: "buvid-p2b"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "DedeUserID", .value: "2002"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "SESSDATA", .value: "play-sess"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "bili_jct", .value: "play-csrf"])!,
            ], credentialKind: .web)
        try sessionStore.selectPlaybackAccount(mid: 2002)
        libraryStore.setGuestModeEnabled(true)

        let offMainResult = await Task.detached(priority: .userInitiated) {
            let isMain = Thread.isMainThread
            let mainSnap = client.requestSnapshot(purpose: .main)
            let playSnap = client.requestSnapshot(purpose: .playback)
            return (isMain, mainSnap, playSnap)
        }.value

        XCTAssertFalse(offMainResult.0)
        XCTAssertEqual(offMainResult.1.currentUserMID, 1001)
        XCTAssertTrue(offMainResult.1.guestModeEnabled)
        XCTAssertTrue(offMainResult.1.cookieHeader.contains("SESSDATA=main-sess"))
        XCTAssertEqual(offMainResult.2.currentUserMID, 2002)
        XCTAssertTrue(offMainResult.2.cookieHeader.contains("SESSDATA=play-sess"))

        try sessionStore.logout()
    }

    @MainActor func testSessionStorePersistsAndReloadsAggregatedCredentialsBundle() throws {
        let keychain = KeychainStore.inMemory(service: "cc.bili.tests.phase2.bundle.\(UUID().uuidString)")
        let initial = SessionStore(keychain: keychain)
        try initial.saveLoginCookies(
            ["buvid3": "b1", "DedeUserID": "3001", "SESSDATA": "sess-3001", "bili_jct": "csrf-3001"],
            credentialKind: .appSMS)
        _ = try initial.saveAdditionalAccount(
            [
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "buvid3", .value: "b2"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "DedeUserID", .value: "3002"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "SESSDATA", .value: "sess-3002"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "bili_jct", .value: "csrf-3002"])!,
            ], credentialKind: .web)

        // Delete per-account legacy keys to prove reload reads from the single aggregated bundle key.
        try keychain.delete("MULTI_ACCOUNT_3001_COOKIE_HEADER")
        try keychain.delete("MULTI_ACCOUNT_3002_COOKIE_HEADER")

        let reloaded = SessionStore(keychain: keychain)
        XCTAssertEqual(reloaded.accounts.map(\.mid), [3001, 3002])
        XCTAssertEqual(reloaded.credentialSnapshot(for: .main, multiAccountEnabled: true).accountMID, 3001)
        XCTAssertTrue(reloaded.credentialSnapshot(forAccountMID: 3002)?.cookieHeader.contains("SESSDATA=sess-3002") == true)
        try reloaded.logout()
    }

    func testDecodedObjectCacheProvidesSubMillisecondFreshStaleAndBVIDInvalidation() {
        let cache = BiliAPIDecodedObjectCache(maxEntries: 32)
        let start = Date(timeIntervalSince1970: 2_000)
        let key = "https://api.bilibili.com/x/web-interface/view?bvid=BV1xx411c7mD\nua:test"
        let payload = SamplePayload(bvid: "BV1xx411c7mD", title: "Fast Video", viewCount: 123_456)
        let policy = BiliAPIResponseCachePolicy(freshTTL: 60, staleTTL: 600)

        cache.store(payload, for: key, policy: policy, now: start)

        let benchStart = CACurrentMediaTime()
        for _ in 0..<500 {
            XCTAssertEqual(cache.freshValue(for: key, as: SamplePayload.self, now: start.addingTimeInterval(30)), payload)
        }
        let averageMs = ((CACurrentMediaTime() - benchStart) * 1_000) / 500.0
        XCTAssertLessThan(averageMs, 0.2, "Decoded object cache hit averaged \(averageMs)ms")

        XCTAssertNil(cache.freshValue(for: key, as: SamplePayload.self, now: start.addingTimeInterval(61)))
        XCTAssertEqual(cache.staleValue(for: key, as: SamplePayload.self, now: start.addingTimeInterval(61)), payload)
        XCTAssertNil(cache.staleValue(for: key, as: SamplePayload.self, now: start.addingTimeInterval(601)))

        cache.store(payload, for: key, policy: policy, now: start)
        cache.invalidate(bvid: "BV1xx411c7mD")
        XCTAssertNil(cache.freshValue(for: key, as: SamplePayload.self, now: start))
    }

    @MainActor func testClearAPIRemovesPersistedURLResponse() async throws {
        let url = try XCTUnwrap(URL(string: "https://fixture.invalid/\(UUID().uuidString)"))
        // Unrelated app requests and previous asynchronous clears change shared disk usage.
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = URLCache(memoryCapacity: 0, diskCapacity: 8 * 1024 * 1024, directory: directory)
        let request = URLRequest(url: url)
        let response = try XCTUnwrap(HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Cache-Control": "public, max-age=600"]))
        let payload = Data(repeating: 19, count: 128 * 1024)
        cache.storeCachedResponse(CachedURLResponse(response: response, data: payload), for: request)
        // Wait for persistence before measuring removal.
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while cache.currentDiskUsage < payload.count, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertGreaterThanOrEqual(cache.currentDiskUsage, payload.count)
        XCTAssertEqual(cache.cachedResponse(for: request)?.data, payload)
        BiliURLSessionFactory.clearAPIURLCache(cache)
        let removalDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        // URLCache may retain allocated disk space after the entry itself has disappeared.
        while cache.cachedResponse(for: request) != nil, ContinuousClock.now < removalDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(cache.cachedResponse(for: request))
    }

    @MainActor func testClearAPIResetsAllResponseTiersAndCommentPages() async throws {
        let key = UUID().uuidString
        let payload = Data([1, 2, 3])
        let request = URLRequest(url: try XCTUnwrap(URL(string: "https://fixture.invalid/\(key)")))
        let urlCache = try XCTUnwrap(BiliURLSessionFactory.makeAPIConfiguration().urlCache)
        let response = try XCTUnwrap(HTTPURLResponse(
            url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
        // Keep the Foundation fixture synchronous. The app-owned disk tier is exercised below.
        urlCache.storeCachedResponse(
            CachedURLResponse(response: response, data: payload, storagePolicy: .allowedInMemoryOnly), for: request)
        let memory = BiliAPIResponseMemoryCache.shared
        let disk = BiliAPIResponseDiskCache.shared
        let decoded = BiliAPIDecodedObjectCache.shared
        let comments = BiliCommentFirstPageCache.shared
        let viewer = BiliCommentFirstPageCache.Viewer(
            playbackMID: nil, interactionMID: nil, playbackVersion: 0, interactionVersion: 0, guest: true)
        await memory.store(payload, for: key, policy: .detail)
        decoded.store(42, for: key, policy: .detail)
        disk.store(payload, for: key, policy: .detail)
        comments.store(CommentPage(replies: [], topReplies: [], cursor: nil),
            oid: key, type: 1, sort: .hot, viewer: viewer)
        await disk.waitForPendingWrites()
        let initial = await memory.freshData(for: key)
        XCTAssertEqual(initial, payload)
        XCTAssertEqual(urlCache.cachedResponse(for: request)?.data, payload)
        XCTAssertEqual(decoded.freshValue(for: key, as: Int.self), 42)
        XCTAssertEqual(disk.load(for: key, allowingStale: false)?.data, payload)
        XCTAssertNotNil(comments.page(oid: key, type: 1, sort: .hot, viewer: viewer))

        await ResourceCacheCenter.clearAPI()

        let cleared = await memory.staleData(for: key)
        XCTAssertNil(cleared)
        XCTAssertNil(urlCache.cachedResponse(for: request))
        XCTAssertNil(decoded.staleValue(for: key, as: Int.self))
        XCTAssertNil(disk.load(for: key, allowingStale: true))
        XCTAssertNil(comments.page(oid: key, type: 1, sort: .hot, viewer: viewer))
    }

    func testAPIResponseDiskCachePersistsEligiblePoliciesAndSupportsSWR() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("api-disk-swr-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let diskCache = BiliAPIResponseDiskCache(directoryURL: dir, capacityBytes: 8 * 1024 * 1024)
        let start = Date(timeIntervalSince1970: 3_000)
        let payload = Data(#"{"code":0,"data":{"bvid":"BV1test"}}"#.utf8)

        XCTAssertFalse(BiliAPIResponseDiskCache.shouldPersist(policy: .brief))
        XCTAssertTrue(BiliAPIResponseDiskCache.shouldPersist(policy: .short))
        XCTAssertTrue(BiliAPIResponseDiskCache.shouldPersist(policy: .detail))
        XCTAssertTrue(BiliAPIResponseDiskCache.shouldPersist(policy: .long))

        diskCache.store(payload, for: "brief-key", policy: .brief, now: start)
        diskCache.store(payload, for: "detail-key", policy: .detail, now: start)
        await diskCache.waitForPendingWrites()

        XCTAssertNil(diskCache.load(for: "brief-key", allowingStale: true, now: start))

        let fresh = try XCTUnwrap(diskCache.load(for: "detail-key", allowingStale: false, now: start.addingTimeInterval(60)))
        XCTAssertEqual(fresh.data, payload)
        XCTAssertTrue(fresh.isFresh)

        let stale = try XCTUnwrap(diskCache.load(for: "detail-key", allowingStale: true, now: start.addingTimeInterval(400)))
        XCTAssertEqual(stale.data, payload)
        XCTAssertFalse(stale.isFresh)

        XCTAssertNil(diskCache.load(for: "detail-key", allowingStale: true, now: start.addingTimeInterval(4_000)))

        diskCache.clearSync()
        XCTAssertEqual(diskCache.currentDiskUsage, 0)
    }
}
