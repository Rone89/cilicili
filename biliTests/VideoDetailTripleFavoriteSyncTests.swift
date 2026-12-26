import Foundation
import XCTest

@testable import bili

private final class TripleFavoriteSyncURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func install(_ handler: @escaping (URLRequest) throws -> (HTTPURLResponse, Data)) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    static func reset() {
        lock.lock()
        handler = nil
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let currentHandler = Self.handler
        Self.lock.unlock()

        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        do {
            let (response, data) = try currentHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class VideoDetailTripleFavoriteSyncTests: XCTestCase {
    func testConfirmationRequiresAllReturnedCopiesOfChangedFoldersToAgree() {
        let confirmation = VideoDetailFavoriteFolderMutationConfirmation(
            aid: 1, addedFolderIDs: [101], removedFolderIDs: [102], recordedAt: Date())
        let added = FavoriteFolder(id: 101, favState: 1)
        let removed = FavoriteFolder(id: 102, favState: 0)
        XCTAssertTrue(confirmation.isSatisfied(by: [added, added, removed, removed]))
        XCTAssertTrue(confirmation.isSatisfied(by: [added, FavoriteFolder(id: 103)]))
        XCTAssertTrue(confirmation.isSatisfied(by: []))
        XCTAssertFalse(confirmation.isSatisfied(by: [added, added.updatingFavorited(false)]))
        XCTAssertFalse(confirmation.isSatisfied(by: [removed.updatingFavorited(true), removed]))
    }

    func testFavoriteFolderUpdatingFavoritedAndDefaultFolderSelection() {
        let folder = FavoriteFolder(id: 101, ownerMID: 1001, title: "自定义命名默认夹", favState: 0, mediaCount: 5, attr: 0)
        let favorited = folder.updatingFavorited(true)
        XCTAssertTrue(favorited.isFavorited)
        XCTAssertEqual(favorited.mediaCount, 6)
        XCTAssertEqual(favorited.updatingFavorited(true).mediaCount, 6)

        let unfavorited = favorited.updatingFavorited(false)
        XCTAssertFalse(unfavorited.isFavorited)
        XCTAssertEqual(unfavorited.mediaCount, 5)
        XCTAssertEqual(unfavorited.updatingFavorited(false).mediaCount, 5)

        let nonDefaultByAttr = FavoriteFolder(id: 1, title: "默认收藏夹", favState: 0, attr: 2)
        let defaultByAttr = FavoriteFolder(id: 2, title: "主力夹", favState: 0, attr: 0)
        XCTAssertEqual(
            VideoDetailTripleActionPolicy.defaultFavoriteFolder(in: [nonDefaultByAttr, defaultByAttr])?.id,
            2
        )

        let fallbackDefaultByTitle = FavoriteFolder(id: 3, title: "默认收藏夹", favState: 0, attr: nil)
        let customNoAttr = FavoriteFolder(id: 4, title: "稍后看", favState: 0, attr: nil)
        XCTAssertEqual(
            VideoDetailTripleActionPolicy.defaultFavoriteFolder(in: [customNoAttr, fallbackDefaultByTitle])?.id,
            3
        )
    }

    func testTripleMutationConfirmationAndFolderConfirmationReconcileLaggingServer() {
        let tripleConfirmation = VideoDetailInteractionMutationConfirmation(
            kind: .triple,
            state: VideoInteractionState(isLiked: true, coinCount: 2, isFavorited: true, isFollowing: false)
        )
        let laggingServerState = VideoInteractionState(isLiked: true, coinCount: 1, isFavorited: false, isFollowing: true)
        let reconciled = tripleConfirmation.reconciling(laggingServerState)
        XCTAssertTrue(reconciled.isLiked)
        XCTAssertEqual(reconciled.coinCount, 2)
        XCTAssertTrue(reconciled.isFavorited)
        XCTAssertTrue(reconciled.isFollowing)

        let now = Date(timeIntervalSince1970: 1_766_000_000)
        let folderConfirmation = VideoDetailFavoriteFolderMutationConfirmation(
            aid: 321,
            addedFolderIDs: [101],
            removedFolderIDs: [],
            recordedAt: now
        )
        let staleFolders = [
            FavoriteFolder(id: 101, title: "默认收藏夹", favState: 0, mediaCount: 5, attr: 0),
            FavoriteFolder(id: 202, title: "技术", favState: 0, mediaCount: 2, attr: 2),
        ]
        XCTAssertFalse(folderConfirmation.isSatisfied(by: staleFolders))
        let patched = folderConfirmation.applying(to: staleFolders)
        XCTAssertTrue(patched[0].isFavorited)
        XCTAssertEqual(patched[0].mediaCount, 6)
        XCTAssertFalse(patched[1].isFavorited)

        let caughtUpFolders = [
            FavoriteFolder(id: 101, title: "默认收藏夹", favState: 1, mediaCount: 6, attr: 0),
            FavoriteFolder(id: 202, title: "技术", favState: 0, mediaCount: 2, attr: 2),
        ]
        XCTAssertTrue(folderConfirmation.isSatisfied(by: caughtUpFolders))
        XCTAssertFalse(folderConfirmation.isExpired(at: now.addingTimeInterval(3)))
        XCTAssertTrue(folderConfirmation.isExpired(at: now.addingTimeInterval(9)))
    }

    func testFavoriteFolderSelectionPolicyUpdatesUntilUserEdits() {
        XCTAssertEqual(
            FavoriteFolderSelectionPolicy.reconciledSelection(
                currentSelection: [],
                latestFavoritedIDs: [101],
                hasInitialized: true,
                hasUserEdited: false
            ),
            [101]
        )
        XCTAssertEqual(
            FavoriteFolderSelectionPolicy.reconciledSelection(
                currentSelection: [202],
                latestFavoritedIDs: [101],
                hasInitialized: true,
                hasUserEdited: true
            ),
            [202]
        )
    }

    @MainActor func testPerformTripleActionSyncsPreloadedFoldersThroughLaggingBackendAndAllowsUnfavorite() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let lock = NSLock()
        var capturedRequests: [URLRequest] = []
        var dealBodies: [[String: String]] = []

        TripleFavoriteSyncURLProtocol.install { request in
            lock.lock()
            capturedRequests.append(request)
            lock.unlock()

            let path = request.url?.path ?? ""
            let json: String
            switch path {
            case "/x/v3/fav/folder/created/list-all":
                // Intentionally lag behind to verify confirmation overlay protects UI state.
                json = #"{"code":0,"data":{"list":[{"id":101,"mid":1001,"title":"默认收藏夹","fav_state":0,"media_count":5,"attr":0},{"id":202,"mid":1001,"title":"技术","fav_state":0,"media_count":2,"attr":2}]}}"#
            case "/x/web-interface/coin/add":
                json = #"{"code":0,"data":{"like":true}}"#
            case "/x/v3/fav/resource/deal":
                let bodyText = String(data: Self.bodyData(from: request), encoding: .utf8) ?? ""
                let params = Self.parseForm(bodyText)
                lock.lock()
                dealBodies.append(params)
                lock.unlock()
                json = #"{"code":0,"data":{}}"#
            case "/x/web-interface/view":
                json = #"{"code":0,"data":{"aid":321,"bvid":"BV1testTriple","cid":456,"title":"测试三连同步","stat":{"view":100,"danmaku":1,"reply":1,"like":10,"coin":2,"favorite":5}}}"#
            case "/x/web-interface/archive/relation":
                // Intentionally lag behind for coin & favorite.
                json = #"{"code":0,"data":{"attention":false,"favorite":false,"season_fav":false,"like":true,"dislikes":false,"coin":0}}"#
            case "/x/space/acc/info":
                json = #"{"code":0,"data":{"mid":999,"name":"测试UP","is_followed":false}}"#
            default:
                json = #"{"code":0,"data":{}}"#
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(json.utf8))
        }
        defer { TripleFavoriteSyncURLProtocol.reset() }

        let (api, libraryStore) = try makeIsolatedAPI()
        let seedVideo = VideoItem(
            bvid: "BV1testTriple",
            aid: 321,
            title: "测试三连同步",
            pic: nil,
            desc: nil,
            duration: 120,
            pubdate: nil,
            owner: VideoOwner(mid: 999, name: "测试UP", face: nil),
            stat: VideoStat(view: 100, danmaku: 1, reply: 1, like: 10, coin: 0, favorite: 5),
            cid: 456,
            pages: nil,
            dimension: nil
        )
        let viewModel = VideoDetailViewModel(
            seedVideo: seedVideo,
            api: api,
            libraryStore: libraryStore,
            sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService()
        )
        defer { viewModel.stopPlaybackForNavigation() }

        await viewModel.loadFavoriteFoldersForCurrentVideo(forceRefresh: true)
        XCTAssertEqual(viewModel.favoriteFolders.map(\.isFavorited), [false, false])

        let revisionBeforeTriple = libraryStore.accountFavoriteChangeRevision
        let tripled = await viewModel.performTripleAction()
        XCTAssertTrue(tripled)
        XCTAssertTrue(viewModel.interactionState.isLiked)
        XCTAssertEqual(viewModel.interactionState.coinCount, 2)
        XCTAssertTrue(viewModel.interactionState.isFavorited)
        XCTAssertEqual(viewModel.interactionMessage, "已完成一键三连")
        XCTAssertEqual(viewModel.favoriteFolders.first(where: { $0.id == 101 })?.isFavorited, true)
        XCTAssertEqual(viewModel.favoriteFolders.first(where: { $0.id == 101 })?.mediaCount, 6)
        XCTAssertEqual(libraryStore.accountFavoriteChangeRevision, revisionBeforeTriple + 1)

        await Task.yield()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(viewModel.favoriteFolderRenderStore.favoriteFolders.first(where: { $0.id == 101 })?.isFavorited, true)

        // Opening FavoriteFolderSelectionSheet immediately afterward (forceRefresh false & true) must retain synced state.
        await viewModel.loadFavoriteFoldersForCurrentVideo(forceRefresh: false)
        await viewModel.loadFavoriteFoldersForCurrentVideo(forceRefresh: true)
        XCTAssertEqual(viewModel.favoriteFolders.first(where: { $0.id == 101 })?.isFavorited, true)
        XCTAssertTrue(viewModel.interactionState.isFavorited)
        XCTAssertEqual(viewModel.interactionMessage, "已完成一键三连")

        let listRequests = capturedRequests.filter { $0.url?.path == "/x/v3/fav/folder/created/list-all" }
        XCTAssertFalse(listRequests.isEmpty)
        XCTAssertTrue(listRequests.allSatisfy { $0.cachePolicy == .reloadIgnoringLocalCacheData })

        // User unchecks default folder to unfavorite.
        let unfavorited = await viewModel.setFavoriteFolders(selectedIDs: [])
        XCTAssertTrue(unfavorited)
        XCTAssertFalse(viewModel.interactionState.isFavorited)
        XCTAssertEqual(viewModel.favoriteFolders.first(where: { $0.id == 101 })?.isFavorited, false)
        XCTAssertEqual(dealBodies.count, 2)
        XCTAssertEqual(dealBodies[0]["add_media_ids"], "101")
        XCTAssertEqual(dealBodies[1]["del_media_ids"], "101")
    }

    @MainActor func testPerformTripleActionPopulatesEmptyFavoriteFolders() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        TripleFavoriteSyncURLProtocol.install { request in
            let path = request.url?.path ?? ""
            let json: String
            switch path {
            case "/x/v3/fav/folder/created/list-all":
                json = #"{"code":0,"data":{"list":[{"id":555,"mid":1001,"title":"默认收藏夹","fav_state":0,"media_count":1,"attr":0}]}}"#
            case "/x/web-interface/coin/add":
                json = #"{"code":0,"data":{"like":true}}"#
            case "/x/web-interface/archive/relation":
                json = #"{"code":0,"data":{"attention":false,"favorite":true,"season_fav":false,"like":true,"dislikes":false,"coin":2}}"#
            default:
                json = #"{"code":0,"data":{}}"#
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, Data(json.utf8))
        }
        defer { TripleFavoriteSyncURLProtocol.reset() }

        let (api, libraryStore) = try makeIsolatedAPI()
        let seedVideo = VideoItem(
            bvid: "BV1emptyFolders",
            aid: 654,
            title: "空收藏夹三连",
            pic: nil,
            desc: nil,
            duration: 90,
            pubdate: nil,
            owner: nil,
            stat: nil,
            cid: 789,
            pages: nil,
            dimension: nil
        )
        let viewModel = VideoDetailViewModel(
            seedVideo: seedVideo,
            api: api,
            libraryStore: libraryStore,
            sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService()
        )
        defer { viewModel.stopPlaybackForNavigation() }

        XCTAssertTrue(viewModel.favoriteFolders.isEmpty)
        let tripled = await viewModel.performTripleAction()
        XCTAssertTrue(tripled)
        XCTAssertEqual(viewModel.favoriteFolderState, .loaded)
        XCTAssertEqual(viewModel.favoriteFolders.map(\.id), [555])
        XCTAssertEqual(viewModel.favoriteFolders.first?.isFavorited, true)
    }

