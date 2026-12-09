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
