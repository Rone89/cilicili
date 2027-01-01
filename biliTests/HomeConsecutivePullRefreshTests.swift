import Foundation
import XCTest
import os

@testable import bili

private final class PullRefreshMockURLProtocol: URLProtocol {
    private static let lock = OSAllocatedUnfairLock<((URLRequest) -> (Int, Data))?>(initialState: nil)
    static func install(_ handler: @escaping (URLRequest) -> (Int, Data)) { lock.withLock { $0 = handler } }
    static func reset() { lock.withLock { $0 = nil } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let handler = Self.lock.withLock { $0 }
        let outcome = handler?(request) ?? (404, Data())
        if let url = request.url {
            let response = HTTPURLResponse(
                url: url, statusCode: outcome.0, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: outcome.1)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class HomeConsecutivePullRefreshTests: XCTestCase {
    override func tearDown() {
        PullRefreshMockURLProtocol.reset()
        super.tearDown()
    }

    @MainActor func testReloadIgnoringLocalCacheDataBypassesFreshMemoryAndDecodedCaches() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let callCount = OSAllocatedUnfairLock(initialState: 0)
        PullRefreshMockURLProtocol.install { _ in
            let count = callCount.withLock { c -> Int in
                c += 1
                return c
            }
            return (200, Data(#"{"code":0,"data":{"list":[{"bvid":"BV1pop\#(count)","aid":\#(count),"title":"热门 \#(count)"}]}}"#.utf8))
        }
        let api = makeAPI(recommendSource: .web)
        let first = try await api.fetchPopularVideos(page: 1, bypassCache: false)
        XCTAssertEqual(first.map(\.bvid), ["BV1pop1"])

        // Cached read hits fresh memory cache without hitting network.
        let cached = try await api.fetchPopularVideos(page: 1, bypassCache: false)
        XCTAssertEqual(cached.map(\.bvid), ["BV1pop1"])
        XCTAssertEqual(callCount.withLock { $0 }, 1)

        // Explicit bypass / reloadIgnoringLocalCacheData must hit network and return fresh content.
        let refreshed1 = try await api.fetchPopularVideos(page: 1, bypassCache: true)
        let refreshed2 = try await api.fetchPopularVideos(page: 1, bypassCache: true)
        XCTAssertEqual(refreshed1.map(\.bvid), ["BV1pop2"])
        XCTAssertEqual(refreshed2.map(\.bvid), ["BV1pop3"])
        XCTAssertEqual(callCount.withLock { $0 }, 3)
    }

    @MainActor func testWebRecommendEightConsecutivePullsAlwaysDeliverFreshContent() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestedIndices = OSAllocatedUnfairLock(initialState: [String]())
        let callSeq = OSAllocatedUnfairLock(initialState: 0)
        PullRefreshMockURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/nav" {
                return (
                    200,
                    Data(
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                            .utf8)
                )
            }
            let components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            let idx = components?.queryItems?.first(where: { $0.name == "fresh_idx" })?.value ?? "?"
            requestedIndices.withLock { $0.append(idx) }
            let seq = callSeq.withLock { c -> Int in
                c += 1
                return c
            }
            let items = (1...10).map { i in
                #"{"id":\#(seq * 100 + i),"bvid":"BV1web\#(seq)x\#(i)","title":"Web 推荐 \#(seq)-\#(i)","goto":"av"}"#
            }.joined(separator: ",")
            return (200, Data(#"{"code":0,"data":{"item":[\#(items)]}}"#.utf8))
        }

        let api = makeAPI(recommendSource: .web)
        let viewModel = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        await viewModel.loadInitial()
        XCTAssertEqual(viewModel.videos.first?.bvid, "BV1web1x1")

        var seenTopIDs = Set<String>([viewModel.videos.first!.bvid])
        for pull in 1...8 {
            viewModel.lastUserRefreshDate = nil
            await viewModel.refreshFromUserPull()
            let topBVID = try XCTUnwrap(viewModel.videos.first?.bvid)
            XCTAssertTrue(
                seenTopIDs.insert(topBVID).inserted,
                "Pull #\(pull) should deliver brand-new videos instead of repeating \(topBVID)")
        }

        // Verify fresh_idx strictly advanced across consecutive pulls (never stuck resetting to 0..4).
        let indices = requestedIndices.withLock { $0 }.compactMap(Int.init)
        XCTAssertGreaterThanOrEqual(indices.count, 9)
        XCTAssertGreaterThanOrEqual(indices.last ?? 0, 8)
    }

    @MainActor func testAppRecommendSixConsecutivePullsAdvancePastDuplicateTopBatch() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let appRequests = OSAllocatedUnfairLock(initialState: [(idx: String, pull: String)]())
        PullRefreshMockURLProtocol.install { request in
            let components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            let idxStr = components?.queryItems?.first(where: { $0.name == "idx" })?.value ?? "0"
            let pullStr = components?.queryItems?.first(where: { $0.name == "pull" })?.value ?? ""
            appRequests.withLock { $0.append((idxStr, pullStr)) }
            let idx = Int(idxStr) ?? 0
            // Simulate server caching idx=0 (always returning batch 0 with lowest idx=100),
            // while idx=100 -> batch 1 (lowest 200), idx=200 -> batch 2 (lowest 300), etc.
            let batch = idx / 100
            let nextIdx = (batch + 1) * 100
            let items = (1...10).map { i in
                #"{"id":\#(batch * 100 + i),"bvid":"BV1app\#(batch)x\#(i)","title":"App 推荐 \#(batch)-\#(i)","goto":"av","idx":\#(nextIdx)}"#
            }.joined(separator: ",")
            return (200, Data(#"{"code":0,"data":{"item":[\#(items)]}}"#.utf8))
        }

        let api = makeAPI(recommendSource: .app)
        let viewModel = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        await viewModel.loadInitial()
        XCTAssertEqual(viewModel.videos.first?.bvid, "BV1app0x1")

        var seenTopIDs = Set<String>(["BV1app0x1"])
        for pull in 1...6 {
            viewModel.lastUserRefreshDate = nil
            await viewModel.refreshFromUserPull()
            let topBVID = try XCTUnwrap(viewModel.videos.first?.bvid)
            XCTAssertTrue(
                seenTopIDs.insert(topBVID).inserted,
                "App pull #\(pull) should advance past duplicate idx=0 and return fresh batch (got \(topBVID))")
        }
        XCTAssertEqual(seenTopIDs.count, 7)
        let recorded = appRequests.withLock { $0 }
        XCTAssertFalse(recorded.isEmpty)
        XCTAssertTrue(
            recorded.allSatisfy { $0.pull == "true" },
            "Pull-to-refresh advances must keep pull=true instead of mixing pull=false pages: \(recorded)")
    }

    @MainActor func testAppRecommendFallbackToWebAdvancesFreshIndexAcrossConsecutivePulls() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let webFreshIndices = OSAllocatedUnfairLock(initialState: [Int]())
        PullRefreshMockURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/nav" {
                return (
                    200,
                    Data(
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                            .utf8)
                )
            }
            if request.url?.path == "/x/v2/feed/index" {
                return (200, Data(#"{"code":0,"data":{"item":[]}}"#.utf8))
            }
            let components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            let freshIdx = Int(components?.queryItems?.first(where: { $0.name == "fresh_idx" })?.value ?? "0") ?? 0
            webFreshIndices.withLock { $0.append(freshIdx) }
            let items = (1...8).map { i in
                #"{"id":\#(freshIdx * 100 + i),"bvid":"BV1fb\#(freshIdx)x\#(i)","title":"兜底 \#(freshIdx)-\#(i)","goto":"av"}"#
            }.joined(separator: ",")
            return (200, Data(#"{"code":0,"data":{"item":[\#(items)]}}"#.utf8))
        }

        let api = makeAPI(recommendSource: .app)
        let viewModel = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        await viewModel.loadInitial()
        XCTAssertEqual(viewModel.videos.first?.bvid, "BV1fb0x1")

        var seenTopIDs = Set<String>(["BV1fb0x1"])
        for pull in 1...5 {
            viewModel.lastUserRefreshDate = nil
            await viewModel.refreshFromUserPull()
            let topBVID = try XCTUnwrap(viewModel.videos.first?.bvid)
            XCTAssertTrue(
                seenTopIDs.insert(topBVID).inserted,
                "Fallback pull #\(pull) must advance fresh_idx instead of repeating \(topBVID)")
        }
        let recorded = webFreshIndices.withLock { $0 }
        XCTAssertEqual(Set(recorded).count, recorded.count, "Every fallback pull should send a distinct fresh_idx")
    }

    @MainActor private func makeAPI(recommendSource: HomeRecommendFeedSourcePreference) -> BiliAPIClient {
        let suiteName = "HomeConsecutivePullRefreshTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let libraryStore = LibraryStore(userDefaults: defaults)
        libraryStore.setHomeRecommendFeedSourcePreference(recommendSource)
        let keychain = KeychainStore.inMemory(service: "HomeConsecutivePullRefreshTests-\(UUID().uuidString)")
        let sessionStore = SessionStore(keychain: keychain)
        try? sessionStore.saveLoginCookies(
            [
                "SESSDATA": "refresh-test", "DedeUserID": "1001", "buvid3": "buvid-test",
                "access_key": "refresh-access-key",
            ],
            credentialKind: .appQRCodeTV)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PullRefreshMockURLProtocol.self]
        let session = URLSession(configuration: config)
        return BiliAPIClient(
            session: session, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: HomeRecommendDiagnosticsStore.shared)
    }
}