    @MainActor private func makeIsolatedAPI() throws -> (BiliAPIClient, LibraryStore) {
        let suite = "cc.bili.tests.tripleFavorite.\(UUID().uuidString)"
        let keychain = KeychainStore.inMemory(service: suite)
        let cookieHeader = "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001"
        try keychain.save(cookieHeader, for: "LOGIN_COOKIE_HEADER")
        try keychain.save("session-value", for: "SESSDATA")
        try keychain.save(LoginCredentialKind.web.rawValue, for: "LOGIN_CREDENTIAL_KIND")
        let sessionStore = SessionStore(keychain: keychain)
        try sessionStore.saveLoginCookies(
            ["SESSDATA": "session-value", "bili_jct": "csrf-value", "DedeUserID": "1001"],
            credentialKind: .web
        )
        let libraryStore = LibraryStore(userDefaults: UserDefaults(suiteName: suite)!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [TripleFavoriteSyncURLProtocol.self]
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        let api = BiliAPIClient(
            session: session,
            sessionStore: sessionStore,
            libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared
        )
        return (api, libraryStore)
    }

    private static func bodyData(from request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read > 0 { data.append(buffer, count: read) } else { break }
        }
        return data
    }

    private static func parseForm(_ body: String) -> [String: String] {
        var result: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]).removingPercentEncoding ?? String(parts[0])
            let val = String(parts[1]).removingPercentEncoding ?? String(parts[1])
            result[key] = val
        }
        return result
    }
}
