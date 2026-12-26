import XCTest

@testable import bili

@MainActor final class VideoDetailSeasonSwitchRelatedLoadTests: XCTestCase {
    func testSelectingUgcSeasonEpisodeSchedulesRelatedRecommendations() async throws {
        let defaultsName = "VideoDetailSeasonSwitchRelated.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        // Related loading must not wait for playback startup in this test.
        libraryStore.setVideoDetailAutoplayEnabled(false)
        let sessionStore = SessionStore(keychain: KeychainStore.inMemory(service: defaultsName))
        let seedAID = Int.random(in: 10_000_000...19_999_999)
        let targetAID = seedAID + 1
        let relatedAID = seedAID + 2
        let seedBVID = try XCTUnwrap(BiliVideoID.avToBV(seedAID))
        let targetBVID = try XCTUnwrap(BiliVideoID.avToBV(targetAID))
        let relatedBVID = try XCTUnwrap(BiliVideoID.avToBV(relatedAID))

        SeasonSwitchRelatedStubURLProtocol.requestHandler = { request in
            let path = request.url?.path ?? ""
            if path == "/x/web-interface/archive/related" {
                let body =
                    #"{"code":0,"data":[{"bvid":"\#(relatedBVID)","aid":\#(relatedAID),"title":"相关推荐","owner":{"mid":7,"name":"作者"}}]}"#
                return Self.response(for: request, body: body)
            }
            return Self.response(for: request, body: #"{"code":-404,"message":"unhandled stub request"}"#)
        }
        defer { SeasonSwitchRelatedStubURLProtocol.requestHandler = nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SeasonSwitchRelatedStubURLProtocol.self]
        let api = BiliAPIClient(
            session: URLSession(configuration: configuration), sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared, webPagePlayInfoStreamFetch: { _, _ in throw BiliAPIError.emptyData }
        )
        let seed = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"\#(seedBVID)","aid":\#(seedAID),"cid":\#(seedAID),"title":"合集第一集"}"#.utf8))
        let target = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"\#(targetBVID)","aid":\#(targetAID),"cid":\#(targetAID),"title":"合集第二集"}"#.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: libraryStore, sessionStore: sessionStore,
            sponsorBlockService: .shared)
        defer {
            viewModel.cancelRelatedLoad()
            viewModel.cancelBackgroundTasks()
        }

        viewModel.selectUgcSeasonEpisode(target)

        // The manual episode switch resets inline content, so the related list must be scheduled right away.
        XCTAssertNotNil(viewModel.relatedLoadingTask)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, viewModel.related.isEmpty { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(viewModel.detail.bvid, targetBVID)
        XCTAssertEqual(viewModel.related.map(\.bvid), [relatedBVID])
        XCTAssertEqual(viewModel.relatedState, .loaded)
    }

    private static func response(for request: URLRequest, body: String) -> (HTTPURLResponse, Data) {
        let url = request.url ?? URL(string: "https://api.bilibili.com")!
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (response, Data(body.utf8))
    }
}

private final class SeasonSwitchRelatedStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}
