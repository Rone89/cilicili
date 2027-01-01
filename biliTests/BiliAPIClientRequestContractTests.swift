import Foundation
import os
import SwiftUI
import UIKit
import XCTest

@testable import bili

final class BiliAPIClientRequestContractTests: H264PlaybackTestCase {
    @MainActor func testClearDuringStaleDecodeDoesNotStartRefresh() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let api = try makeAPI(cookieHeader: "")
        let base = try XCTUnwrap(URL(string: "https://api.bilibili.com"))
        let path = "/test/cache-epoch-\(UUID().uuidString)"
        let request = try await api.makeRequest(base: base, path: path, query: [:], cookieHeader: "")
        let key = try XCTUnwrap(BiliAPIClient.responseCacheKey(for: request))
        let policy = BiliAPIResponseCachePolicy(freshTTL: 1, staleTTL: 300)
        await BiliAPIResponseMemoryCache.shared.store(
            Data(#""stale""#.utf8), for: key, policy: policy, now: Date().addingTimeInterval(-10))
        let epoch = BiliAPIResponseCacheEpoch.current
        let requests = RequestContractCounter()
        RequestContractURLProtocol.install { request in
            _ = requests.increment()
            return Self.response(for: request, body: #""fresh""#)
        }
        defer { RequestContractURLProtocol.reset() }

        let pending = Task {
            let result: GatedStaleResponse = try await api.get(
                base: base, path: path, query: [:], cookieHeader: "", responseCachePolicy: policy)
            return result.value
        }
        let entered = await Task.detached {
            StaleResponseDecodeGate.entered.wait(timeout: .now() + 5) == .success
        }.value
        XCTAssertTrue(entered)
        await BiliAPIResponseMemoryCache.shared.clear()
        StaleResponseDecodeGate.release.signal()
        let value = try await pending.value
        XCTAssertEqual(value, "stale")
        XCTAssertEqual(requests.currentValue, 0)
        XCTAssertNil(api.refreshResponseCacheInBackground(
            request, responseType: GatedStaleResponse.self, cacheKey: key, policy: policy,
            cacheEpoch: epoch, priority: URLSessionTask.defaultPriority, responseDataObserver: nil))
        let cached = await BiliAPIResponseMemoryCache.shared.freshData(for: key)
        XCTAssertNil(cached)
        XCTAssertNil(BiliAPIDecodedObjectCache.shared.freshValue(for: key, as: GatedStaleResponse.self))
    }

    @MainActor func testCancelledHydrationCannotOwnTheReplacementBatch() async throws {
        let api = try makeAPI(cookieHeader: "", recommendSource: .app)
        let seed = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"bvid":"BVRestart","aid":1234,"title":"原始标题"}"#.utf8))
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        model.scheduleRecommendMetadataHydration(for: [seed], revision: model.requestRevision)
        let old = try XCTUnwrap(model.recommendMetadataHydrationTasks.first)
        model.cancelRecommendMetadataHydrationTasks()
        model.scheduleRecommendMetadataHydration(for: [seed], revision: model.requestRevision)
        let replacement = try XCTUnwrap(model.recommendMetadataHydrationTasks.first)
        XCTAssertNotEqual(old.key, replacement.key)
        XCTAssertTrue(old.value.isCancelled)
        model.scheduleRecommendMetadataHydration(for: [seed], revision: model.requestRevision)
        XCTAssertEqual(model.recommendMetadataHydrationTasks.count, 1)
        model.cancelRecommendMetadataHydrationTasks()
        await old.value.value
        await replacement.value.value
        XCTAssertTrue(model.recommendMetadataHydrationTasks.isEmpty)
    }

    @MainActor func testDuplicateRecommendMetadataHydrationResultsDoNotCrashOrDuplicateFeed() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        RequestContractURLProtocol.install { request in
            Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"bvid":"BVDuplicateHydration","aid":1,"title":"补全标题","pubdate":1700000000,"owner":{"mid":9,"name":"UP","face":"https://fixture.invalid/face.png"}}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "", recommendSource: .app)
        let seed = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"bvid":"BVDuplicateHydration","aid":1,"title":"原始标题"}"#.utf8))
        let snapshots = HydrationSnapshotRecorder()
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            snapshotStorage: snapshots)
        model.updateFeed([seed])
        model.scheduleRecommendMetadataHydration(
            for: [seed, seed], revision: model.requestRevision)
        let task = try XCTUnwrap(model.recommendMetadataHydrationTasks.values.first)
        await task.value
        XCTAssertEqual(model.videos.count, 1)
        XCTAssertEqual(model.videos.first?.bvid, seed.bvid)
        XCTAssertEqual(model.videos.first?.pubdate, 1_700_000_000)
        XCTAssertEqual(snapshots.saved.withLock { $0.count }, 1)
        XCTAssertEqual(snapshots.saved.withLock { $0.first?.first?.pubdate }, 1_700_000_000)
        XCTAssertTrue(model.recommendMetadataHydrationTasks.isEmpty)
    }
    @MainActor func testRecommendMetadataLookaheadHydratesTailCardsBeyondInitialLimitWithoutDuplicates() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            let aid =
                URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first {
                    $0.name == "aid"
                }?.value ?? "0"
            let pubdate = 1_700_000_000 + (Int(aid) ?? 0) * 60
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"bvid":"BVTail\#(aid)","aid":\#(aid),"title":"标题\#(aid)","pubdate":\#(pubdate),"owner":{"mid":9,"name":"UP","face":"https://fixture.invalid/face.png"}}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "", recommendSource: .app)
        let seeds: [VideoItem] = try (1...18).map { index in
            try JSONDecoder.bili.decode(
                VideoItem.self, from: Data(#"{"bvid":"BVTail\#(index)","aid":\#(index),"title":"标题\#(index)"}"#.utf8))
        }
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        model.updateFeed(seeds)
        model.scheduleRecommendMetadataHydration(for: seeds, revision: model.requestRevision)
        for task in Array(model.recommendMetadataHydrationTasks.values) { await task.value }
        let hydratedAfterRefresh = model.videos.filter { $0.pubdate != nil }.count
        XCTAssertGreaterThan(hydratedAfterRefresh, 0)
        XCTAssertLessThan(hydratedAfterRefresh, seeds.count)

        model.scheduleImageLookahead(visibleIndex: hydratedAfterRefresh)
        for task in Array(model.recommendMetadataHydrationTasks.values) { await task.value }
        if model.videos.contains(where: { $0.pubdate == nil }) {
            model.scheduleImageLookahead(visibleIndex: seeds.count - 1)
            for task in Array(model.recommendMetadataHydrationTasks.values) { await task.value }
        }

        XCTAssertTrue(model.videos.allSatisfy { $0.pubdate != nil })
        XCTAssertTrue(model.recommendMetadataHydrationTasks.isEmpty)
        let requestedAIDs = recorder.requests.compactMap { request in
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first {
                $0.name == "aid"
            }?.value
        }
        XCTAssertEqual(requestedAIDs.count, seeds.count)
        XCTAssertEqual(Set(requestedAIDs).count, seeds.count)
    }
    @MainActor func testPgcSummaryLeavesSkeletonAfterSeedResolvesWithoutReplacingViewModel() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"result":{"season_id":100,"title":"测试番剧","episodes":[{"ep_id":101,"cid":1001,"title":"1"},{"ep_id":102,"cid":1002,"title":"2"}]}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let seed = try XCTUnwrap(
            PgcSeasonRoute(episodeID: 101, seasonID: 100, title: "番剧", cover: nil).episodeSeedVideo)
        let model = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(api.libraryStore)
        let container = VideoDetailSwiftUIContainerModel(
            viewModel: model, initialVideo: seed, runtimeSettings: runtime,
            rotationCoordinator: PlaybackRotationCoordinator(), initialContentTab: .detail)
        var summaryHeight: CGFloat = 0
        var renderedCID: Int?
        let controller = UIHostingController(
            rootView: PgcSummaryRefreshHarness(
                viewModel: model, gate: container.contentUpdateGate, runtimeSettings: runtime.snapshot,
                onHeight: { height, cid in
                    summaryHeight = height
                    renderedCID = cid
                }
            ).environmentObject(AppDependencies()).environmentObject(api.libraryStore).environment(api.libraryStore).environmentObject(
                api.sessionStore))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            model.stopPlaybackForNavigation()
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        for _ in 0..<200 where summaryHeight == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThan(summaryHeight, 0)
        let skeletonHeight = summaryHeight
        XCTAssertNil(renderedCID)
        XCTAssertTrue(recorder.requests.isEmpty, "The unresolved seed must not race the foreground query")
        let resolved = try await model.fetchFullDetail(identity: model.detailLoadIdentity, priority: .userInitiated)
        // Keep the same parent and model identity, as the production shell does.
        model.detail = seed.mergingFilledValues(from: resolved)
        // Check the mounted view's resolved episode and layout transition. The exact
        // height delta depends on typography and the compact episode selector.
        for _ in 0..<200 where renderedCID != 1001 || summaryHeight <= skeletonHeight {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(renderedCID, 1001)
        XCTAssertGreaterThan(summaryHeight, skeletonHeight, "Season information must replace the skeleton")
        XCTAssertEqual(recorder.requests.count, 1, "The section must reuse the resolved season response")
        XCTAssertEqual(model.detail.cid, 1001)
    }
    @MainActor func testDynamicPgcPlayerSeedResolvesExactEpisodeInsideDetailPipeline() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"result":{"season_id":100,"episodes":[{"ep_id":101,"cid":1001,"bvid":"BVPGC101","title":"1"},{"ep_id":102,"cid":1002}],"user_status":{"progress":{"last_ep_id":102}}}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let seed = try XCTUnwrap(
            PgcSeasonRoute(episodeID: 101, seasonID: 100, title: "番剧", cover: nil).episodeSeedVideo)
        let model = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
        let identity = model.detailLoadIdentity
        XCTAssertEqual(identity, .pgcEpisode(episodeID: 101, seasonID: 100))
        XCTAssertFalse(model.activateCurrentDetailForFastStart(source: "test"))
        let video = try await model.fetchFullDetail(identity: identity, priority: .userInitiated)
        XCTAssertEqual(video.pgcEpisodeID, 101)
        XCTAssertEqual(video.cid, 1001)
        XCTAssertEqual(seed.mergingFilledValues(from: video).bvid, "BVPGC101")
        XCTAssertEqual(seed.mergingFilledValues(from: video).cid, 1001)
        XCTAssertEqual(recorder.requests.count, 1)
        XCTAssertEqual(recorder.request?.url?.path, "/pgc/view/web/season")
        XCTAssertEqual(recorder.request?.networkServiceType, .responsiveData)
        XCTAssertEqual(Self.queryValue(named: "ep_id", in: try XCTUnwrap(recorder.request)), "101")
        _ = try await api.fetchPgcSeasonInfo(seasonID: 100, epID: 101)
        XCTAssertEqual(
            recorder.requests.count, 1,
            "The episode section must reuse the foreground response despite its lower request priority")
        model.stopPlaybackForNavigation()
        XCTAssertTrue(model.isPlaybackInvalidatedForNavigation)
    }
    @MainActor func testDynamicPgcResolutionFailureNeverUsesAnotherEpisodeAndCanRetry() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            throw URLError(.timedOut)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let seed = try XCTUnwrap(
            PgcSeasonRoute(episodeID: 901, seasonID: nil, title: "番剧", cover: nil).episodeSeedVideo)
        let model = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
        defer { model.stopPlaybackForNavigation() }
        await model.loadFullDetailAndMetadata(priority: .userInitiated)
        guard case .failed = model.state else { return XCTFail("Timeout must remain a real failure") }
        XCTAssertNil(model.selectedCID)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"result":{"episodes":[{"ep_id":901},{"ep_id":902,"cid":9002}],"user_status":{"progress":{"last_ep_id":902}}}}"#
            )
        }
        await model.loadFullDetailAndMetadata(priority: .userInitiated)
        XCTAssertEqual(model.state, .failed("该分集不可播放或已失效"))
        XCTAssertEqual(model.detail, seed)
        XCTAssertNil(model.selectedCID)
        XCTAssertEqual(recorder.requests.count, BiliNetworkRetryPolicy.api.attempts + 1)
        XCTAssertTrue(recorder.requests.allSatisfy { $0.url?.path == "/pgc/view/web/season" })
        let ugc = try JSONDecoder.bili.decode(VideoItem.self, from: Data(#"{"bvid":"BVordinary","title":"普通视频"}"#.utf8))
        let ugcModel = VideoDetailViewModel(
            seedVideo: ugc, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
        XCTAssertEqual(ugcModel.detailLoadIdentity, .bvid("BVordinary"))
        ugcModel.stopPlaybackForNavigation()
    }
    @MainActor func testPgcSigningWarmupReusesKeysWithoutChangingSelectedEpisode() async throws {
        let defaults = UserDefaults.standard
        let persistedKeysKey = "cc.bili.persisted-wbi-keys.v1"
        let previousKeys = defaults.object(forKey: persistedKeysKey)
        defer {
            if let previousKeys {
                defaults.set(previousKeys, forKey: persistedKeysKey)
            } else { defaults.removeObject(forKey: persistedKeysKey) }
            RequestContractURLProtocol.reset()
        }
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
            )
        }
        let api = try makeAPI(cookieHeader: "")
        await api.state.clearWBIKeys()
        let seed = try XCTUnwrap(
            PgcSeasonRoute(episodeID: 101, seasonID: nil, title: "番剧", cover: nil).episodeSeedVideo)
        let model = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
        defer { model.stopPlaybackForNavigation() }
        model.schedulePgcPlaybackSigningKeyWarmup()
        for task in Array(model.backgroundTasks.values) { await task.value }
        XCTAssertEqual(model.detail, seed)
        XCTAssertNil(model.selectedCID)
        XCTAssertEqual(model.state, .idle)
        let keys = try await api.fetchWBIKeys(priority: URLSessionTask.highPriority)
        XCTAssertEqual(keys.imgKey, "abc")
        XCTAssertEqual(recorder.requests.map(\.url?.path), ["/x/web-interface/nav"])
        XCTAssertEqual(recorder.request?.networkServiceType, .responsiveData)
        // Cleanup of completed tasks and navigation cancellation happen later.
        let trackedTaskIDs = Set(model.backgroundTasks.keys)
        model.stopPlaybackForNavigation()
        model.schedulePgcPlaybackSigningKeyWarmup()
        XCTAssertEqual(
            Set(model.backgroundTasks.keys), trackedTaskIDs, "An exited page must not schedule another warmup")
        XCTAssertEqual(recorder.requests.count, 1)
        model.finishPlaybackStopAfterNavigationTransition()
        XCTAssertTrue(model.backgroundTasks.isEmpty)
    }
    @MainActor func testPgcSigningWarmupFailureDoesNotBlockEpisodeResolution() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let defaults = UserDefaults.standard
        let persistedKeysKey = "cc.bili.persisted-wbi-keys.v1"
        let previousKeys = defaults.object(forKey: persistedKeysKey)
        defer {
            if let previousKeys {
                defaults.set(previousKeys, forKey: persistedKeysKey)
            } else { defaults.removeObject(forKey: persistedKeysKey) }
            RequestContractURLProtocol.reset()
        }
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(for: request, body: #"{"code":-400,"data":null}"#)
            }
            return Self.response(for: request, body: #"{"code":0,"result":{"episodes":[{"ep_id":777,"cid":7771}]}}"#)
        }
        let api = try makeAPI(cookieHeader: "")
        await api.state.clearWBIKeys()
        let seed = try XCTUnwrap(
            PgcSeasonRoute(episodeID: 777, seasonID: nil, title: "番剧", cover: nil).episodeSeedVideo)
        let model = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
        defer { model.stopPlaybackForNavigation() }
        model.schedulePgcPlaybackSigningKeyWarmup()
        let video = try await model.fetchFullDetail(identity: model.detailLoadIdentity, priority: .userInitiated)
        for task in Array(model.backgroundTasks.values) { await task.value }
        XCTAssertEqual(video.cid, 7771)
        XCTAssertEqual(video.pgcEpisodeID, 777)
        XCTAssertEqual(model.state, .idle, "Warmup failure must not publish a detail failure")
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/pgc/view/web/season" }.count, 1)
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/x/web-interface/nav" }.count, 1)
    }
    @MainActor func testAccountBlacklistReadAndUnblockContract() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/relation/blacks" {
                return Self.response(
                    for: request, body: #"{"code":0,"data":{"total":1,"list":[{"mid":123,"uname":"测试用户"}]}}"#)
            }
            return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001; bili_jct=csrf-value")
        let result = try await api.fetchAccountBlacklist(page: 2, expectedAccountMID: 1001)
        XCTAssertEqual(result.total, 1)
        XCTAssertEqual(result.list?.first?.uname, "测试用户")
        let read = try XCTUnwrap(recorder.request)
        XCTAssertEqual(read.url?.path, "/x/relation/blacks")
        let query = URLComponents(url: try XCTUnwrap(read.url), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertTrue(query?.contains(URLQueryItem(name: "pn", value: "2")) == true)
        XCTAssertTrue(query?.contains(URLQueryItem(name: "ps", value: "50")) == true)
        try await api.unblockUploader(mid: 123, expectedAccountMID: 1001)
        let mutation = try XCTUnwrap(recorder.request)
        XCTAssertEqual(mutation.url?.path, "/x/relation/modify")
        XCTAssertEqual(mutation.httpMethod, "POST")
        let body = formValues(in: mutation)
        XCTAssertEqual(body["act"], "6")
        XCTAssertEqual(body["fid"], "123")
        XCTAssertEqual(body["csrf"], "csrf-value")
        do {
            try await api.unblockUploader(mid: 123, expectedAccountMID: 999)
            XCTFail("Account mismatch must prevent mutation")
        } catch BiliAPIError.missingSESSDATA {}
    }
    @MainActor func testLibraryManagementBatchRequestsOnlyChangeSpecifiedFolder() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let context = try await api.libraryManagementContext(purpose: .interaction)
        try await api.changeFavoriteResources(aids: [11, 12], removeFolderID: 9, context: context)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/v3/fav/resource/batch-deal")
        XCTAssertEqual(formValues(in: request)["resources"], "11:2,12:2")
        XCTAssertEqual(formValues(in: request)["del_media_ids"], "9")
        XCTAssertEqual(formValues(in: request)["add_media_ids"], "")
        XCTAssertEqual(formValues(in: request)["csrf"], "csrf")
    }
    @MainActor func testLibraryManagementMoveReportsSecondStepFailure() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            let body =
                recorder.requests.count == 2 ? #"{"code":-400,"message":"remove failed"}"# : #"{"code":0,"data":{}}"#
            return Self.response(for: request, body: body)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let controller = AccountLibraryManagementController(api: api)
        controller.setDisplayedContext(api.requestSnapshot(purpose: .interaction), purpose: .interaction)
        let folder = try JSONDecoder.bili.decode(FavoriteFolder.self, from: Data(#"{"id":9,"mid":1001,"attr":2}"#.utf8))
        let entries = try JSONDecoder.bili.decode(
            DynamicJSONValue.self, from: Data(#"[{"bvid":"BVtest","aid":11,"title":"test"}]"#.utf8)
        ).accountVideoEntries
        await controller.perform(entries: entries, source: folder, action: .move(10))
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertEqual(formValues(in: recorder.requests[0])["add_media_ids"], "10")
        XCTAssertEqual(formValues(in: recorder.requests[0])["del_media_ids"], "")
        XCTAssertEqual(formValues(in: recorder.requests[1])["del_media_ids"], "9")
        XCTAssertTrue(controller.message?.contains("已加入目标收藏夹") == true)
        XCTAssertTrue(controller.message?.contains("已完成 0") == true)
        XCTAssertFalse(controller.isBusy)
    }
    @MainActor func testLibraryManagementCopyKeepsSourceAndChunksRequests() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let controller = AccountLibraryManagementController(api: api)
        controller.setDisplayedContext(api.requestSnapshot(purpose: .interaction), purpose: .interaction)
        let folder = try JSONDecoder.bili.decode(FavoriteFolder.self, from: Data(#"{"id":9,"mid":1001,"attr":2}"#.utf8))
        let data = try JSONSerialization.data(
            withJSONObject: (1...45).map { ["aid": $0, "bvid": "BV\($0)", "title": "test"] })
        let entries = try JSONDecoder.bili.decode(DynamicJSONValue.self, from: data).accountVideoEntries
        await controller.perform(entries: entries, source: folder, action: .copy(10))
        XCTAssertEqual(recorder.requests.count, 3)
        for request in recorder.requests {
            XCTAssertEqual(formValues(in: request)["del_media_ids"], "")
            XCTAssertLessThanOrEqual(formValues(in: request)["resources"]!.split(separator: ",").count, 20)
        }
        XCTAssertEqual(controller.message, "已完成 45 项")
    }
    @MainActor func testLibraryManagementFailureStopsFurtherBatches() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if recorder.requests.count == 2 { throw URLError(.timedOut) }
            return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let controller = AccountLibraryManagementController(api: api)
        controller.setDisplayedContext(api.requestSnapshot(purpose: .historyRead), purpose: .historyRead)
        let data = try JSONSerialization.data(
            withJSONObject: (1...45).map { ["aid": $0, "bvid": "BV\($0)", "title": "test"] })
        let entries = try JSONDecoder.bili.decode(DynamicJSONValue.self, from: data).accountVideoEntries
        await controller.perform(entries: entries, source: nil, action: .remove)
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertTrue(controller.message?.contains("已完成 20 项") == true)
        XCTAssertTrue(controller.message?.contains("其余操作未完成") == true)
    }
    @MainActor func testLibraryManagementEmptySelectionAndMissingContextNeverMutate() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let controller = AccountLibraryManagementController(api: api)
        await controller.perform(entries: [], source: nil, action: .remove)
        XCTAssertNil(controller.message)
        let entries = try JSONDecoder.bili.decode(
            DynamicJSONValue.self, from: Data(#"[{"bvid":"BVtest","aid":11}]"#.utf8)
        ).accountVideoEntries
        await controller.perform(entries: entries, source: nil, action: .remove)
        XCTAssertTrue(controller.message?.contains("账号已切换") == true)
        XCTAssertTrue(recorder.requests.isEmpty)
    }
    @MainActor func testLibraryManagementCapturedAccountCannotMutateAfterSwitch() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let context = try await api.libraryManagementContext(purpose: .historyRead)
        try api.sessionStore.saveLoginCookies(
            ["SESSDATA": "other", "DedeUserID": "2002", "bili_jct": "newcsrf"], credentialKind: .web)
        do {
            try await api.removeWatchLater(aids: [11], context: context)
            XCTFail("Must reject old context")
        } catch is CancellationError {}
        XCTAssertTrue(recorder.requests.isEmpty)
    }
    @MainActor func testLibraryManagementWatchLaterContractsAndChangeRevision() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let context = try await api.libraryManagementContext(purpose: .historyRead)
        try await api.setWatchLater(aid: 11, added: true, context: context)
        try await api.removeWatchLater(aids: [11, 12], context: context)
        try await api.clearWatchLater(context: context)
        XCTAssertEqual(
            recorder.requests.map { $0.url!.path },
            ["/x/v2/history/toview/add", "/x/v2/history/toview/v2/dels", "/x/v2/history/toview/clear"])
        XCTAssertEqual(formValues(in: recorder.requests[0])["aid"], "11")
        XCTAssertEqual(formValues(in: recorder.requests[1])["resources"], "11,12")
        XCTAssertEqual(formValues(in: recorder.requests[2])["clean_type"], nil)
        XCTAssertEqual(api.libraryStore.accountLibraryChangeRevision, 3)
        XCTAssertEqual(api.libraryStore.accountWatchLaterChangeRevision, 3)
        XCTAssertEqual(api.libraryStore.accountFavoriteChangeRevision, 0)
    }
    @MainActor func testLibraryManagementDefaultAndForeignFolderProtection() async throws {
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let context = try await api.libraryManagementContext(purpose: .interaction)
        let standard = try JSONDecoder.bili.decode(
            FavoriteFolder.self, from: Data(#"{"id":9,"mid":1001,"attr":1}"#.utf8))
        XCTAssertTrue(standard.isDefaultFolder)
        XCTAssertTrue(standard.isPrivateFolder)
        let foreign = try JSONDecoder.bili.decode(
            FavoriteFolder.self, from: Data(#"{"id":10,"mid":2002,"attr":2}"#.utf8))
        XCTAssertFalse(foreign.canManage(accountMID: 1001))
        for folder in [standard, foreign] {
            do {
                try await api.deleteFavoriteFolder(folder, context: context)
                XCTFail("Protected folder")
            } catch BiliAPIError.api {}
        }
    }
    @MainActor func testLibraryManagementFolderCRUDAndSortContracts() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let context = try await api.libraryManagementContext(purpose: .interaction)
        let folder = try JSONDecoder.bili.decode(
            FavoriteFolder.self, from: Data(#"{"id":9,"mid":1001,"attr":2,"cover":"https://example.com/cover"}"#.utf8))
        try await api.saveFavoriteFolder(folder: nil, title: "新收藏夹", intro: "介绍", isPrivate: true, context: context)
        try await api.saveFavoriteFolder(folder: folder, title: "重命名", intro: "新介绍", isPrivate: false, context: context)
        try await api.sortFavoriteFolders(ids: [1, 9, 10], context: context)
        try await api.deleteFavoriteFolder(folder, context: context)
        XCTAssertEqual(formValues(in: recorder.requests[0])["privacy"], "1")
        XCTAssertEqual(formValues(in: recorder.requests[1])["media_id"], "9")
        XCTAssertEqual(formValues(in: recorder.requests[1])["cover"], "https://example.com/cover")
        XCTAssertEqual(formValues(in: recorder.requests[2])["sort"], "1,9,10")
        XCTAssertNotNil(formValues(in: recorder.requests[2])["sign"])
        XCTAssertEqual(formValues(in: recorder.requests[3])["media_ids"], "9")
    }
    @MainActor func testLibraryManagementLoggedOutCannotReadMutationContext() async throws {
        let api = try makeAPI(cookieHeader: "")
        do {
            _ = try await api.libraryManagementContext(purpose: .interaction)
            XCTFail("Login required")
        } catch BiliAPIError.missingSESSDATA {}
    }
    @MainActor func testLibraryManagementRefreshKeepsAllLoadedPagesAndServerCounts() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/v3/fav/folder/created/list-all" {
                return Self.response(
                    for: request, body: #"{"code":0,"data":{"list":[{"id":9,"mid":1001,"attr":2,"media_count":40}]}}"#)
            }
            let pn = Int(Self.queryValue(named: "pn", in: request) ?? "1") ?? 1
            let medias = ((pn - 1) * 20 + 1...pn * 20).map { ["aid": $0, "bvid": "BV\($0)", "title": "test"] }
            let data = try JSONSerialization.data(withJSONObject: [
                "code": 0, "data": ["medias": medias, "has_more": pn == 1],
            ])
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let model = MineViewModel(api: api, sessionStore: api.sessionStore)
        let folder = try JSONDecoder.bili.decode(FavoriteFolder.self, from: Data(#"{"id":9,"mid":1001,"attr":2}"#.utf8))
        await model.refreshFavoriteFolder(folder)
        await model.loadMoreFavoriteFolder(folder)
        XCTAssertEqual(model.favoriteFolderEntries[9]?.count, 40)
        api.libraryStore.recordAccountLibraryChange()
        await model.refreshFavoriteFolder(folder)
        XCTAssertEqual(model.favoriteFolderEntries[9]?.count, 40)
        XCTAssertEqual(model.favoriteFolders.first?.mediaCount, 40)
        XCTAssertEqual(model.favoriteFolderHasMore[9], false)
        let pageReads = recorder.requests.filter { $0.url?.path == "/x/v3/fav/resource/list" }
        XCTAssertEqual(pageReads.map { Self.queryValue(named: "pn", in: $0) }, ["1", "2", "1", "2"])
    }
    @MainActor func testLibraryManagementLateReadDoesNotRepopulateOldAccount() async throws {
        let started = expectation(description: "old request started")
        let gate = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            if request.value(forHTTPHeaderField: "Cookie")?.contains("DedeUserID=1001") == true {
                started.fulfill()
                _ = gate.wait(timeout: .now() + 2)
                return Self.response(
                    for: request, body: #"{"code":0,"data":{"list":[{"aid":11,"bvid":"BVold","title":"old"}]}}"#)
            }
            return Self.response(
                for: request, body: #"{"code":0,"data":{"list":[{"aid":22,"bvid":"BVnew","title":"new"}]}}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let model = MineViewModel(api: api, sessionStore: api.sessionStore)
        let pending = Task { await model.refreshWatchLater() }
        await fulfillment(of: [started], timeout: 2)
        try api.sessionStore.saveLoginCookies(
            ["SESSDATA": "other", "DedeUserID": "2002", "bili_jct": "newcsrf"], credentialKind: .web)
        gate.signal()
        await pending.value
        XCTAssertTrue(model.accountWatchLater.isEmpty)
        await model.synchronizeManagedLibrary(kind: .watchLater)
        XCTAssertEqual(model.accountWatchLater.map(\.bvid), ["BVnew"])
    }
    @MainActor func testLibraryManagementWatchLaterUsesHistoryAccountNotInteractionAccount() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001; bili_jct=csrf-main")
        try api.sessionStore.saveLoginCookies(
            ["SESSDATA": "playback", "DedeUserID": "2002", "bili_jct": "csrf-playback"], credentialKind: .web)
        try api.sessionStore.selectMainAccount(mid: 1001)
        try api.sessionStore.selectPlaybackAccount(mid: 2002)
        try api.sessionStore.selectInteractionAccount(mid: 1001)
        try api.sessionStore.setHistoryAccountPolicy(.playback)
        let context = try await api.libraryManagementContext(purpose: .historyRead)
        try await api.removeWatchLater(aids: [11], context: context)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie")?.contains("DedeUserID=2002") == true)
        XCTAssertEqual(formValues(in: request)["csrf"], "csrf-playback")
    }
    @MainActor func testLibraryManagementRevisionsDoNotDependOnFormerExperimentPreference() {
        let defaults = UserDefaults(suiteName: "LibraryManagementPromotionTests.\(UUID().uuidString)")!
        defaults.set(false, forKey: "cc.bili.experimental.accountLibraryManagement.v1")
        let store = LibraryStore(userDefaults: defaults)
        store.recordAccountLibraryChange()
        store.recordAccountLibraryChange(purpose: .historyRead)
        XCTAssertEqual(store.accountFavoriteChangeRevision, 1)
        XCTAssertEqual(store.accountWatchLaterChangeRevision, 1)
        XCTAssertEqual(store.accountLibraryChangeRevision, 2)
    }
    @MainActor func testWatchLaterFetchIgnoresLocalCacheAndSynchronizesMembershipCache() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/v2/history/toview" {
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"count":1,"list":[{"aid":11,"bvid":"BV11","title":"watch later"}]}}"#)
            }
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let snapshot = api.requestSnapshot(purpose: .historyRead)
        XCTAssertNil(
            api.libraryStore.cachedWatchLaterContains(
                aid: 11, bvid: "BV11", accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader))
        let entries = try await api.fetchAccountWatchLater()
        XCTAssertEqual(entries.map(\.aid), [11])
        XCTAssertEqual(recorder.requests.first?.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(
            api.libraryStore.cachedWatchLaterContains(
                aid: 11, bvid: "BV11", accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader), true)
        XCTAssertEqual(
            api.libraryStore.cachedWatchLaterContains(
                aid: nil, bvid: "bv11", accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader), true)
        XCTAssertEqual(
            api.libraryStore.cachedWatchLaterContains(
                aid: 22, bvid: "BV22", accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader), false)
        let context = try await api.libraryManagementContext(purpose: .historyRead)
        try await api.setWatchLater(aid: 22, added: true, context: context)
        XCTAssertEqual(
            api.libraryStore.cachedWatchLaterContains(
                aid: 22, bvid: "BV22", accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader), true)
        try await api.removeWatchLater(aids: [11], context: context)
        XCTAssertEqual(
            api.libraryStore.cachedWatchLaterContains(
                aid: 11, bvid: "BV11", accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader), false)
        XCTAssertEqual(
            api.libraryStore.cachedWatchLaterContains(
                aid: nil, bvid: "BV11", accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader), false)
        try await api.clearWatchLater(context: context)
        XCTAssertEqual(
            api.libraryStore.cachedWatchLaterContains(
                aid: 22, bvid: "BV22", accountMID: snapshot.currentUserMID,
                credentialVersion: snapshot.playbackCredentialVersion, cookieHeader: snapshot.cookieHeader), false)
    }
    override func tearDown() {
        RequestContractURLProtocol.reset()
        super.tearDown()
    }
    @MainActor func testSearchSuggestBuildsStableEncodedQueryForwardsHeadersAndDecodes() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "search request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            guard request.url?.path == "/main/suggest" else {
                return Self.response(for: request, body: #"{"code":-404,"message":"unexpected"}"#)
            }
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"result":{"tag":[{"value":"测试结果","ref":7,"name":"<em class=\\"suggest_high_light\\">测试</em>结果"}]}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let cookieHeader = "SESSDATA=session-value; DedeUserID=1001; buvid3=buvid-value"
        let api = try makeAPI(cookieHeader: cookieHeader)
        let term = "A+B & 中/文"
        let suggestions = try await api.fetchSearchSuggest(term: term)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(suggestions.map(\.value), ["测试结果"])
        XCTAssertEqual(suggestions.map(\.name), [#"<em class="suggest_high_light">测试</em>结果"#])
        let request = try XCTUnwrap(recorder.request)
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(url.host, "s.search.bilibili.com")
        XCTAssertEqual(url.path, "/main/suggest")
        XCTAssertEqual(
            components.queryItems,
            [
                URLQueryItem(name: "highlight", value: ""), URLQueryItem(name: "main_ver", value: "v1"),
                URLQueryItem(name: "term", value: term),
            ])
        XCTAssertEqual(components.percentEncodedQuery, "highlight=&main_ver=v1&term=A+B%20%26%20%E4%B8%AD/%E6%96%87")
        XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie")), cookieValues(in: cookieHeader))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://www.bilibili.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json, text/plain, */*")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "User-Agent"),
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        )
    }
    @MainActor func testSearchHotSearchPropagatesAPIErrorResponse() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "search API error captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}
                        """)
            }
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":-352,"message":"风控校验失败","data":null}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value")
        do {
            _ = try await api.fetchHotSearch()
            XCTFail("Expected the API error to be propagated")
        } catch let error as BiliAPIError {
            guard case .api(let code, let message) = error else { return XCTFail("Unexpected API error: \(error)") }
            XCTAssertEqual(code, -352)
            XCTAssertEqual(message, "风控校验失败")
        }
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.request?.url?.path, "/x/web-interface/wbi/search/square")
    }
    @MainActor func testMainCommentsBuildsRequestAndDecodesPaginationAndComments() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "main comments request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"replies":[{"rpid":12345,"like":9,"action":1}],"top_replies":[],"cursor":{"next":"next-cursor","is_end":false}}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let cursor = "cursor/with+symbols"
        let page = try await api.fetchComments(oid: "456", type: 11, cursor: cursor, sort: .hot)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(page.replies?.map(\.id), [12345])
        XCTAssertEqual(page.replies?.first?.like, 9)
        XCTAssertEqual(page.replies?.first?.likeState, 1)
        let request = try XCTUnwrap(recorder.request)
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(url.path, "/x/v2/reply/main")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        var query = Self.queryValues(in: components)
        let pagination = try XCTUnwrap(query.removeValue(forKey: "pagination_str"))
        let paginationObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(pagination.utf8)) as? [String: String])
        XCTAssertEqual(paginationObject, ["offset": cursor])
        XCTAssertEqual(query, ["oid": "456", "type": "11", "mode": "3", "plat": "1"])
    }
    @MainActor func testMainCommentsWithAppAccessKeyRetriesGrpcOnceAndOnlyFallsBackToWebOnInitialPage() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == BiliReplyMainListCodec.endpointPath {
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["grpc-status": "13"])!
                return (response, Data())
            }
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"replies":[{"rpid":56789,"like":2,"action":0}],"top_replies":[],"cursor":{"next":"","is_end":true}}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key")
        do {
            _ = try await api.fetchComments(oid: "456", type: 11, cursor: "page-2", sort: .hot)
            XCTFail("Expected gRPC pagination failure without falling back to web endpoint")
        } catch {
            // Expected: build 108 policy keeps pagination on gRPC only.
        }
        XCTAssertEqual(
            recorder.requests.compactMap { $0.url?.path },
            [BiliReplyMainListCodec.endpointPath, BiliReplyMainListCodec.endpointPath])
        let initialPage = try await api.fetchComments(oid: "456", type: 11, cursor: "", sort: .hot)
        XCTAssertEqual(initialPage.replies?.map(\.id), [56789])
        XCTAssertEqual(
            recorder.requests.compactMap { $0.url?.path },
            [
                BiliReplyMainListCodec.endpointPath, BiliReplyMainListCodec.endpointPath,
                BiliReplyMainListCodec.endpointPath, BiliReplyMainListCodec.endpointPath, "/x/v2/reply/main",
            ])
    }
    @MainActor func testGuestCommentReadsStayAnonymousAfterGrpcFailure() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path.hasPrefix("/x/v2/reply/") == true {
                return Self.response(for: request, body: #"{"code":0,"data":{"replies":[]}}"#)
            }
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["grpc-status": "13"])!
            return (response, Data())
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf", accessKey: "test-key", guestModeEnabled: true)
        _ = try await api.fetchComments(oid: "456", type: 1)
        _ = try await api.fetchCommentReplies(oid: "456", type: 1, root: 123)
        _ = try await api.fetchCommentDialog(oid: "456", type: 1, root: 123, dialog: 456)
        let requests = recorder.requests
        XCTAssertEqual(requests.compactMap { $0.url?.path }.filter { $0.hasPrefix("/x/v2/reply/") },
            ["/x/v2/reply/main", "/x/v2/reply/reply", "/x/v2/reply/dialog/cursor"])
        for request in requests {
            let cookies = cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(cookies["SESSDATA"])
            XCTAssertNil(cookies["DedeUserID"])
            XCTAssertNil(cookies["bili_jct"])
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        }
    }
    @MainActor func testMainCommentsInGuestModeUsesAnonymousGrpcWithoutAuthorizationHeader() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let emptyAuthHeaders = BiliListenerPlaylistCodec.grpcHeaders(
            accessKey: "", buvid: "test-buvid", networkClass: .wifi, traceID: "test-trace")
        XCTAssertNil(emptyAuthHeaders["authorization"])
        let authHeaders = BiliListenerPlaylistCodec.grpcHeaders(
            accessKey: "app-access-key", buvid: "test-buvid", networkClass: .wifi, traceID: "test-trace")
        XCTAssertEqual(authHeaders["authorization"], "identify_v1 app-access-key")
        var replyContent = BiliProtoWriter()
        replyContent.appendString(field: 1, value: "游客态 gRPC 评论")
        var member = BiliProtoWriter()
        member.appendVarint(field: 1, value: 9527)
        member.appendString(field: 2, value: "测试用户")
        var reply = BiliProtoWriter()
        reply.appendVarint(field: 2, value: 778899)
        reply.appendVarint(field: 3, value: 456)
        reply.appendVarint(field: 4, value: 1)
        reply.appendVarint(field: 5, value: 9527)
        reply.appendMessage(field: 13, data: member.data)
        reply.appendMessage(field: 12, data: replyContent.data)
        var cursorReply = BiliProtoWriter()
        cursorReply.appendVarint(field: 4, value: 0)
        var paginationReply = BiliProtoWriter()
        paginationReply.appendString(field: 1, value: "guest-next-offset")
        var mainReply = BiliProtoWriter()
        mainReply.appendMessage(field: 1, data: cursorReply.data)
        mainReply.appendMessage(field: 2, data: reply.data)
        mainReply.appendMessage(field: 20, data: paginationReply.data)
        let framedPayload = BiliListenerPlaylistCodec.frame(mainReply.data)
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["grpc-status": "0", "bili-status-code": "0"])!
            return (response, framedPayload)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let page = try await api.fetchComments(oid: "456", type: 1, cursor: "", sort: .hot)
        XCTAssertEqual(page.replies?.map(\.id), [778899])
        XCTAssertEqual(page.replies?.first?.content?.message, "游客态 gRPC 评论")
        XCTAssertEqual(page.cursor?.effectiveNext, "guest-next-offset")
        XCTAssertEqual(page.cursor?.isEnd, false)
        XCTAssertEqual(recorder.requests.compactMap { $0.url?.path }, [BiliReplyMainListCodec.endpointPath])
        let request = try XCTUnwrap(recorder.request)
        XCTAssertNil(request.value(forHTTPHeaderField: "authorization"))
    }
    @MainActor func testCommentRepliesBuildsPagingAndTimeSortRequestAndDecodes() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "comment replies request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"replies":[{"rpid":67890,"like":4,"action":"1"}],"top_replies":[]}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let page = try await api.fetchCommentReplies(oid: "456", type: 11, root: 987, page: 3, sort: .time)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(page.replies?.map(\.id), [67890])
        XCTAssertEqual(page.replies?.first?.like, 4)
        XCTAssertEqual(page.replies?.first?.likeState, 1)
        let request = try XCTUnwrap(recorder.request)
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(url.path, "/x/v2/reply/reply")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(
            Self.queryValues(in: components),
            ["oid": "456", "type": "11", "root": "987", "pn": "3", "ps": "20", "sort": "1"])
    }
    @MainActor func testCommentDialogBuildsRequestAndDecodesResponse() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "comment dialog request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"replies":[{"rpid":24680,"like":6,"action":1}],"top_replies":[]}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let page = try await api.fetchCommentDialog(oid: "321", type: 1, root: 654, dialog: 987, size: 12)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(page.replies?.map(\.id), [24680])
        XCTAssertEqual(page.replies?.first?.like, 6)
        XCTAssertEqual(page.replies?.first?.likeState, 1)
        let request = try XCTUnwrap(recorder.request)
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(url.path, "/x/v2/reply/dialog/cursor")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(
            Self.queryValues(in: components), ["oid": "321", "type": "1", "root": "654", "dialog": "987", "size": "12"])
    }
    @MainActor func testCommentsRepliesAndDialogForwardExplicitCookieHeader() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "comment reads captured")
        requestExpectation.expectedFulfillmentCount = 3
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"replies":[{"rpid":13579}],"top_replies":[]}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main-session; DedeUserID=1001")
        let interactionCookieHeader = "SESSDATA=interaction-session; DedeUserID=2002"
        let comments = try await api.fetchComments(oid: "456", type: 11, cookieHeader: interactionCookieHeader)
        let replies = try await api.fetchCommentReplies(
            oid: "456", type: 11, root: 987, cookieHeader: interactionCookieHeader)
        let dialog = try await api.fetchCommentDialog(
            oid: "456", type: 11, root: 987, dialog: 13579, cookieHeader: interactionCookieHeader)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(comments.replies?.map(\.id), [13579])
        XCTAssertEqual(replies.replies?.map(\.id), [13579])
        XCTAssertEqual(dialog.replies?.map(\.id), [13579])
        XCTAssertEqual(recorder.requests.count, 3)
        for request in recorder.requests {
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            XCTAssertEqual(
                cookieValues(in: request.value(forHTTPHeaderField: "Cookie")),
                ["SESSDATA": "interaction-session", "DedeUserID": "2002"])
        }
    }
    @MainActor func testCommentViewerChangesForGuestAndSeparateAccountSelections() throws {
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001")
        _ = try api.sessionStore.saveAdditionalAccount([
            Self.makeCookie(name: "DedeUserID", value: "2002"),
            Self.makeCookie(name: "SESSDATA", value: "other"),
        ])
        let original = BiliCommentFirstPageCache.Viewer.current(for: api)
        api.libraryStore.setGuestModeEnabled(true)
        XCTAssertNotEqual(original, .current(for: api))
        api.libraryStore.setGuestModeEnabled(false)
        XCTAssertEqual(original, .current(for: api))
        try api.sessionStore.selectInteractionAccount(mid: 2002)
        let interaction = BiliCommentFirstPageCache.Viewer.current(for: api)
        XCTAssertNotEqual(original, interaction)
        XCTAssertEqual(interaction.interactionMID, 2002)
        XCTAssertEqual(interaction.playbackMID, 1001)
        try api.sessionStore.selectPlaybackAccount(mid: 2002)
        XCTAssertNotEqual(interaction, .current(for: api))
    }

    @MainActor func testCommentReadsUseSelectedInteractionAccountByDefault() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "interaction account comment reads captured")
        requestExpectation.expectedFulfillmentCount = 3
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"replies":[{"rpid":13579,"like":10,"action":1,"like_state":0}],"top_replies":[]}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main-session; bili_jct=main-csrf; DedeUserID=1001",
            configure: { sessionStore, libraryStore in
                _ = try sessionStore.saveAdditionalAccount([
                    Self.makeCookie(name: "buvid3", value: "interaction-device"),
                    Self.makeCookie(name: "DedeUserID", value: "2002"),
                    Self.makeCookie(name: "SESSDATA", value: "interaction-session"),
                    Self.makeCookie(name: "bili_jct", value: "interaction-csrf"),
                ])
                try sessionStore.selectInteractionAccount(mid: 2002)
                libraryStore.setMultiAccountExperimentEnabled(true)
            })
        async let comments = api.fetchComments(oid: "456", type: 11)
        async let replies = api.fetchCommentReplies(oid: "456", type: 11, root: 987)
        async let dialog = api.fetchCommentDialog(oid: "456", type: 11, root: 987, dialog: 13579)
        let pages = try await (comments, replies, dialog)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(pages.0.replies?.first?.like, 10)
        XCTAssertEqual(pages.0.replies?.first?.likeState, 1)
        XCTAssertEqual(recorder.requests.count, 3)
        for request in recorder.requests {
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            let cookies = cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertEqual(cookies["DedeUserID"], "2002")
            XCTAssertEqual(cookies["SESSDATA"], "interaction-session")
        }
    }
    @MainActor func testCommentDialogPropagatesAPIError() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body: """
                    {"code":-404,"message":"评论不存在","data":null}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value")
        do {
            // Pin this error-propagation contract to the HTTP cursor endpoint.
            _ = try await api.fetchCommentDialog(
                oid: "999", type: 1, root: 1000, dialog: 1001, cookieHeader: "SESSDATA=session-value")
            XCTFail("Expected the API error to be propagated")
        } catch let error as BiliAPIError {
            guard case .api(let code, let message) = error else { return XCTFail("Unexpected API error: \(error)") }
            XCTAssertEqual(code, -404)
            XCTAssertEqual(message, "评论不存在")
        }
        XCTAssertEqual(recorder.requests.count, 1)
        XCTAssertEqual(recorder.request?.url?.path, "/x/v2/reply/dialog/cursor")
    }
    @MainActor func testDynamicFeedBuildsFirstPageAndOffsetPaginationRequests() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "dynamic feed requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            guard request.url?.path == "/x/polymer/web-dynamic/v1/feed/all" else { throw URLError(.badServerResponse) }
            requestExpectation.fulfill()
            let offset = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first(where: {
                $0.name == "offset"
            })?.value
            let responseOffset = offset == nil ? "next-offset" : "final-offset"
            let hasMore = offset == nil ? "true" : "false"
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"items":[],"has_more":\(hasMore),"offset":"\(responseOffset)"}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let firstPage = try await api.fetchDynamicFeed()
        let nextPage = try await api.fetchDynamicFeed(offset: "next-offset")
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(firstPage.offset, "next-offset")
        XCTAssertEqual(nextPage.offset, "final-offset")
        let requests = recorder.requests
        XCTAssertEqual(requests.count, 2)
        for request in requests {
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.path, "/x/polymer/web-dynamic/v1/feed/all")
            let cookies = cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertEqual(cookies["SESSDATA"], "session-value")
            XCTAssertEqual(cookies["DedeUserID"], "1001")
        }
        let firstRequest = try XCTUnwrap(
            requests.first(where: {
                guard let components = URLComponents(url: $0.url!, resolvingAgainstBaseURL: false) else { return false }
                return Self.queryValues(in: components)["offset"] == nil
            }))
        let firstQuery = try XCTUnwrap(URLComponents(url: firstRequest.url!, resolvingAgainstBaseURL: false))
        XCTAssertEqual(
            Self.queryValues(in: firstQuery),
            [
                "features":
                    "itemOpusStyle,listOnlyfans,opusBigCover,onlyfansVote,decorationCard,onlyfansAssetsV2,forwardListHidden,ugcDelete",
                "platform": "web", "type": "all", "web_location": "333.1365",
            ])
        let secondRequest = try XCTUnwrap(
            requests.first(where: {
                guard let components = URLComponents(url: $0.url!, resolvingAgainstBaseURL: false) else { return false }
                return Self.queryValues(in: components)["offset"] == "next-offset"
            }))
        let secondQuery = try XCTUnwrap(URLComponents(url: secondRequest.url!, resolvingAgainstBaseURL: false))
        XCTAssertEqual(Self.queryValues(in: secondQuery)["offset"], "next-offset")
    }
    @MainActor func testExplicitDynamicRefreshReturnsNetworkPageDespiteCachedResponses() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let identity = try XCTUnwrap(DynamicFeedDiskSnapshotStore.accountIdentity(for: 900124))
        await DynamicFeedDiskSnapshotStore.shared.store(
            Data(#"{"code":0,"data":{"items":[],"offset":"old-disk","has_more":false}}"#.utf8), for: identity)
        defer { RequestContractURLProtocol.reset() }
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            let offset = request.cachePolicy == .reloadIgnoringLocalCacheData ? "new-network" : "old-memory"
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"items":[],"offset":"\(offset)","has_more":false}}
                    """)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=refresh-session; DedeUserID=900124")
        let cachedVideoPage = try await api.fetchDynamicFeed(kind: .video)
        XCTAssertEqual(cachedVideoPage.offset, "old-memory")
        let refreshedVideoPage = try await api.fetchDynamicFeed(kind: .video, bypassCache: true)
        let refreshedAllPage = try await api.fetchDynamicFeed(bypassCache: true)
        XCTAssertEqual(refreshedVideoPage.offset, "new-network")
        XCTAssertEqual(refreshedAllPage.offset, "new-network")
        XCTAssertEqual(recorder.requests.count, 3)
        await DynamicFeedDiskSnapshotStore.shared.removeData(for: identity)
    }
    @MainActor func testVideoDynamicFeedUsesVideoTypeForInitialAndPaginationWithoutAllSnapshot() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let snapshotIdentity = try XCTUnwrap(DynamicFeedDiskSnapshotStore.accountIdentity(for: 900123))
        await DynamicFeedDiskSnapshotStore.shared.store(
            Data(#"{"code":0,"data":{"items":[],"offset":"all-cache","has_more":true}}"#.utf8), for: snapshotIdentity)
        defer { RequestContractURLProtocol.reset() }
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request, body: #"{"code":0,"data":{"items":[],"offset":"video-next","has_more":false}}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=video-session; DedeUserID=900123")
        let first = try await api.fetchDynamicFeed(kind: .video)
        _ = try await api.fetchDynamicFeed(offset: "video-next", kind: .video)
        XCTAssertEqual(first.offset, "video-next")
        XCTAssertEqual(recorder.requests.count, 2)
        for request in recorder.requests {
            XCTAssertEqual(request.url?.path, "/x/polymer/web-dynamic/v1/feed/all")
            let query = Self.queryValues(
                in: try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)))
            XCTAssertEqual(query["type"], "video")
            XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["DedeUserID"], "900123")
        }
        let next = try XCTUnwrap(recorder.requests.last?.url)
        XCTAssertEqual(
            Self.queryValues(in: try XCTUnwrap(URLComponents(url: next, resolvingAgainstBaseURL: false)))["offset"],
            "video-next")
        let retained = await DynamicFeedDiskSnapshotStore.shared.freshData(for: snapshotIdentity)
        XCTAssertTrue(String(data: try XCTUnwrap(retained), encoding: .utf8)?.contains("all-cache") == true)
        await DynamicFeedDiskSnapshotStore.shared.removeData(for: snapshotIdentity)
    }
    @MainActor func testVideoDynamicFeedPaginationKeepsCursorOnRefreshFailure() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        var sessionStore: SessionStore!
        var libraryStore: LibraryStore!
        let recorder = RequestContractRecorder()
        let api = try makeAPI(
            cookieHeader: "SESSDATA=video-session; DedeUserID=900123",
            configure: { session, store in
                sessionStore = session
                libraryStore = store
            })
        let model = DynamicViewModel(api: api, libraryStore: libraryStore, sessionStore: sessionStore, feedKind: .video)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"items":[{"id_str":"retry-video","type":"DYNAMIC_TYPE_AV","modules":{"module_dynamic":{"major":{"archive":{"bvid":"BVRetryVideo","title":"投稿"}}}}}],"offset":"retry-cursor","has_more":true}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        await model.loadInitial()
        XCTAssertTrue(model.hasMoreItems)
        XCTAssertEqual(model.items.map(\.id), ["retry-video"])
        await BiliAPIResponseMemoryCache.shared.clear()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            throw URLError(.timedOut)
        }
        await model.refresh()
        XCTAssertFalse(model.state.isLoading)
        XCTAssertTrue(model.hasMoreItems)
        XCTAssertEqual(model.items.map(\.id), ["retry-video"])
        let requestCountBeforeLoadMore = recorder.requests.count
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"items":[],"has_more":false}}"#)
        }
        await model.loadMore()
        XCTAssertEqual(recorder.requests.count, requestCountBeforeLoadMore + 1)
        let request = try XCTUnwrap(recorder.requests.last)
        XCTAssertEqual(
            Self.queryValues(in: try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)))[
                "offset"], "retry-cursor")
        XCTAssertEqual(model.state, .loaded)
        XCTAssertFalse(model.hasMoreItems)
    }
    @MainActor func testVideoDynamicFeedUsesSelectedDynamicAccount() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"items":[],"has_more":false}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main-session; DedeUserID=1001",
            configure: { session, _ in
                _ = try session.saveAdditionalAccount([
                    Self.makeCookie(name: "DedeUserID", value: "2002"),
                    Self.makeCookie(name: "SESSDATA", value: "dynamic-session"),
                ])
                try session.selectDynamicFeedAccount(mid: 2002)
            })
        _ = try await api.fetchDynamicFeed(kind: .video)
        let request = try XCTUnwrap(recorder.request)
        let cookies = cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(cookies["DedeUserID"], "2002")
        XCTAssertEqual(cookies["SESSDATA"], "dynamic-session")
    }
    @MainActor func testExperimentalDynamicCategoryRequestsAndUPHostAreIndependent() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"items":[],"has_more":false}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=category-session; DedeUserID=1001")
        for kind in [DynamicFeedKind.pgc, .article] {
            _ = try await api.fetchDynamicFeed(offset: "category-next", kind: kind)
            let query = Self.queryValues(for: try XCTUnwrap(recorder.request))
            XCTAssertEqual(query["type"], kind.rawValue)
            XCTAssertNil(query["host_mid"])
            XCTAssertEqual(query["offset"], "category-next")
        }
        _ = try await api.fetchDynamicFeed(offset: "up-next", kind: .up, hostMID: 12345)
        let query = Self.queryValues(for: try XCTUnwrap(recorder.request))
        XCTAssertEqual(query["host_mid"], "12345")
        XCTAssertNil(query["type"])
        XCTAssertEqual(query["offset"], "up-next")
        XCTAssertEqual(recorder.requests.count, 3)
        do {
            _ = try await api.fetchDynamicFeed(kind: .up)
            XCTFail("A missing UP must not issue an unfiltered feed request")
        } catch let error as BiliAPIError {
            guard case .api = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertEqual(recorder.requests.count, 3)
    }
    @MainActor func testUPSelectorUsesSelectedDynamicAccountAndDeduplicatesFollowingsPages() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            let query = Self.queryValues(for: request)
            let list =
                query["pn"] == "1"
                ? #"[{"mid":101,"name":"UP甲","face":"https://i0.hdslb.com/101.jpg"}]"#
                : #"[{"mid":101,"name":"UP甲"},{"mid":102,"name":"UP乙"}]"#
            return Self.response(for: request, body: "{\"code\":0,\"data\":{\"list\":\(list),\"total\":51}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main-session; DedeUserID=1001",
            configure: { session, _ in
                _ = try session.saveAdditionalAccount([
                    Self.makeCookie(name: "DedeUserID", value: "2002"),
                    Self.makeCookie(name: "SESSDATA", value: "dynamic-session"),
                ])
                try session.selectDynamicFeedAccount(mid: 2002)
            })
        let model = DynamicUPSelectionModel(api: api, recentOwners: [VideoOwner(mid: 101, name: "UP甲", face: nil)])
        await model.loadInitial()
        XCTAssertTrue(model.hasMore)
        await model.loadMore()
        XCTAssertEqual(Set(model.owners.map(\.mid)), [101, 102, 2002])
        XCTAssertEqual(model.owners.count, 3)
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(recorder.requests.count, 2)
        for request in recorder.requests {
            XCTAssertEqual(request.url?.path, "/x/relation/followings")
            XCTAssertEqual(Self.queryValues(for: request)["vmid"], "2002")
            XCTAssertEqual(Self.queryValues(for: request)["ps"], "50")
            XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "dynamic-session")
        }
        XCTAssertEqual(Self.queryValues(for: try XCTUnwrap(recorder.request))["pn"], "2")
    }
    @MainActor func testUPSelectorSearchFindsUnloadedFollowingsUsingDynamicAccountAndKeepsBrowsePages() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            let query = Self.queryValues(for: request)
            let searching = request.url?.path == "/x/relation/followings/search"
            let list =
                searching
                ? (query["pn"] == "1"
                    ? #"[{"mid":901,"uname":"未加载的UP"}]"#
                    : #"[{"mid":901,"uname":"未加载的UP"},{"mid":902,"uname":"另一个UP"}]"#)
                : #"[{"mid":101,"name":"浏览列表UP"}]"#
            return Self.response(for: request, body: "{\"code\":0,\"data\":{\"list\":\(list),\"total\":51}}")
        }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main-session; DedeUserID=1001",
            configure: { session, _ in
                _ = try session.saveAdditionalAccount([
                    Self.makeCookie(name: "DedeUserID", value: "2002"),
                    Self.makeCookie(name: "SESSDATA", value: "dynamic-session"),
                ])
                try session.selectDynamicFeedAccount(mid: 2002)
            })
        await api.clearWBIKeysForDynamicFeed()
        let model = DynamicUPSelectionModel(api: api, recentOwners: [])
        await model.loadInitial()
        let browseOwners = model.owners
        model.updateSearchQuery("  未加载  ")
        await model.loadSearch()
        XCTAssertEqual(model.searchQuery, "未加载")
        XCTAssertEqual(model.searchOwners.map(\.mid), [901])
        XCTAssertTrue(model.searchHasMore)
        await model.loadSearch()
        XCTAssertEqual(model.searchOwners.map(\.mid), [901, 902])
        XCTAssertFalse(model.searchHasMore)
        XCTAssertEqual(model.owners, browseOwners)
        let searches = recorder.requests.filter { $0.url?.path == "/x/relation/followings/search" }
        XCTAssertEqual(searches.count, 2)
        for request in searches {
            let query = Self.queryValues(for: request)
            XCTAssertEqual(query["name"], "未加载")
            XCTAssertEqual(query["vmid"], "2002")
            XCTAssertEqual(query["ps"], "50")
            XCTAssertNotNil(query["w_rid"])
            XCTAssertNotNil(query["wts"])
            XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "dynamic-session")
        }
        model.updateSearchQuery("")
        XCTAssertTrue(model.searchOwners.isEmpty)
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(model.owners, browseOwners)
        await model.loadMore()
        XCTAssertEqual(
            Self.queryValues(for: try XCTUnwrap(recorder.request))["pn"], "2",
            "Search pagination must not advance browsing")
    }
    @MainActor func testUPSelectorSearchFailureRetriesSamePageAndNewKeywordResetsResults() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            let query = Self.queryValues(for: request)
            let attempts = recorder.requests.filter {
                $0.url?.path == "/x/relation/followings/search" && Self.queryValues(for: $0)["name"] == "甲"
            }.count
            if query["name"] == "甲", query["pn"] == "2", attempts == 2 {
                return Self.response(for: request, body: #"{"code":-500,"message":"retry search"}"#)
            }
            let mid = query["name"] == "乙" ? 903 : (query["pn"] == "1" ? 901 : 902)
            let total = query["name"] == "乙" ? 1 : 51
            return Self.response(
                for: request,
                body: "{\"code\":0,\"data\":{\"list\":[{\"mid\":\(mid),\"uname\":\"UP\"}],\"total\":\(total)}}")
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001")
        await api.clearWBIKeysForDynamicFeed()
        let model = DynamicUPSelectionModel(api: api, recentOwners: [])
        model.updateSearchQuery("甲")
        await model.loadSearch()
        await model.loadSearch()
        XCTAssertNotNil(model.searchErrorMessage)
        XCTAssertEqual(model.searchOwners.map(\.mid), [901])
        XCTAssertTrue(model.searchHasMore)
        await model.loadSearch()
        XCTAssertNil(model.searchErrorMessage)
        XCTAssertEqual(model.searchOwners.map(\.mid), [901, 902])
        let pages = recorder.requests.filter { $0.url?.path == "/x/relation/followings/search" }.map {
            Self.queryValues(for: $0)["pn"]
        }
        XCTAssertEqual(pages, ["1", "2", "2"])
        model.updateSearchQuery("乙")
        XCTAssertTrue(model.searchOwners.isEmpty)
        await model.loadSearch()
        XCTAssertEqual(model.searchOwners.map(\.mid), [903])
        XCTAssertEqual(Self.queryValues(for: try XCTUnwrap(recorder.request))["pn"], "1")
    }
    @MainActor func testUPSelectorIgnoresSearchResponseAfterQueryIsCleared() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let started = expectation(description: "Search started")
        let gate = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            started.fulfill()
            _ = gate.wait(timeout: .now() + 5)
            return Self.response(
                for: request, body: #"{"code":0,"data":{"list":[{"mid":901,"uname":"迟到的UP"}],"total":1}}"#)
        }
        defer { gate.signal() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001")
        await api.clearWBIKeysForDynamicFeed()
        let model = DynamicUPSelectionModel(api: api, recentOwners: [])
        model.updateSearchQuery("旧搜索")
        let task = Task { await model.loadSearch() }
        await fulfillment(of: [started], timeout: 5)
        model.updateSearchQuery("")
        gate.signal()
        await task.value
        XCTAssertTrue(model.searchQuery.isEmpty)
        XCTAssertTrue(model.searchOwners.isEmpty)
        XCTAssertFalse(model.isSearching)
        XCTAssertNil(model.searchErrorMessage)
    }
    @MainActor func testDynamicFeedBoundsEmptyPageContinuationAndStopsCrossBatchCursorCycles() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            let offset = Self.queryValues(for: request)["offset"]
            let next: String
            switch offset {
            case nil: next = "one"
            case "one": next = "two"
            case "two": next = "three"
            default: next = "one"
            }
            let items =
                offset == "three"
                ? #"[{"id_str":"article","type":"DYNAMIC_TYPE_ARTICLE","modules":{"module_dynamic":{"major":{"article":{"id":101,"title":"有效专栏"}}}}}]"#
                : "[]"
            return Self.response(
                for: request,
                body: "{\"code\":0,\"data\":{\"items\":\(items),\"offset\":\"\(next)\",\"has_more\":true}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=bounded-session; DedeUserID=1001")
        let model = DynamicViewModel(
            api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore, feedKind: .article)
        await model.loadInitial()
        XCTAssertEqual(recorder.requests.count, 3, "A single load must stop after three filtered empty pages")
        XCTAssertEqual(model.state, .loaded)
        XCTAssertTrue(model.hasMoreItems, "The user can explicitly continue after the bounded batch")
        await model.loadMore()
        XCTAssertEqual(model.items.map(\.id), ["article"])
        XCTAssertFalse(model.hasMoreItems, "A cursor cycle across batches must terminate pagination")
        await model.loadMore()
        XCTAssertEqual(recorder.requests.count, 4)
    }
    @MainActor func testDynamicContinuationFailureRetainsItemsAndRetryCursor() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        let retained =
            #"[{"id_str":"retained","type":"DYNAMIC_TYPE_ARTICLE","modules":{"module_dynamic":{"major":{"article":{"id":101,"title":"已有专栏"}}}}}]"#
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body: "{\"code\":0,\"data\":{\"items\":\(retained),\"offset\":\"retry-start\",\"has_more\":true}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=retry-session; DedeUserID=1001")
        let model = DynamicViewModel(
            api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore, feedKind: .article)
        await model.loadInitial()
        await BiliAPIResponseMemoryCache.shared.clear()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if Self.queryValues(for: request)["offset"] == "retry-start" {
                return Self.response(
                    for: request,
                    body:
                        "{\"code\":0,\"data\":{\"items\":\(retained),\"offset\":\"failing-continuation\",\"has_more\":true}}"
                )
            }
            throw URLError(.timedOut)
        }
        await model.loadMore()
        XCTAssertEqual(model.items.map(\.id), ["retained"])
        XCTAssertTrue(model.hasMoreItems)
        guard case .failed = model.state else { return XCTFail("Continuation error must remain retryable") }
        await BiliAPIResponseMemoryCache.shared.clear()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"items":[{"id_str":"new","type":"DYNAMIC_TYPE_ARTICLE","modules":{"module_dynamic":{"major":{"article":{"id":102,"title":"新专栏"}}}}}],"has_more":false}}"#
            )
        }
        await model.loadMore()
        XCTAssertEqual(Self.queryValues(for: try XCTUnwrap(recorder.request))["offset"], "retry-start")
        XCTAssertEqual(model.items.map(\.id), ["retained", "new"])
        XCTAssertEqual(model.state, .loaded)
        XCTAssertFalse(model.hasMoreItems)
    }
    @MainActor func testDynamicPortalBuildsRequestAndDecodes() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "dynamic portal request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        _ = try await api.fetchDynamicPortal()
        await fulfillment(of: [requestExpectation], timeout: 2)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/polymer/web-dynamic/v1/portal")
        let components = try XCTUnwrap(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
        XCTAssertEqual(Self.queryValues(in: components), ["up_list_more": "1", "web_location": "333.1365"])
        XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "session-value")
    }
    @MainActor func testAccountHistoryBuildsFirstPageAndCursorPaginationRequests() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "account history requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            let query = Self.queryValues(for: request)
            if query["max"] == "0" {
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"list":[{"bvid":"BVfirst","aid":101,"title":"第一条","view_at":1700000000}]}}
                        """)
            }
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"list":[{"bvid":"BVsecond","aid":100,"title":"第二条","view_at":1699999000}]}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let entries = try await api.fetchAccountHistory(page: 2, pageSize: 1)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(entries.map(\.bvid), ["BVsecond"])
        XCTAssertEqual(recorder.requests.count, 2)
        let firstQuery = try XCTUnwrap(
            URLComponents(url: try XCTUnwrap(recorder.requests[0].url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(Self.queryValues(in: firstQuery), ["type": "archive", "ps": "1", "max": "0", "view_at": "0"])
        let secondQuery = try XCTUnwrap(
            URLComponents(url: try XCTUnwrap(recorder.requests[1].url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(
            Self.queryValues(in: secondQuery), ["type": "archive", "ps": "1", "max": "101", "view_at": "1700000000"])
        XCTAssertEqual(
            cookieValues(in: recorder.requests[0].value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "session-value")
    }
    @MainActor func testAccountFavoritesBuildFolderListAndDeduplicateAcrossFolders() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "account favorite requests captured")
        requestExpectation.expectedFulfillmentCount = 3
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            switch request.url?.path {
            case "/x/v3/fav/folder/created/list-all":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"list":[{"id":7},{"id":8}]}}
                        """)
            case "/x/v3/fav/resource/list":
                let folderID = Self.queryValues(for: request)["media_id"]
                let body =
                    folderID == "7"
                    ? """
                    {"code":0,"data":{"medias":[{"bvid":"BVone","aid":1},{"bvid":"BVtwo","aid":2}]}}
                    """
                    : """
                    {"code":0,"data":{"medias":[{"bvid":"BVtwo","aid":2},{"bvid":"BVthree","aid":3}]}}
                    """
                return Self.response(for: request, body: body)
            default: throw URLError(.badServerResponse)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let entries = try await api.fetchAccountFavorites(page: 2, pageSize: 3)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(entries.map(\.bvid), ["BVone", "BVtwo", "BVthree"])
        XCTAssertEqual(recorder.requests.count, 3)
        let folderQuery = try XCTUnwrap(
            URLComponents(url: try XCTUnwrap(recorder.requests[0].url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(Self.queryValues(in: folderQuery), ["up_mid": "1001", "type": "2"])
        let firstFolderQuery = try XCTUnwrap(
            URLComponents(url: try XCTUnwrap(recorder.requests[1].url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(
            Self.queryValues(in: firstFolderQuery),
            [
                "media_id": "7", "pn": "2", "ps": "3", "keyword": "", "order": "mtime", "type": "0", "tid": "0",
                "platform": "web",
            ])
        let favoriteCookieValues = cookieValues(in: recorder.requests[1].value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(favoriteCookieValues["SESSDATA"], "session-value")
        XCTAssertEqual(favoriteCookieValues["DedeUserID"], "1001")
    }
    @MainActor func testAccountFavoritesReturnsSuccessfulEntriesWhenAnotherFolderFails() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "partial favorite requests captured")
        requestExpectation.expectedFulfillmentCount = 3
        RequestContractURLProtocol.install { request in
            requestExpectation.fulfill()
            switch request.url?.path {
            case "/x/v3/fav/folder/created/list-all":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"list":[{"id":7},{"id":8}]}}
                        """)
            case "/x/v3/fav/resource/list":
                let folderID = Self.queryValues(for: request)["media_id"]
                if folderID == "7" {
                    return Self.response(for: request, body: "{\"code\":-500,\"message\":\"临时失败\",\"data\":null}")
                }
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"medias":[{"bvid":"BVsuccess","aid":3}]}}
                        """)
            default: throw URLError(.badServerResponse)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let entries = try await api.fetchAccountFavorites(pageSize: 20)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(entries.map(\.bvid), ["BVsuccess"])
    }
    @MainActor func testFavoriteFolderPagePropagatesAPIErrorAndBuildsRequest() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "favorite folder error captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":-404,"message":"收藏夹不存在","data":null}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        do {
            _ = try await api.fetchFavoriteFolderVideoPage(folderID: 12, page: 3, pageSize: 15)
            XCTFail("Expected the favorite folder API error to be propagated")
        } catch let error as BiliAPIError {
            guard case .api(let code, let message) = error else { return XCTFail("Unexpected API error: \(error)") }
            XCTAssertEqual(code, -404)
            XCTAssertEqual(message, "收藏夹不存在")
        }
        await fulfillment(of: [requestExpectation], timeout: 2)
        let request = try XCTUnwrap(recorder.request)
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(Self.queryValues(in: components)["media_id"], "12")
        XCTAssertEqual(Self.queryValues(in: components)["pn"], "3")
        XCTAssertEqual(Self.queryValues(in: components)["ps"], "15")
    }
    @MainActor func testAccountHistoryRequiresAuthenticatedHistoryAccount() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            throw URLError(.badServerResponse)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        do {
            _ = try await api.fetchAccountHistoryPage(pageSize: 20)
            XCTFail("Expected account history authentication to be required")
        } catch let error as BiliAPIError {
            guard case .missingSESSDATA = error else { return XCTFail("Unexpected API error: \(error)") }
        }
        XCTAssertTrue(recorder.requests.isEmpty)
    }
    @MainActor func testDeleteHistoryItemPostsKIDAndCSRFWithHistoryReferer() async throws {
        let requestExpectation = expectation(description: "history delete request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: #"{"code":0,"data":null}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001; bili_jct=csrf-value")
        let context = try await api.libraryManagementContext(purpose: .historyRead)
        try await api.deleteHistoryItem(kid: "pgc_48729", context: context)
        await fulfillment(of: [requestExpectation], timeout: 2)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/x/v2/history/delete")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com/account/history")
        XCTAssertEqual(formValues(in: request), ["csrf": "csrf-value", "kid": "pgc_48729"])
    }
    @MainActor func testUploaderDynamicFeedBuildsSignedRequestWithAuthenticatedCookie() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "uploader dynamic requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                requestExpectation.fulfill()
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/abcdef.png","sub_url":"https://i0.hdslb.com/bfs/wbi/ghijkl.png"}}}
                        """)
            }
            guard request.url?.path == "/x/polymer/web-dynamic/v1/feed/space" else {
                throw URLError(.badServerResponse)
            }
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"items":[],"has_more":false,"offset":"space-offset"}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let cookieHeader = "SESSDATA=session-value; DedeUserID=1001"
        let api = try makeAPI(cookieHeader: cookieHeader)
        _ = try await api.refreshPlaybackSigningKeys()
        let page = try await api.fetchUploaderDynamicFeed(mid: 2002, offset: "space-cursor")
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(page.offset, "space-offset")
        let requests = recorder.requests
        XCTAssertEqual(requests.count, 2)
        let uploaderRequest = try XCTUnwrap(requests.last)
        XCTAssertEqual(uploaderRequest.url?.path, "/x/polymer/web-dynamic/v1/feed/space")
        let components = try XCTUnwrap(URLComponents(url: uploaderRequest.url!, resolvingAgainstBaseURL: false))
        let query = Self.queryValues(in: components)
        XCTAssertEqual(query["host_mid"], "2002")
        XCTAssertEqual(query["offset"], "space-cursor")
        XCTAssertEqual(query["platform"], "web")
        XCTAssertEqual(query["web_location"], "333.1387")
        XCTAssertNotNil(query["w_rid"])
        XCTAssertNotNil(query["wts"])
        XCTAssertEqual(uploaderRequest.value(forHTTPHeaderField: "Referer"), "https://space.bilibili.com/2002/dynamic")
        XCTAssertEqual(uploaderRequest.value(forHTTPHeaderField: "Origin"), "https://space.bilibili.com")
        XCTAssertEqual(
            uploaderRequest.value(forHTTPHeaderField: "User-Agent"),
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.2 Safari/605.1.15"
        )
        let uploaderCookies = cookieValues(in: uploaderRequest.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(uploaderCookies["SESSDATA"], "session-value")
        XCTAssertEqual(uploaderCookies["DedeUserID"], "1001")
    }
    @MainActor func testDynamicFeedPropagatesAPIError() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "dynamic feed error captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":-352,"message":"风控校验失败","data":null}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        do {
            _ = try await api.fetchDynamicFeed(offset: "error-offset")
            XCTFail("Expected the dynamic feed API error to be propagated")
        } catch let error as BiliAPIError {
            guard case .api(let code, let message) = error else { return XCTFail("Unexpected API error: \(error)") }
            XCTAssertEqual(code, -352)
            XCTAssertEqual(message, "风控校验失败")
        }
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.request?.url?.path, "/x/polymer/web-dynamic/v1/feed/all")
    }
    @MainActor func testVideoInteractionStateBuildsRelationRequestAndDecodes() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "video relation request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"like":1,"coin":2,"favorite":1,"attention":1}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let state = try await api.fetchVideoInteractionState(aid: 123, bvid: "BV1test")
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertTrue(state.isLiked)
        XCTAssertEqual(state.coinCount, 2)
        XCTAssertTrue(state.isFavorited)
        XCTAssertFalse(state.isFollowing)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/web-interface/archive/relation")
        let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(Self.queryValues(in: components), ["aid": "123", "bvid": "BV1test"])
    }
    @MainActor func testVideoLikeBuildsCSRFFormAndRetriesIdempotently() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "like requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        let attempts = RequestContractCounter()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            let currentAttempt = attempts.increment()
            if currentAttempt == 1 { throw URLError(.timedOut) }
            return Self.response(for: request, body: "{\"code\":0,\"data\":{}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let cookieHeader = "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001"
        let api = try makeAPI(cookieHeader: cookieHeader)
        try await api.toggleVideoLike(aid: 456, liked: true)
        await fulfillment(of: [requestExpectation], timeout: 3)
        XCTAssertEqual(recorder.requests.count, 2)
        for request in recorder.requests {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/x/web-interface/archive/like")
            XCTAssertEqual(
                formValues(in: request),
                [
                    "aid": "456", "like": "1", "csrf": "csrf-value", "cross_domain": "true", "source": "web_normal",
                    "ga": "1",
                ])
            XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "session-value")
            XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["bili_jct"], "csrf-value")
        }
    }
    @MainActor func testDynamicLikeBuildsInteractionAccountJSONRequest() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "dynamic like requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: "{\"code\":0,\"data\":{}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let cookieHeader = "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001"
        let api = try makeAPI(cookieHeader: cookieHeader)
        try await api.setDynamicLike(dynamicID: "123456789", liked: true)
        try await api.setDynamicLike(dynamicID: "123456789", liked: false)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.requests.count, 2)
        for (request, expectedUp) in zip(recorder.requests, [1, 2]) {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/x/dynamic/feed/dyn/thumb")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://t.bilibili.com/123456789")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json; charset=utf-8")
            XCTAssertEqual(Self.queryValues(for: request), ["csrf": "csrf-value"])
            let body = try XCTUnwrap(requestBodyData(from: request))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["dyn_id_str"] as? String, "123456789")
            XCTAssertEqual(json["up"] as? Int, expectedUp)
            XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "session-value")
        }
    }
    @MainActor func testCommentLikeBuildsInteractionAccountCSRFForm() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "comment like requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: "{\"code\":0,\"data\":{}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let cookieHeader = "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001"
        let api = try makeAPI(cookieHeader: cookieHeader)
        let referer = "https://t.bilibili.com/123456789"
        try await api.setCommentLike(oid: " 987654321 ", type: 17, rpid: 24680, liked: true, referer: referer)
        try await api.setCommentLike(oid: "987654321", type: 17, rpid: 24680, liked: false, referer: referer)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.requests.count, 2)
        for (request, expectedAction) in zip(recorder.requests, ["1", "0"]) {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/x/v2/reply/action")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), referer)
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded; charset=UTF-8")
            XCTAssertEqual(
                formValues(in: request),
                ["oid": "987654321", "type": "17", "rpid": "24680", "action": expectedAction, "csrf": "csrf-value"])
            XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "session-value")
        }
    }
    @MainActor func testDynamicCommentAddBuildsTopLevelAndReplyForms() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "dynamic comment requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: "{\"code\":0,\"data\":{}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        try await api.addDynamicComment(oid: " 987654321 ", type: 17, message: " 顶级评论 ")
        try await api.addDynamicComment(oid: "987654321", type: 17, message: " 回复内容 ", root: 101, parent: 202)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.requests.count, 2)
        for request in recorder.requests {
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/x/v2/reply/add")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://t.bilibili.com/")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://t.bilibili.com")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), BiliAPIClient.webUserAgent)
            XCTAssertNil(request.value(forHTTPHeaderField: "env"))
            XCTAssertNil(request.value(forHTTPHeaderField: "app-key"))
            XCTAssertNil(request.value(forHTTPHeaderField: "x-bili-aurora-zone"))
            XCTAssertNil(request.value(forHTTPHeaderField: "x-bili-mid"))
            XCTAssertNil(request.value(forHTTPHeaderField: "x-bili-aurora-eid"))
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded; charset=UTF-8")
        }
        XCTAssertEqual(
            formValues(in: recorder.requests[0]),
            ["oid": "987654321", "type": "17", "message": "顶级评论", "plat": "1", "csrf": "csrf-value"])
        XCTAssertEqual(
            formValues(in: recorder.requests[1]),
            [
                "oid": "987654321", "type": "17", "message": "回复内容", "plat": "1", "csrf": "csrf-value", "root": "101",
                "parent": "202",
            ])
    }
    @MainActor func testDynamicCommentAddUsesSceneMatchedRefererOriginAndWebUserAgent() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        let requestExpectation = expectation(description: "scene comment requests captured")
        requestExpectation.expectedFulfillmentCount = 6
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            if request.url?.path == "/x/dynamic/feed/draw/upload_bfs" {
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"image_url":"https://i0.hdslb.com/bfs/new_dyn/a.jpg","image_width":10,"image_height":10}}"#)
            }
            return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        _ = try await api.addDynamicComment(oid: "12345", type: 1, message: "视频默认referer")
        _ = try await api.addDynamicComment(
            oid: "12345", type: 1, message: "视频显式referer",
            referer: "https://www.bilibili.com/video/BV1xx411c7mD/")
        _ = try await api.addDynamicComment(oid: "67890", type: 33, message: "番剧默认referer")
        _ = try await api.addDynamicComment(
            oid: "55555", type: 1, message: "音乐referer",
            referer: "https://music.bilibili.com/h5/music-detail?music_id=MA123")
        _ = try await api.addDynamicComment(oid: "12345", type: 1, message: "空白referer兜底", referer: "   ")
        _ = try await api.uploadDynamicCommentImage(
            Data([0xFF, 0xD8, 0xFF, 0xD9]), referer: "https://music.bilibili.com/h5/music-detail?music_id=MA123")
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.requests.count, 6)
        let expected: [(path: String, referer: String, origin: String)] = [
            ("/x/v2/reply/add", "https://www.bilibili.com/video/av12345/", "https://www.bilibili.com"),
            ("/x/v2/reply/add", "https://www.bilibili.com/video/BV1xx411c7mD/", "https://www.bilibili.com"),
            ("/x/v2/reply/add", "https://www.bilibili.com/bangumi/play/ep67890", "https://www.bilibili.com"),
            (
                "/x/v2/reply/add", "https://music.bilibili.com/h5/music-detail?music_id=MA123",
                "https://music.bilibili.com"
            ),
            ("/x/v2/reply/add", "https://www.bilibili.com/video/av12345/", "https://www.bilibili.com"),
            (
                "/x/dynamic/feed/draw/upload_bfs", "https://music.bilibili.com/h5/music-detail?music_id=MA123",
                "https://music.bilibili.com"
            ),
        ]
        for (request, item) in zip(recorder.requests, expected) {
            XCTAssertEqual(request.url?.path, item.path)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), item.referer)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), item.origin)
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), BiliAPIClient.webUserAgent)
            if item.path == "/x/v2/reply/add" {
                XCTAssertNil(request.value(forHTTPHeaderField: "env"))
                XCTAssertNil(request.value(forHTTPHeaderField: "app-key"))
                XCTAssertNil(request.value(forHTTPHeaderField: "x-bili-aurora-zone"))
                XCTAssertNil(request.value(forHTTPHeaderField: "x-bili-mid"))
                XCTAssertNil(request.value(forHTTPHeaderField: "x-bili-aurora-eid"))
            }
        }
    }
    @MainActor func testDynamicCommentAddUsesSignedAppChannelWhenAccessKeyIsPresent() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        let requestExpectation = expectation(description: "app comment request captured")
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=209513198",
            accessKey: "app-access-key")
        _ = try await api.addDynamicComment(
            oid: "1706703200", type: 1, message: "App通道评论", root: 11, parent: 22,
            referer: "https://www.bilibili.com/video/BV11T421z7e7/")
        await fulfillment(of: [requestExpectation], timeout: 2)
        let request = try XCTUnwrap(recorder.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.host, "api.bilibili.com")
        XCTAssertEqual(request.url?.path, "/x/v2/reply/add")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded; charset=utf-8")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), BiliAppSigner.Profile.androidHD.userAgent)
        XCTAssertEqual(request.value(forHTTPHeaderField: "env"), "prod")
        XCTAssertEqual(request.value(forHTTPHeaderField: "app-key"), BiliAppSigner.Profile.androidHD.mobiApp)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-bili-aurora-zone"), "sh001")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-bili-mid"), "209513198")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "x-bili-aurora-eid"),
            BiliRiskControlIdentity.auroraEid(for: "209513198"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "bili-http-engine"), "cronet")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "x-bili-trace-id"))
        let buvid = try XCTUnwrap(request.value(forHTTPHeaderField: "buvid"))
        XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(buvid), "unexpected buvid=\(buvid)")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Referer"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Origin"))
        let form = formValues(in: request)
        XCTAssertEqual(form["access_key"], "app-access-key")
        XCTAssertEqual(form["oid"], "1706703200")
        XCTAssertEqual(form["type"], "1")
        XCTAssertEqual(form["message"], "App通道评论")
        XCTAssertEqual(form["plat"], "2")
        XCTAssertEqual(form["root"], "11")
        XCTAssertEqual(form["parent"], "22")
        XCTAssertEqual(form["build"], BiliAppSigner.Profile.androidHD.build)
        XCTAssertEqual(form["mobi_app"], BiliAppSigner.Profile.androidHD.mobiApp)
        XCTAssertEqual(form["platform"], BiliAppSigner.Profile.androidHD.platform)
        XCTAssertEqual(form["channel"], BiliAppSigner.Profile.androidHD.channel)
        XCTAssertEqual(form["c_locale"], "zh_CN")
        XCTAssertEqual(form["s_locale"], "zh_CN")
        XCTAssertEqual(form["statistics"], BiliAppSigner.Profile.androidHD.statistics)
        XCTAssertEqual(form["appkey"], BiliAppSigner.Profile.androidHD.appKey)
        XCTAssertNotNil(form["ts"])
        XCTAssertNotNil(form["sign"])
        XCTAssertNil(form["csrf"])
    }
    @MainActor func testDynamicCommentAddReturnsDecodedReplyForOptimisticInsertion() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "comment add reply payload captured")
        RequestContractURLProtocol.install { request in
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {
                      "code": 0,
                      "data": {
                        "rpid": 90001,
                        "reply": {
                          "rpid": 90001,
                          "root": 0,
                          "parent": 0,
                          "ctime": 1730000000,
                          "like": 0,
                          "rcount": 0,
                          "member": { "mid": "1001", "uname": "测试用户", "avatar": "https://faces.example/a.jpg" },
                          "content": { "message": "新评论" }
                        }
                      }
                    }
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        let inserted = try await api.addDynamicComment(oid: "12345", type: 1, message: "新评论")
        await fulfillment(of: [requestExpectation], timeout: 2)
        let reply = try XCTUnwrap(inserted)
        XCTAssertEqual(reply.rpid, 90001)
        XCTAssertEqual(reply.member?.uname, "测试用户")
        XCTAssertEqual(reply.content?.message, "新评论")
    }
    @MainActor func testAddDynamicCommentIncludesAtMapSyncAndModerationEndpoints() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        let requestExpectation = expectation(description: "comment mutations captured")
        requestExpectation.expectedFulfillmentCount = 5
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        _ = try await api.addDynamicComment(
            oid: "123", type: 1, message: "你好 @张三 ", atNameToMid: ["张三": 888], syncToDynamic: true)
        try await api.setCommentDislike(oid: "123", type: 1, rpid: 500, disliked: true)
        try await api.setCommentPinned(oid: "123", type: 1, rpid: 500, pinned: true)
        try await api.deleteComment(oid: "123", type: 1, rpid: 500)
        try await api.reportComment(
            oid: "123", type: 1, rpid: 500, reasonType: 4, reasonDesc: "恶意引战", addToBlacklist: true)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.requests.count, 5)
        XCTAssertEqual(recorder.requests[0].url?.path, "/x/v2/reply/add")
        let addBody = formValues(in: recorder.requests[0])
        XCTAssertEqual(addBody["sync_to_dynamic"], "1")
        XCTAssertEqual(addBody["csrf"], "csrf-value")
        let atJSON = try XCTUnwrap(addBody["at_name_to_mid"]?.data(using: .utf8))
        let atDict = try JSONDecoder().decode([String: Int].self, from: atJSON)
        XCTAssertEqual(atDict, ["张三": 888])
        XCTAssertEqual(recorder.requests[1].url?.path, "/x/v2/reply/hate")
        XCTAssertEqual(formValues(in: recorder.requests[1])["action"], "1")
        XCTAssertEqual(recorder.requests[2].url?.path, "/x/v2/reply/top")
        XCTAssertEqual(formValues(in: recorder.requests[2])["action"], "1")
        XCTAssertEqual(recorder.requests[3].url?.path, "/x/v2/reply/del")
        XCTAssertEqual(formValues(in: recorder.requests[3])["rpid"], "500")
        XCTAssertEqual(recorder.requests[4].url?.path, "/x/v2/reply/report")
        let reportBody = formValues(in: recorder.requests[4])
        XCTAssertEqual(reportBody["reason"], "4")
        XCTAssertEqual(reportBody["content"], "恶意引战")
        XCTAssertEqual(reportBody["add_blacklist"], "true")
        XCTAssertEqual(reportBody["scene"], "main")
    }
    @MainActor func testTranslateCommentCallsGrpcEndpointAndDecodesResponse() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        var respWriter = BiliProtoWriter()
        respWriter.appendMessage(field: 1) { entry in
            entry.appendVarint(field: 1, value: 9001)
            entry.appendMessage(field: 2) { reply in
                reply.appendMessage(field: 17) { translated in translated.appendString(field: 1, value: "你好世界（已翻译）") }
            }
        }
        let framedPayload = BiliListenerPlaylistCodec.frame(respWriter.data)
        let recorder = RequestContractRecorder()
        let requestExpectation = expectation(description: "translateComment grpc captured")
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["grpc-status": "0", "Content-Type": "application/grpc"])!
            return (response, framedPayload)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key")
        let translated = try await api.translateComment(oid: "12345", type: 1, rpid: 9001)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.requests.first?.url?.path, BiliReplyTranslateCodec.endpointPath)
        XCTAssertEqual(translated.message, "你好世界（已翻译）")
    }
    @MainActor func testFetchCommentEmotePackagesPreservesPackagesLargeTierAndKaomoji() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "comment emote packages captured")
        RequestContractURLProtocol.install { request in
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {
                      "code": 0,
                      "data": {
                        "packages": [
                          {
                            "id": 1,
                            "text": "小黄脸",
                            "url": "//i0.hdslb.com/bfs/emote/pkg1.png",
                            "type": 1,
                            "meta": { "size": 1 },
                            "emote": [
                              { "text": "[doge]", "url": "//i0.hdslb.com/bfs/emote/doge.png", "meta": { "size": 1 } }
                            ]
                          },
                          {
                            "id": 2,
                            "text": "大表情",
                            "url": "//i0.hdslb.com/bfs/emote/pkg2.png",
                            "type": 3,
                            "meta": { "size": 2 },
                            "emote": [
                              { "text": "[大笑]", "url": "//i0.hdslb.com/bfs/emote/big.png", "meta": { "size": 2 } }
                            ]
                          },
                          {
                            "id": 4,
                            "text": "颜文字",
                            "url": "",
                            "type": 4,
                            "emote": [
                              { "text": "(⌒▽⌒)", "url": "" }
                            ]
                          }
                        ]
                      }
                    }
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let packages = try await api.fetchCommentEmotePackages()
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(packages.count, 3)
        XCTAssertEqual(packages[0].title, "小黄脸")
        XCTAssertFalse(packages[0].isLargeEmotePackage)
        XCTAssertFalse(packages[0].isTextEmotePackage)
        XCTAssertEqual(packages[0].emotes.map(\.token), ["[doge]"])
        XCTAssertEqual(packages[1].title, "大表情")
        XCTAssertTrue(packages[1].isLargeEmotePackage)
        XCTAssertEqual(packages[1].emotes.map(\.token), ["[大笑]"])
        XCTAssertEqual(packages[2].title, "颜文字")
        XCTAssertTrue(packages[2].isTextEmotePackage)
        XCTAssertEqual(packages[2].emotes.map(\.token), ["(⌒▽⌒)"])
    }
    @MainActor func testDynamicCommentImageUploadDecodesMixedDimensionTypes() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "dynamic comment image upload captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"image_url":"//i0.hdslb.com/bfs/dynamic/comment.jpg","image_width":"1920","image_height":1080,"img_size":"512.5"}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        let image = try await api.uploadDynamicCommentImage(Data([0xFF, 0xD8, 0xFF]))
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.requests.count, 1)
        XCTAssertEqual(recorder.requests[0].url?.path, "/x/dynamic/feed/draw/upload_bfs")
        XCTAssertEqual(image.imageURL, "https://i0.hdslb.com/bfs/dynamic/comment.jpg")
        XCTAssertEqual(image.width, 1_920)
        XCTAssertEqual(image.height, 1_080)
        XCTAssertEqual(image.size, 512)
    }
    @MainActor func testDynamicCommentAddDoesNotRetryAmbiguousPostFailure() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "dynamic comment failure captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            throw URLError(.timedOut)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        do {
            try await api.addDynamicComment(oid: "987654321", type: 17, message: "不会自动重试")
            XCTFail("Expected the network error to be propagated")
        } catch { XCTAssertEqual((error as? URLError)?.code, .timedOut) }
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(recorder.requests.count, 1)
    }
    @MainActor func testUnlikedCoinRejectedByServerDoesNotLikeRetryOrPretendSuccess() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body: #"{"code":-401,"message":"非法访问","data":{"ga_data":{"decisions":["verify_captcha_level2"]}}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        let seed = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"bvid":"BVtest","aid":789,"title":"测试"}"#.utf8))
        let model = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
        defer { model.stopPlaybackForNavigation() }
        model.interactionState = VideoInteractionState(isLiked: false, coinCount: 0)
        let result = await model.addCoin(count: 1)
        XCTAssertFalse(result)
        XCTAssertFalse(model.interactionState.isLiked)
        XCTAssertEqual(model.interactionState.coinCount, 0)
        XCTAssertEqual(model.interactionMessage, "API -401: B站要求安全验证，请在官方页面验证并确认投币状态")
        XCTAssertEqual(recorder.requests.count, 1)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/web-interface/coin/add")
        XCTAssertEqual(formValues(in: request)["select_like"], "1")
    }
    @MainActor func testCoinOnUnlikedVideoRequestsLikeAndPreservesConfirmedStateAgainstStaleRefresh() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/web-interface/coin/add":
                return Self.response(for: request, body: #"{"code":0,"data":{"like":true}}"#)
            case "/x/web-interface/archive/relation":
                return Self.response(for: request, body: #"{"code":0,"data":{"like":0,"coin":0,"favorite":0}}"#)
            default: return Self.response(for: request, body: #"{"code":-404,"message":"not found"}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        let seed = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"bvid":"BVtest","aid":789,"title":"测试"}"#.utf8))
        let model = VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
        defer { model.stopPlaybackForNavigation() }
        model.interactionState = VideoInteractionState(isLiked: false, coinCount: 0)
        let result = await model.addCoin(count: 1)
        XCTAssertTrue(result)
        XCTAssertTrue(model.interactionState.isLiked)
        XCTAssertEqual(model.interactionState.coinCount, 1)
        let posts = recorder.requests.filter { $0.httpMethod == "POST" }
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(posts.first?.url?.path, "/x/web-interface/coin/add")
        XCTAssertEqual(formValues(in: try XCTUnwrap(posts.first))["select_like"], "1")
        XCTAssertTrue(recorder.requests.contains { $0.url?.path == "/x/web-interface/archive/relation" })
    }
    @MainActor func testCoinSuccessWithoutLikeConfirmationPreservesExistingLikeState() async throws {
        for initiallyLiked in [false, true] {
            let recorder = RequestContractRecorder()
            RequestContractURLProtocol.install { request in
                recorder.record(request)
                switch request.url?.path {
                case "/x/web-interface/coin/add":
                    return Self.response(for: request, body: #"{"code":0,"data":{"like":false}}"#)
                case "/x/web-interface/archive/relation":
                    return Self.response(for: request, body: #"{"code":0,"data":{"like":0,"coin":1,"favorite":0}}"#)
                default: return Self.response(for: request, body: #"{"code":-404,"message":"not found"}"#)
                }
            }
            defer { RequestContractURLProtocol.reset() }
            let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
            let seed = try JSONDecoder.bili.decode(
                VideoItem.self, from: Data(#"{"bvid":"BVtest","aid":789,"title":"测试"}"#.utf8))
            let model = VideoDetailViewModel(
                seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
                sponsorBlockService: SponsorBlockService())
            defer { model.stopPlaybackForNavigation() }
            model.interactionState = VideoInteractionState(isLiked: initiallyLiked, coinCount: 0)
            let result = await model.addCoin(count: 1)
            XCTAssertTrue(result)
            XCTAssertEqual(model.interactionState.isLiked, initiallyLiked)
            XCTAssertEqual(model.interactionState.coinCount, 1)
            let posts = recorder.requests.filter { $0.httpMethod == "POST" }
            XCTAssertEqual(posts.count, 1)
            XCTAssertEqual(formValues(in: try XCTUnwrap(posts.first))["select_like"], "1")
        }
    }
    @MainActor func testCoinMinus401WithoutVerificationEvidencePreservesServerError() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":-401,"message":"非法访问","data":{}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        do {
            try await api.addVideoCoin(aid: 789, multiply: 1, selectLike: false)
            XCTFail("Server rejection must not be reported as success")
        } catch let error as BiliAPIError {
            guard case .api(let code, let message) = error else { return XCTFail("Unexpected: \(error)") }
            XCTAssertEqual(code, -401)
            XCTAssertEqual(message, "非法访问")
        }
        XCTAssertEqual(recorder.requests.count, 1)
    }
    @MainActor func testVideoCoinValidatesMultiplyAndBuildsForm() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "coin request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            guard request.url?.path == "/x/web-interface/coin/add" else {
                return Self.response(for: request, body: #"{"code":-404,"message":"unexpected"}"#)
            }
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: "{\"code\":0,\"data\":{}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        do {
            try await api.addVideoCoin(aid: 789, multiply: 3)
            XCTFail("Expected invalid coin quantity to fail")
        } catch let error as BiliAPIError {
            guard case .api(let code, let message) = error else { return XCTFail("Unexpected API error: \(error)") }
            XCTAssertEqual(code, -1)
            XCTAssertEqual(message, "投币数量无效")
        }
        XCTAssertTrue(recorder.requests.isEmpty)
        try await api.addVideoCoin(aid: 789, multiply: 2, selectLike: true)
        await fulfillment(of: [requestExpectation], timeout: 2)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/web-interface/coin/add")
        XCTAssertEqual(
            formValues(in: request),
            [
                "aid": "789", "multiply": "2", "select_like": "1", "csrf": "csrf-value", "cross_domain": "true",
                "source": "web_normal", "ga": "1",
            ])
    }
    @MainActor func testFavoriteFoldersAndMutationBuildExpectedRequests() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "favorite requests captured")
        requestExpectation.expectedFulfillmentCount = 4
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            if request.url?.path == "/x/v3/fav/folder/created/list-all" {
                return Self.response(
                    for: request, body: "{\"code\":0,\"data\":{\"list\":[{\"id\":7,\"title\":\"默认收藏夹\"}]}}")
            }
            return Self.response(for: request, body: "{\"code\":0,\"data\":{}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        let folders = try await api.fetchFavoriteFolders(for: 321)
        try await api.setVideoFavorite(aid: 321, favorited: true)
        try await api.setVideoFavorite(aid: 321, addFolderIDs: [9, 7], removeFolderIDs: [11, 7])
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(folders.map(\.id), [7])
        let requests = recorder.requests
        XCTAssertEqual(requests.count, 4)
        XCTAssertEqual(requests[0].url?.path, "/x/v3/fav/folder/created/list-all")
        let folderQuery = try XCTUnwrap(
            URLComponents(url: try XCTUnwrap(requests[0].url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(Self.queryValues(in: folderQuery), ["up_mid": "1001", "type": "2", "rid": "321"])
        XCTAssertEqual(requests[1].url?.path, "/x/v3/fav/folder/created/list-all")
        let repeatedFolderQuery = try XCTUnwrap(
            URLComponents(url: try XCTUnwrap(requests[1].url), resolvingAgainstBaseURL: false))
        XCTAssertEqual(Self.queryValues(in: repeatedFolderQuery), ["up_mid": "1001", "type": "2", "rid": "321"])
        XCTAssertEqual(
            formValues(in: requests[2]),
            [
                "rid": "321", "type": "2", "add_media_ids": "7", "del_media_ids": "", "csrf": "csrf-value",
                "platform": "web", "gaia_source": "web_normal", "ga": "1",
            ])
        XCTAssertEqual(
            formValues(in: requests[3]),
            [
                "rid": "321", "type": "2", "add_media_ids": "9", "del_media_ids": "11", "csrf": "csrf-value",
                "platform": "web", "gaia_source": "web_normal", "ga": "1",
            ])
    }
    @MainActor func testUploaderFollowWebMutationBuildsFormAndPropagatesAPIError() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "follow request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: "{\"code\":-400,\"message\":\"关注失败\",\"data\":null}")
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; bili_jct=csrf-value; DedeUserID=1001")
        do {
            try await api.setUploaderFollowing(mid: 654, following: true)
            XCTFail("Expected follow API error")
        } catch let error as BiliAPIError {
            guard case .api(let code, let message) = error else { return XCTFail("Unexpected API error: \(error)") }
            XCTAssertEqual(code, -400)
            XCTAssertEqual(message, "关注失败")
        }
        await fulfillment(of: [requestExpectation], timeout: 2)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/relation/modify")
        XCTAssertEqual(
            formValues(in: request),
            ["fid": "654", "act": "1", "re_src": "11", "csrf": "csrf-value", "gaia_source": "web_normal", "ga": "1"])
    }
    @MainActor func testUploaderNameLookupKeepsPublicCardRequestForContentFilters() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":123,"name":"内容过滤用户"}}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001")
        let name = try await api.fetchUploaderName(mid: 123)
        XCTAssertEqual(name, "内容过滤用户")
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/web-interface/card")
        XCTAssertEqual(Self.queryValues(for: request), ["mid": "123", "photo": "false"])
        XCTAssertNil(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"])
    }
    @MainActor func testUploaderProfileRejectsInvalidMIDWithoutRequest() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            throw URLError(.badServerResponse)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        for operation in [
            { try await api.fetchUploaderProfile(mid: 0) }, { try await api.fetchUploaderStatsProfile(mid: -1) },
        ] {
            do {
                _ = try await operation()
                XCTFail("Expected invalid uploader UID to fail")
            } catch let error as BiliAPIError {
                guard case .api(let code, let message) = error else { return XCTFail("Unexpected API error: \(error)") }
                XCTAssertEqual(code, -1)
                XCTAssertEqual(message, "UP 主 UID 无效")
            }
        }
        XCTAssertTrue(recorder.requests.isEmpty)
    }
    @MainActor func testUploaderProfileMergesVisibleSourcesAndSurvivesPartialFailures() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            let query = Self.queryValues(for: request)
            switch (request.url?.host, request.url?.path) {
            case ("api.bilibili.com", "/x/web-interface/card"):
                return Self.response(for: request, body: "{\"code\":-500,\"message\":\"card failed\",\"data\":null}")
            case ("app.bilibili.com", "/x/v2/space"):
                return Self.response(
                    for: request, body: "{\"code\":0,\"data\":{\"card\":{\"mid\":123,\"name\":\"测试UP\",\"fans\":200}}}")
            case ("api.bilibili.com", "/x/web-interface/nav"):
                return Self.response(
                    for: request,
                    body: "{\"code\":0,\"data\":{\"wbi_img\":{"
                        + "\"img_url\":\"https://i0.hdslb.com/bfs/wbi/abcdef.png\","
                        + "\"sub_url\":\"https://i0.hdslb.com/bfs/wbi/ghijkl.png\"}}}")
            case ("api.bilibili.com", "/x/space/wbi/acc/info"):
                return Self.response(for: request, body: "{\"code\":0,\"data\":{\"follower\":300}}")
            case ("api.bilibili.com", "/x/relation/stat"):
                return Self.response(for: request, body: "{\"code\":0,\"data\":{\"following\":12,\"follower\":400}}")
            case ("api.bilibili.com", "/x/space/upstat"):
                return Self.response(
                    for: request, body: "{\"code\":0,\"data\":{\"likes\":999,\"archive\":{\"count\":88}}}")
            case ("api.bilibili.com", "/x/relation"):
                XCTAssertEqual(query["fid"], "123")
                return Self.response(for: request, body: "{\"code\":0,\"data\":{\"attribute\":2}}")
            case ("space.bilibili.com", "/123"):
                return Self.response(
                    for: request, body: "window.__INITIAL_STATE__={\"card\":{\"mid\":123,\"fans\":500}};")
            default: throw URLError(.badServerResponse)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let profile = try await api.fetchUploaderProfile(mid: 123)
        XCTAssertEqual(profile.card?.name, "测试UP")
        XCTAssertEqual(profile.visibleFollowerCount, 400)
        XCTAssertEqual(profile.visibleFollowingCount, 12)
        XCTAssertEqual(profile.visibleLikeCount, 999)
        XCTAssertEqual(profile.visibleArchiveCount, 88)
        XCTAssertTrue(recorder.requests.contains { $0.url?.path == "/x/web-interface/card" })
        XCTAssertTrue(recorder.requests.contains { $0.url?.path == "/x/v2/space" })
    }
    @MainActor func testUploaderProfileFallsBackToAppAccessKeyForViewerRelation() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch (request.url?.host, request.url?.path) {
            case ("api.bilibili.com", "/x/web-interface/card"):
                return Self.response(
                    for: request, body: "{\"code\":0,\"data\":{\"card\":{\"mid\":123,\"name\":\"测试UP\"}}}")
            case ("app.bilibili.com", "/x/v2/space"):
                return Self.response(
                    for: request, body: "{\"code\":0,\"data\":{\"card\":{\"mid\":123,\"name\":\"测试UP\"}}}")
            case ("api.bilibili.com", "/x/relation"):
                let query = Self.queryValues(for: request)
                if query["access_key"] == "app-access-key" {
                    return Self.response(for: request, body: "{\"code\":0,\"data\":{\"attribute\":2}}")
                }
                return Self.response(for: request, body: "{\"code\":-101,\"message\":\"cookie failed\",\"data\":null}")
            default: return Self.response(for: request, body: "{\"code\":0,\"data\":null}")
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key")
        let profile = try await api.fetchUploaderProfile(mid: 123)
        XCTAssertEqual(profile.following, true)
        let relationRequests = recorder.requests.filter { $0.url?.path == "/x/relation" }
        XCTAssertTrue(relationRequests.contains { Self.queryValues(for: $0)["access_key"] == nil })
        XCTAssertTrue(relationRequests.contains { Self.queryValues(for: $0)["access_key"] == "app-access-key" })
    }
    @MainActor func testUploaderWebVideoPageBuildsSignedRequestAndDecodesPagination() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/web-interface/nav":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/abcdef.png","sub_url":"https://i0.hdslb.com/bfs/wbi/ghijkl.png"}}}
                        """)
            case "/x/space/wbi/arc/search":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"list":{"vlist":[{"bvid":"BV1test123","aid":101,"author":"测试UP","mid":321,"title":"测试投稿","length":"01:02"}]},"page":{"count":61}}}
                        """)
            default: throw URLError(.badServerResponse)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let result = try await api.fetchUploaderVideoPage(mid: 321, page: 2, order: .pubdate)
        XCTAssertEqual(result.videos.map(\.bvid), ["BV1test123"])
        XCTAssertEqual(result.totalCount, 61)
        XCTAssertTrue(result.hasMore)
        XCTAssertEqual(result.nextCursor, UploaderVideoPageCursor(aid: "101", next: nil))
        let request = try XCTUnwrap(recorder.requests.last)
        XCTAssertEqual(request.url?.path, "/x/space/wbi/arc/search")
        let query = Self.queryValues(for: request)
        XCTAssertEqual(query["mid"], "321")
        XCTAssertEqual(query["pn"], "2")
        XCTAssertEqual(query["ps"], "30")
        XCTAssertEqual(query["order"], UploaderVideoOrder.pubdate.rawValue)
        XCTAssertEqual(query["platform"], "web")
        XCTAssertEqual(query["web_location"], "333.1387")
        XCTAssertEqual(query["order_avoided"], "true")
        XCTAssertNotNil(query["wts"])
        XCTAssertNotNil(query["w_rid"])
    }
    @MainActor func testUploaderVideoPageFallsBackToSignedAppArchiveWithCursor() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/web-interface/nav":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/abcdef.png","sub_url":"https://i0.hdslb.com/bfs/wbi/ghijkl.png"}}}
                        """)
            case "/x/space/wbi/arc/search":
                return Self.response(for: request, body: "{\"code\":-352,\"message\":\"web failed\",\"data\":null}")
            case "/x/v2/space/archive/cursor":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"count":42,"has_next":true,"next":77,"item":[{"bvid":"BV1fallback","param":"456","title":"App 投稿","author":"测试UP"}]}}
                        """)
            default: throw URLError(.badServerResponse)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let result = try await api.fetchUploaderVideoPage(
            mid: 321, cursor: UploaderVideoPageCursor(aid: "123", next: 45), order: .click)
        XCTAssertEqual(result.videos.map(\.bvid), ["BV1fallback"])
        XCTAssertEqual(result.totalCount, 42)
        XCTAssertTrue(result.hasMore)
        XCTAssertEqual(result.nextCursor, UploaderVideoPageCursor(aid: "456", next: 77))
        let appRequest = try XCTUnwrap(recorder.requests.first { $0.url?.path == "/x/v2/space/archive/cursor" })
        let query = Self.queryValues(for: appRequest)
        XCTAssertEqual(appRequest.url?.host, "app.bilibili.com")
        XCTAssertEqual(query["vmid"], "321")
        XCTAssertEqual(query["aid"], "123")
        XCTAssertEqual(query["next"], "45")
        XCTAssertEqual(query["order"], UploaderVideoOrder.click.rawValue)
        XCTAssertNotNil(query["appkey"])
        XCTAssertNotNil(query["ts"])
        XCTAssertNotNil(query["sign"])
    }

    @MainActor func testUploaderSeasonsSeriesCollectionAndOpusRequestContracts() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/web-interface/nav":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/abcdef.png","sub_url":"https://i0.hdslb.com/bfs/wbi/ghijkl.png"}}}
                        """)
            case "/x/polymer/web-space/seasons_series_list":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"items_lists":{"seasons_list":[{"meta":{"season_id":101,"name":"快递里的中国","total":28}}],"series_list":[{"meta":{"series_id":202,"name":"商业观察系列","total":16}}]}}}
                        """)
            case "/x/polymer/web-space/seasons_archives_list":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"archives":[{"aid":501,"bvid":"BV1season1","title":"合集视频","duration":600}],"page":{"total":28}}}
                        """)
            case "/x/series/archives":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"archives":[{"aid":601,"bvid":"BV1series1","title":"系列视频","duration":480}],"page":{"total":16}}}
                        """)
            case "/x/space/wbi/arc/search":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"list":{"vlist":[{"bvid":"BV1chg1","aid":701,"author":"UP","mid":321,"title":"充电视频","length":"10:00"}]},"page":{"count":5}}}
                        """)
            case "/x/polymer/web-dynamic/v1/opus/feed/space":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"has_more":false,"offset":"","items":[{"opus_id":"8899","title":"图文标题","content":"摘要","pub_time":"1天前","stat":{"like":12,"comment":3}}]}}
                        """)
            default:
                throw URLError(.badServerResponse)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")

        let collections = try await api.fetchUploaderSeasonsSeriesList(mid: 321)
        XCTAssertEqual(collections.count, 2)

        let seasonPage = try await api.fetchUploaderCollectionArchivePage(
            mid: 321, collection: collections[0], authorName: "UP", page: 1, sortOrder: .oldestFirst)
        XCTAssertEqual(seasonPage.videos.map(\.bvid), ["BV1season1"])

        let seriesPage = try await api.fetchUploaderCollectionArchivePage(
            mid: 321, collection: collections[1], authorName: "UP", page: 1, sortOrder: .oldestFirst)
        XCTAssertEqual(seriesPage.videos.map(\.bvid), ["BV1series1"])

        let chargingPage = try await api.fetchUploaderChargingVideoPage(mid: 321, page: 1, order: .click)
        XCTAssertEqual(chargingPage.videos.map(\.bvid), ["BV1chg1"])
        XCTAssertTrue(chargingPage.videos.first?.isChargingExclusive == true)

        let opusPage = try await api.fetchUploaderOpusPage(mid: 321)
        XCTAssertEqual(opusPage.items.map(\.opusID), ["8899"])

        let seasonReq = try XCTUnwrap(recorder.requests.first { $0.url?.path == "/x/polymer/web-space/seasons_archives_list" })
        let seasonQuery = Self.queryValues(for: seasonReq)
        XCTAssertEqual(seasonQuery["season_id"], "101")
        XCTAssertEqual(seasonQuery["sort_reverse"], "true")
        XCTAssertNotNil(seasonQuery["w_rid"])

        let seriesReq = try XCTUnwrap(recorder.requests.first { $0.url?.path == "/x/series/archives" })
        let seriesQuery = Self.queryValues(for: seriesReq)
        XCTAssertEqual(seriesQuery["series_id"], "202")
        XCTAssertEqual(seriesQuery["sort"], "asc")

        let chargingReq = try XCTUnwrap(recorder.requests.first { $0.url?.path == "/x/space/wbi/arc/search" })
        let chargingQuery = Self.queryValues(for: chargingReq)
        XCTAssertEqual(chargingQuery["special_type"], "charging")
        XCTAssertEqual(chargingQuery["order"], "click")

        let opusReq = try XCTUnwrap(recorder.requests.first { $0.url?.path == "/x/polymer/web-dynamic/v1/opus/feed/space" })
        let opusQuery = Self.queryValues(for: opusReq)
        XCTAssertEqual(opusQuery["host_mid"], "321")
        XCTAssertNotNil(opusQuery["w_rid"])
    }

    @MainActor func testUploaderViewModelSubmissionCategoriesAssembleCacheAndSwitchCleanly() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        RequestContractURLProtocol.install { request in
            let urlString = request.url?.absoluteString ?? ""
            switch request.url?.path {
            case "/x/web-interface/nav":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"wbi_img":{"img_url":"https://i0.hdslb.com/bfs/wbi/abcdef.png","sub_url":"https://i0.hdslb.com/bfs/wbi/ghijkl.png"}}}
                        """)
            case "/x/space/wbi/arc/search":
                if urlString.contains("special_type=charging") {
                    return Self.response(
                        for: request,
                        body: """
                            {"code":0,"data":{"list":{"vlist":[{"bvid":"BV1chgOnly","aid":11,"author":"UP","mid":321,"title":"充电专属1","length":"08:00"}]},"page":{"count":3}}}
                            """)
                }
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"list":{"vlist":[{"bvid":"BV1all1","aid":10,"author":"UP","mid":321,"title":"普通视频1","length":"05:00"}]},"page":{"count":20}}}
                        """)
            case "/x/polymer/web-space/seasons_series_list":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"items_lists":{"seasons_list":[{"meta":{"season_id":101,"name":"合集A","total":8}}],"series_list":[{"meta":{"series_id":202,"name":"系列B","total":4}}]}}}
                        """)
            case "/x/polymer/web-space/seasons_archives_list":
                let isReverse = urlString.contains("sort_reverse=true")
                let bvid = isReverse ? "BV1colRev" : "BV1colDef"
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"archives":[{"aid":51,"bvid":"\(bvid)","title":"合集视频","duration":300}],"page":{"total":8}}}
                        """)
            case "/x/polymer/web-dynamic/v1/opus/feed/space":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"has_more":false,"offset":"","items":[{"opus_id":"7766","title":"图文1","content":"内容","pub_time":"今天","stat":{"like":9,"comment":1}}]}}
                        """)
            default:
                throw URLError(.badServerResponse)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 321, name: "UP", face: nil), api: api)

        await model.loadVideosIfNeeded()
        XCTAssertEqual(model.submissionCategories.map(\.id), ["videos", "charging", "opus", "season-101", "series-202"])
        XCTAssertEqual(model.activeSubmissionVideos.map(\.bvid), ["BV1all1"])

        // Switch to charging & opus (pre-populated during discovery)
        await model.selectSubmissionCategory(.charging)
        XCTAssertEqual(model.activeSubmissionVideos.map(\.bvid), ["BV1chgOnly"])

        await model.selectSubmissionCategory(.opus)
        XCTAssertEqual(model.opusBucket.items.map(\.opusID), ["7766"])

        // Switch to season and verify default + reverse sort
        let seasonCategory = try XCTUnwrap(model.submissionCategories.first(where: { $0.id == "season-101" }))
        await model.selectSubmissionCategory(seasonCategory)
        XCTAssertEqual(model.activeSubmissionVideos.map(\.bvid), ["BV1colDef"])

        await model.changeActiveCollectionSortOrder(.oldestFirst)
        XCTAssertEqual(model.activeSubmissionVideos.map(\.bvid), ["BV1colRev"])

        // Switching back to allVideos preserves cached videos intact
        await model.selectSubmissionCategory(.allVideos)
        XCTAssertEqual(model.activeSubmissionVideos.map(\.bvid), ["BV1all1"])
    }
    @MainActor func testWebAndAppQRCodeLoginBuildExpectedRequests() async throws {
        let requestExpectation = expectation(description: "QR login requests captured")
        requestExpectation.expectedFulfillmentCount = 4
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            switch request.url?.path {
            case "/x/passport-login/web/qrcode/generate":
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"url":"https://example.com/web-qr","qrcode_key":"web-key"}}"#)
            case "/x/passport-tv-login/qrcode/auth_code":
                return Self.response(
                    for: request, body: #"{"code":0,"data":{"auth_code":"app-key","url":"https://example.com/app-qr"}}"#
                )
            case "/x/passport-tv-login/qrcode/poll":
                return Self.response(for: request, body: #"{"code":86090,"message":"已扫码"}"#)
            case "/x/passport-login/web/qrcode/poll":
                return Self.response(for: request, body: #"{"code":0,"data":{"code":86101,"message":"未扫码"}}"#)
            default: throw URLError(.badServerResponse)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "buvid3=test-buvid")
        let webQR = try await api.generateQRCodeLogin()
        let appQR = try await api.generateAppQRCodeLogin()
        let webPoll = try await api.pollQRCodeLogin(qrcodeKey: webQR.qrcodeKey)
        let appPoll = try await api.pollAppQRCodeLogin(authCode: appQR.qrcodeKey)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(webQR.qrcodeKey, "web-key")
        XCTAssertEqual(appQR.qrcodeKey, "app-key")
        XCTAssertEqual(webPoll.data.status, .waitingForScan)
        XCTAssertEqual(appPoll.status, .waitingForConfirm)
        let webRequest = try XCTUnwrap(
            recorder.requests.first { $0.url?.path == "/x/passport-login/web/qrcode/generate" })
        XCTAssertEqual(webRequest.httpMethod, "GET")
        XCTAssertEqual(webRequest.value(forHTTPHeaderField: "Referer"), "https://passport.bilibili.com/login")
        let webPollRequest = try XCTUnwrap(
            recorder.requests.first { $0.url?.path == "/x/passport-login/web/qrcode/poll" })
        XCTAssertEqual(webPollRequest.httpMethod, "GET")
        XCTAssertEqual(Self.queryValues(for: webPollRequest)["qrcode_key"], "web-key")
        for path in ["/x/passport-tv-login/qrcode/auth_code", "/x/passport-tv-login/qrcode/poll"] {
            let request = try XCTUnwrap(recorder.requests.first { $0.url?.path == path })
            let values = Self.queryValues(for: request)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded; charset=utf-8")
            XCTAssertEqual(values["appkey"], "4409e2ce8ffd12b8")
            XCTAssertFalse((values["sign"] ?? "").isEmpty)
            XCTAssertFalse((values["ts"] ?? "").isEmpty)
        }
        let appQRRequest = try XCTUnwrap(
            recorder.requests.first { $0.url?.path == "/x/passport-tv-login/qrcode/auth_code" })
        XCTAssertEqual(Self.queryValues(for: appQRRequest)["local_id"], "0")
        let appPollRequest = try XCTUnwrap(
            recorder.requests.first { $0.url?.path == "/x/passport-tv-login/qrcode/poll" })
        XCTAssertEqual(Self.queryValues(for: appPollRequest)["auth_code"], "app-key")
    }
    @MainActor func testAppSMSCodeBuildsSignedFormRequest() async throws {
        let requestExpectation = expectation(description: "SMS request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: #"{"code":0,"data":{"captcha_key":"captcha-key"}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "buvid3=test-buvid")
        let result = try await api.sendAppSMSCode(phone: "13800138000", countryCode: "852")
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(result.captchaKey, "captcha-key")
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/passport-login/sms/send")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Content-Type"), "application/x-www-form-urlencoded; charset=utf-8")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Referer"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Origin"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "app-key"), "android_hd")
        let requestBuvid = try XCTUnwrap(request.value(forHTTPHeaderField: "buvid"))
        XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(requestBuvid), "Expected XY App buvid, got \(requestBuvid)")
        let values = formValues(in: request)
        XCTAssertEqual(values["appkey"], "dfca71928277209b")
        XCTAssertEqual(values["buvid"], requestBuvid)
        XCTAssertEqual(values["cid"], "852")
        XCTAssertEqual(values["local_id"], requestBuvid)
        XCTAssertEqual(values["tel"], "13800138000")
        XCTAssertFalse((values["login_session_id"] ?? "").isEmpty)
        XCTAssertFalse((values["sign"] ?? "").isEmpty)
        XCTAssertFalse((values["ts"] ?? "").isEmpty)
    }
    @MainActor func testFetchNavUserCoalescesConcurrentRequests() async throws {
        let firstRequestExpectation = expectation(description: "first nav request captured")
        let responseRelease = DispatchSemaphore(value: 0)
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            firstRequestExpectation.fulfill()
            _ = responseRelease.wait(timeout: .now() + 2)
            return Self.response(for: request, body: #"{"code":0,"data":{"isLogin":true,"uname":"测试用户","mid":1001}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let firstTask = Task { try await api.fetchNavUser() }
        await fulfillment(of: [firstRequestExpectation], timeout: 2)
        let secondTask = Task { try await api.fetchNavUser() }
        try await Task.sleep(for: .milliseconds(50))
        responseRelease.signal()
        let firstUser = try await firstTask.value
        let secondUser = try await secondTask.value
        XCTAssertEqual(firstUser.mid, 1001)
        XCTAssertEqual(secondUser.mid, 1001)
        XCTAssertEqual(recorder.requests.map(\.url?.path), ["/x/web-interface/nav"])
    }
    @MainActor func testFetchWBIKeysCoalescesConcurrentRequests() async throws {
        let firstRequestExpectation = expectation(description: "first WBI request captured")
        let responseRelease = DispatchSemaphore(value: 0)
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            firstRequestExpectation.fulfill()
            _ = responseRelease.wait(timeout: .now() + 2)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
            )
        }
        defer {
            responseRelease.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        await api.state.clearWBIKeys()
        let first = Task { try await api.fetchWBIKeys() }
        await fulfillment(of: [firstRequestExpectation], timeout: 2)
        let second = Task { try await api.fetchWBIKeys() }
        try await Task.sleep(for: .milliseconds(20))
        responseRelease.signal()
        let keys = try await [first.value, second.value]
        XCTAssertEqual(keys.map(\.imgKey), ["abc", "abc"])
        XCTAssertEqual(keys.map(\.subKey), ["def", "def"])
        XCTAssertEqual(recorder.requests.map(\.url?.path), ["/x/web-interface/nav"])
    }
    @MainActor func testPrewarmStartupResourcesSharesSingleNavRequestAndPopulatesWBIKeys() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"isLogin":true,"uname":"测试用户","mid":1001,"wbi_img":{"img_url":"https://i.example.com/key1.png","sub_url":"https://i.example.com/key2.png"}}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        await api.state.clearWBIKeys()
        await api.prewarmStartupResources()
        let cachedKeys = try await api.fetchWBIKeys()
        XCTAssertEqual(cachedKeys.imgKey, "key1")
        XCTAssertEqual(cachedKeys.subKey, "key2")
        XCTAssertEqual(recorder.requests.map(\.url?.path), ["/x/web-interface/nav"])
    }
    @MainActor func testFetchPgcSeasonInfoPrefersEpisodeThenFallsBackToSeason() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "PGC season requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            if Self.queryValue(named: "ep_id", in: request) == "42" {
                return Self.response(for: request, body: #"{"code":-404,"message":"episode not found","result":null}"#)
            }
            return Self.response(for: request, body: #"{"code":0,"result":{"season_id":120,"title":"PGC fallback"}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let season = try await api.fetchPgcSeasonInfo(seasonID: 120, epID: 42)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(season.seasonID, 120)
        let requests = recorder.requests.filter { $0.url?.path == "/pgc/view/web/season" }
        XCTAssertEqual(requests.count, 2)
        let requestsByParameter = Dictionary(
            uniqueKeysWithValues: requests.compactMap { request in
                let query = Self.queryValues(for: request)
                if let epID = query["ep_id"] { return ("ep_id", (epID, request)) }
                if let seasonID = query["season_id"] { return ("season_id", (seasonID, request)) }
                return nil
            })
        XCTAssertEqual(requestsByParameter["ep_id"]?.0, "42")
        XCTAssertEqual(requestsByParameter["season_id"]?.0, "120")
        XCTAssertEqual(
            requestsByParameter["ep_id"]?.1.value(forHTTPHeaderField: "Referer"),
            "https://www.bilibili.com/bangumi/play/ep42")
        XCTAssertEqual(
            requestsByParameter["season_id"]?.1.value(forHTTPHeaderField: "Referer"),
            "https://www.bilibili.com/bangumi/play/ss120")
    }
    @MainActor func testFetchPgcPlayURLBuildsSignedTargetQualityRequestAndDecodesDASH() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let defaults = UserDefaults.standard
        let previousPreference = defaults.object(forKey: VideoCodecPreference.storageKey)
        defaults.set(VideoCodecPreference.forceH264.rawValue, forKey: VideoCodecPreference.storageKey)
        defer {
            if let previousPreference {
                defaults.set(previousPreference, forKey: VideoCodecPreference.storageKey)
            } else { defaults.removeObject(forKey: VideoCodecPreference.storageKey) }
            RequestContractURLProtocol.reset()
        }
        let requestExpectation = expectation(description: "PGC signed play URL request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"result":{"video_info":{"code":0,"quality":80,"accept_quality":[80],"dash":{"video":[{"id":80,"base_url":"https://video.example.com/video.m4s","codecs":"avc1.640028","codecid":7,"mime_type":"video/mp4"}],"audio":[{"id":30280,"base_url":"https://audio.example.com/audio.m4s","codecs":"mp4a.40.2","mime_type":"audio/mp4"}]}}}}"#
            )
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let data = try await api.fetchPgcPlayURL(
            bvid: "BV1PGCtest", cid: 24680, seasonID: 120, epID: 42, preferredQuality: 80)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(data.quality, 80)
        XCTAssertEqual(data.dash?.video?.first?.id, 80)
        XCTAssertEqual(data.dash?.bestAudioStream?.id, 30280)
        let request = try XCTUnwrap(recorder.requests.first(where: { $0.url?.path == "/pgc/player/web/v2/playurl" }))
        let query = Self.queryValues(for: request)
        XCTAssertEqual(query["bvid"], "BV1PGCtest")
        XCTAssertEqual(query["cid"], "24680")
        XCTAssertEqual(query["season_id"], "120")
        XCTAssertEqual(query["ep_id"], "42")
        XCTAssertEqual(query["qn"], "80")
        XCTAssertEqual(query["fnval"], "4048")
        XCTAssertEqual(query["platform"], "iphone")
        XCTAssertEqual(query["video_codecid"], "7")
        XCTAssertNotNil(query["w_rid"])
        XCTAssertNotNil(query["wts"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com/bangumi/play/ep42")
    }
    @MainActor func testFetchPgcPlayURLPropagatesMissingPayload() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let defaults = UserDefaults.standard
        let previousPreference = defaults.object(forKey: VideoCodecPreference.storageKey)
        defaults.set(VideoCodecPreference.forceH264.rawValue, forKey: VideoCodecPreference.storageKey)
        defer {
            if let previousPreference {
                defaults.set(previousPreference, forKey: VideoCodecPreference.storageKey)
            } else { defaults.removeObject(forKey: VideoCodecPreference.storageKey) }
            RequestContractURLProtocol.reset()
        }
        let requestExpectation = expectation(description: "PGC missing payload request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            requestExpectation.fulfill()
            return Self.response(for: request, body: #"{"code":0,"result":{}}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        do {
            _ = try await api.fetchPgcPlayURL(
                bvid: "BV1PGCtest", cid: 24680, seasonID: 120, epID: 42, preferredQuality: 80)
            XCTFail("Expected missing PGC play URL payload")
        } catch let error as BiliAPIError {
            guard case .missingPayload = error else { return XCTFail("Unexpected API error: \(error)") }
        }
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertNotNil(recorder.requests.first(where: { $0.url?.path == "/pgc/player/web/v2/playurl" }))
    }
    @MainActor func testFetchPlayURLUsesPreferredQualityBuildsSignedRequestAndDecodesDASH() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let defaults = UserDefaults.standard
        let previousPreference = defaults.object(forKey: VideoCodecPreference.storageKey)
        defaults.set(VideoCodecPreference.forceH264.rawValue, forKey: VideoCodecPreference.storageKey)
        defer {
            if let previousPreference {
                defaults.set(previousPreference, forKey: VideoCodecPreference.storageKey)
            } else { defaults.removeObject(forKey: VideoCodecPreference.storageKey) }
            RequestContractURLProtocol.reset()
        }
        let requestExpectation = expectation(description: "video play URL request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            requestExpectation.fulfill()
            return Self.response(for: request, body: Self.playableDASHResponse(quality: 80))
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", playURLCache: PlayURLCache())
        let data = try await api.fetchPlayURL(bvid: "BV1videoContract", cid: 24_680, qn: 112, preferredQuality: 80)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(data.quality, 80)
        XCTAssertEqual(data.dash?.video?.first?.id, 80)
        XCTAssertEqual(data.dash?.bestAudioStream?.id, 30_280)
        let request = try XCTUnwrap(recorder.requests.first(where: { $0.url?.path == "/x/player/wbi/playurl" }))
        let query = Self.queryValues(for: request)
        XCTAssertEqual(query["bvid"], "BV1videoContract")
        XCTAssertEqual(query["cid"], "24680")
        XCTAssertEqual(query["qn"], "80")
        XCTAssertEqual(query["fnval"], "4048")
        XCTAssertEqual(query["video_codecid"], "7")
        XCTAssertNotNil(query["w_rid"])
        XCTAssertNotNil(query["wts"])
    }
    @MainActor func testFetchPlayURLReusesMemoryCacheForSameKey() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let defaults = UserDefaults.standard
        let previousPreference = defaults.object(forKey: VideoCodecPreference.storageKey)
        defaults.set(VideoCodecPreference.forceH264.rawValue, forKey: VideoCodecPreference.storageKey)
        defer {
            if let previousPreference {
                defaults.set(previousPreference, forKey: VideoCodecPreference.storageKey)
            } else { defaults.removeObject(forKey: VideoCodecPreference.storageKey) }
            RequestContractURLProtocol.reset()
        }
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            return Self.response(for: request, body: Self.playableDASHResponse(quality: 80))
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", playURLCache: PlayURLCache())
        _ = try await api.fetchPlayURL(bvid: "BV1videoCache", cid: 24_681, preferredQuality: 80)
        _ = try await api.fetchPlayURL(bvid: "BV1videoCache", cid: 24_681, preferredQuality: 80)
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/x/player/wbi/playurl" }.count, 1)
    }
    @MainActor func testFetchPlayURLMergesConcurrentRequestsForSameKey() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let defaults = UserDefaults.standard
        let previousPreference = defaults.object(forKey: VideoCodecPreference.storageKey)
        defaults.set(VideoCodecPreference.forceH264.rawValue, forKey: VideoCodecPreference.storageKey)
        defer {
            if let previousPreference {
                defaults.set(previousPreference, forKey: VideoCodecPreference.storageKey)
            } else { defaults.removeObject(forKey: VideoCodecPreference.storageKey) }
            RequestContractURLProtocol.reset()
        }
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            Thread.sleep(forTimeInterval: 0.15)
            return Self.response(for: request, body: Self.playableDASHResponse(quality: 80))
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", playURLCache: PlayURLCache())
        async let first = api.fetchPlayURL(bvid: "BV1videoPending", cid: 24_682, preferredQuality: 80)
        async let second = api.fetchPlayURL(bvid: "BV1videoPending", cid: 24_682, preferredQuality: 80)
        let results = try await [first, second]
        XCTAssertEqual(results.map(\.quality), [80, 80])
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/x/player/wbi/playurl" }.count, 1)
    }
    @MainActor func testFetchPlayURLDoesNotCoalesceDifferentPreferredQualityKeys() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let defaults = UserDefaults.standard
        let previousPreference = defaults.object(forKey: VideoCodecPreference.storageKey)
        defaults.set(VideoCodecPreference.forceH264.rawValue, forKey: VideoCodecPreference.storageKey)
        defer {
            if let previousPreference {
                defaults.set(previousPreference, forKey: VideoCodecPreference.storageKey)
            } else { defaults.removeObject(forKey: VideoCodecPreference.storageKey) }
            RequestContractURLProtocol.reset()
        }
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            let quality = Int(Self.queryValue(named: "qn", in: request) ?? "") ?? 80
            return Self.response(for: request, body: Self.playableDASHResponse(quality: quality))
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", playURLCache: PlayURLCache())
        _ = try await api.fetchPlayURL(bvid: "BV1videoKeyIsolation", cid: 24_684, preferredQuality: 80)
        _ = try await api.fetchPlayURL(bvid: "BV1videoKeyIsolation", cid: 24_684, preferredQuality: 112)
        let playURLRequests = recorder.requests.filter { $0.url?.path == "/x/player/wbi/playurl" }
        XCTAssertEqual(playURLRequests.count, 2)
        XCTAssertEqual(Set(playURLRequests.compactMap { Self.queryValue(named: "qn", in: $0) }), ["80", "112"])
    }
    @MainActor func testFetchWebPagePlayInfoUsesInjectedIncrementalJSON() async throws {
        let playInfoJSON = Self.playableDASHResponse(quality: 80)
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001",
            webPagePlayInfoStreamFetch: { _, _ in
                BiliWebPagePlayInfoStreamResult(
                    json: playInfoJSON, fullPageData: nil, receivedByteCount: 128, expectedByteCount: 256,
                    elapsedMilliseconds: 1)
            })
        let data = try await api.fetchWebPagePlayInfo(
            bvid: "BV1webpageIncremental", page: nil, referer: "https://www.bilibili.com/video/BV1webpageIncremental",
            cookieHeader: "SESSDATA=session-value")
        XCTAssertEqual(data.quality, 80)
        XCTAssertEqual(data.dash?.video?.first?.id, 80)
    }
    @MainActor func testStartupRaceWaitsForWBIFailureBeforeReturningWebpageFallback() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let wbiStarted = expectation(description: "WBI request started")
        let webpageFinished = expectation(description: "webpage hedge finished")
        let attempts = RequestContractCounter()
        let releaseWBI = DispatchSemaphore(value: 0)
        let completion = RequestContractCompletionFlag()
        let recorder = RequestContractRecorder()
        let webpageJSON = Self.playableDASHResponse(quality: 80)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            if request.url?.path == "/x/player/wbi/playurl" {
                if attempts.increment() == 1 {
                    wbiStarted.fulfill()
                    _ = releaseWBI.wait(timeout: .now() + 3)
                }
                return Self.response(for: request, body: #"{"code":-352,"message":"risk control","data":null}"#)
            }
            return Self.response(for: request, body: #"{"code":-404,"message":"unexpected"}"#)
        }
        defer {
            releaseWBI.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001", playURLCache: PlayURLCache(),
            webPagePlayInfoStreamFetch: { _, _ in
                webpageFinished.fulfill()
                return BiliWebPagePlayInfoStreamResult(
                    json: webpageJSON, fullPageData: nil, receivedByteCount: 128, expectedByteCount: 128,
                    elapsedMilliseconds: 1)
            })
        let resultTask = Task {
            do {
                let result = try await api.fetchRacedStartupPlayURL(
                    bvid: "BV1startupDeferredFallback", cid: 24_684, page: nil, requestedQuality: 80, requestLease: nil,
                    requestSource: .preload)
                await completion.markCompleted()
                return result
            } catch {
                await completion.markCompleted()
                throw error
            }
        }
        await fulfillment(of: [wbiStarted, webpageFinished], timeout: 2)
        let completedBeforeWBIFailure = await completion.didComplete
        XCTAssertFalse(completedBeforeWBIFailure)
        releaseWBI.signal()
        let result = try await resultTask.value
        XCTAssertEqual(result?.data.quality, 80)
        let completedAfterWBIFailure = await completion.didComplete
        XCTAssertTrue(completedAfterWBIFailure)
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/x/player/wbi/playurl" }.count, 2)
    }
    @MainActor func testStartupPlayableFallbackDeadlineReturnsRaceCandidateWithoutCancellingSharedStage() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let bvid = "BV1deadline\(UUID().uuidString)"
        let playURLRequestCounter = RequestContractCounter()
        let webpageRequestCounter = RequestContractCounter()
        let slowWebpageGate = RequestContractAsyncGate()
        let lowerQualityResponse = Self.playableDASHResponse(quality: 80, acceptedQualities: [112, 80])
        RequestContractURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            guard request.url?.path == "/x/player/wbi/playurl" else {
                return Self.response(for: request, body: #"{"code":-404,"message":"unexpected"}"#)
            }
            // Only the webpage may offer 80. Two matching candidates would verify the
            // quality ceiling and correctly skip the full fallback and its deadline.
            _ = playURLRequestCounter.increment()
            return Self.response(for: request, body: #"{"code":-404,"message":"full fallback unavailable"}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001", playURLCache: PlayURLCache(),
            webPagePlayInfoStreamFetch: { _, _ in
                if webpageRequestCounter.increment() == 1 {
                    try await Task.sleep(nanoseconds: 50_000_000)
                    return BiliWebPagePlayInfoStreamResult(
                        json: lowerQualityResponse, fullPageData: nil,
                        receivedByteCount: lowerQualityResponse.utf8.count,
                        expectedByteCount: Int64(lowerQualityResponse.utf8.count), elapsedMilliseconds: 50)
                }
                await slowWebpageGate.wait()
                throw URLError(.timedOut)
            })
        let start = CFAbsoluteTimeGetCurrent()
        let data = try await api.fetchStartupPlayURL(
            bvid: bvid, cid: 24_685, preferredQuality: 112, requestSource: StartupPlayURLRequestSource.preload)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertEqual(data.quality, 80)
        XCTAssertEqual(data.dash?.video?.first?.id, 80)
        let grace = PlayableFallbackDeadlineExperiment.fullFallbackGraceNanoseconds
        XCTAssertGreaterThanOrEqual(elapsed, Double(grace) / 1_000_000_000)
        XCTAssertGreaterThanOrEqual(playURLRequestCounter.currentValue, 1)
        XCTAssertGreaterThanOrEqual(webpageRequestCounter.currentValue, 2)
        let sharedStageRemainedInFlight = await slowWebpageGate.isWaiting
        let context = await api.playbackAPIRequestContext()
        let sharedStageKey = BiliAPIClient.playURLFailureCacheKey(
            stage: "webpagePlayInfo", bvid: bvid, cid: 24_685, qn: 112,
            cookieMode: "auth-webpage-\(context.playbackStreamSourcePreference.cachePlatform)",
            credentialVersion: context.playbackCredentialVersion)
        let pendingSharedStageTask = await api.state.playURLStageTask(for: sharedStageKey)?.task
        await slowWebpageGate.release()
        let sharedStageTask = try XCTUnwrap(pendingSharedStageTask)
        XCTAssertTrue(sharedStageRemainedInFlight)
        guard case .failure(let sharedStageError) = await sharedStageTask.result else {
            return XCTFail("Expected the released shared webpage stage to fail")
        }
        XCTAssertFalse(sharedStageError is CancellationError)
        XCTAssertNotEqual((sharedStageError as? URLError)?.code, .cancelled)
        for _ in 0..<50 {
            guard await api.state.playURLStageTask(for: sharedStageKey) != nil else { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let remainingSharedStageTask = await api.state.playURLStageTask(for: sharedStageKey)
        XCTAssertNil(remainingSharedStageTask)
        let diagnostics = try await startupSchedulerDiagnostics(for: bvid, containing: "outcome=deadlineFallback")
        XCTAssertTrue(diagnostics.contains("fullFallbackResult=deadline"))
        XCTAssertTrue(diagnostics.contains("fallbackDeadline=on"))
        XCTAssertTrue(diagnostics.contains("fallbackDeadlineBudget=\(grace / 1_000_000)ms"))
    }
    @MainActor func testFetchWebPagePlayInfoRejectsNonzeroStreamWithoutValidFullPage() async throws {
        RequestContractURLProtocol.install { request in Self.response(for: request, body: "<html>no playinfo</html>") }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001",
            webPagePlayInfoStreamFetch: { _, _ in
                BiliWebPagePlayInfoStreamResult(
                    json: nil, fullPageData: nil, receivedByteCount: 12, expectedByteCount: nil, elapsedMilliseconds: 1)
            })
        do {
            _ = try await api.fetchWebPagePlayInfo(
                bvid: "BV1webpageMissing", page: nil, referer: "https://www.bilibili.com/video/BV1webpageMissing",
                cookieHeader: "SESSDATA=session-value")
            XCTFail("Expected missing webpage playinfo payload")
        } catch let error as BiliAPIError {
            guard case .missingPayload = error else { return XCTFail("Unexpected API error: \(error)") }
        }
    }
    @MainActor func testFetchWebPagePlayInfoRejectsZeroByteStreamAndFullPage() async throws {
        RequestContractURLProtocol.install { request in Self.response(for: request, data: Data()) }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001",
            webPagePlayInfoStreamFetch: { _, _ in
                BiliWebPagePlayInfoStreamResult(
                    json: nil, fullPageData: nil, receivedByteCount: 0, expectedByteCount: nil, elapsedMilliseconds: 1)
            })
        do {
            _ = try await api.fetchWebPagePlayInfo(
                bvid: "BV1webpageEmpty", page: nil, referer: "https://www.bilibili.com/video/BV1webpageEmpty",
                cookieHeader: "SESSDATA=session-value")
            XCTFail("Expected empty webpage response")
        } catch let error as BiliAPIError {
            guard case .emptyData = error else { return XCTFail("Unexpected API error: \(error)") }
        }
    }
    @MainActor func testFetchWebPagePlayInfoFallsBackToFullPageAfterStreamError() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request, body: "<script>window.__playinfo__=\(Self.playableDASHResponse(quality: 80));</script>")
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001",
            webPagePlayInfoStreamFetch: { _, _ in throw URLError(.cannotConnectToHost) })
        let data = try await api.fetchWebPagePlayInfo(
            bvid: "BV1webpageFullFallback", page: 2, referer: "https://www.bilibili.com/video/BV1webpageFullFallback",
            cookieHeader: "SESSDATA=session-value")
        XCTAssertEqual(data.quality, 80)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.host, "www.bilibili.com")
        XCTAssertEqual(request.url?.path, "/video/BV1webpageFullFallback")
        XCTAssertEqual(Self.queryValue(named: "p", in: request), "2")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "SESSDATA=session-value")
    }
    @MainActor func testFetchPopularVideosBuildsPagedRequestAndDecodesItems() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "popular videos request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request, body: #"{"code":0,"data":{"list":[{"bvid":"BV1popular","aid":1001,"title":"热门视频"}]}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let videos = try await api.fetchPopularVideos(page: 3)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(videos.map(\.bvid), ["BV1popular"])
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/web-interface/popular")
        XCTAssertEqual(Self.queryValues(for: request), ["pn": "3", "ps": "20"])
    }
    @MainActor func testFetchVideoDetailBVIDCoalescesConcurrentRequests() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        let firstRequestStarted = expectation(description: "first video detail request started")
        let secondCallStarted = expectation(description: "second video detail call started")
        let responseGate = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/view" {
                firstRequestStarted.fulfill()
                _ = responseGate.wait(timeout: .now() + 5)
            }
            return Self.response(for: request, body: Self.videoItemResponse(bvid: "BV1detail", aid: 1002))
        }
        defer {
            responseGate.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let first = Task { try await api.fetchVideoDetail(bvid: "BV1detail") }
        await fulfillment(of: [firstRequestStarted], timeout: 2)
        let second = Task {
            secondCallStarted.fulfill()
            return try await api.fetchVideoDetail(bvid: "BV1detail")
        }
        await fulfillment(of: [secondCallStarted], timeout: 2)
        try await Task.sleep(for: .milliseconds(20))
        responseGate.signal()
        let details = try await [first.value, second.value]
        XCTAssertEqual(details.map(\.bvid), ["BV1detail", "BV1detail"])
        let requests = recorder.requests.filter { $0.url?.path == "/x/web-interface/view" }
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(Self.queryValues(for: request), ["bvid": "BV1detail"])
        XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "session-value")
    }
    @MainActor func testFetchVideoDetailAIDBuildsRequestAndDecodes() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "AID video detail request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: Self.videoItemResponse(bvid: "BV1aid", aid: 1003))
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let detail = try await api.fetchVideoDetail(aid: 1003)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(detail.bvid, "BV1aid")
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/web-interface/view")
        XCTAssertEqual(Self.queryValues(for: request), ["aid": "1003"])
    }
    @MainActor func testFetchVideoRelatedBuildsGuestScopedRequestAndDecodes() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "related videos request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request, body: #"{"code":0,"data":[{"bvid":"BV1related","aid":1004,"title":"相关推荐"}]}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", guestModeEnabled: true)
        let videos = try await api.fetchVideoRelated(bvid: "BV1source")
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(videos.map(\.bvid), ["BV1related"])
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/web-interface/archive/related")
        XCTAssertEqual(Self.queryValues(for: request), ["bvid": "BV1source", "pn": "1", "ps": "40"])
        let cookies = cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNotNil(cookies["buvid3"])
        XCTAssertNil(cookies["SESSDATA"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), BiliAPIClient.webUserAgent)
    }
    @MainActor func testFetchVideoRelatedSendsLoggedInCookieWhenNotInGuestMode() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "logged-in related videos request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request, body: #"{"code":0,"data":[{"bvid":"BV1relatedLogin","aid":1005,"title":"登录态相关推荐"}]}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", guestModeEnabled: false)
        let videos = try await api.fetchVideoRelated(bvid: "BV1sourceLogin")
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(videos.map(\.bvid), ["BV1relatedLogin"])
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/web-interface/archive/related")
        XCTAssertEqual(Self.queryValues(for: request), ["bvid": "BV1sourceLogin", "pn": "1", "ps": "40"])
        let cookies = cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(cookies["SESSDATA"], "session-value")
        XCTAssertEqual(cookies["DedeUserID"], "1001")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), BiliAPIClient.webUserAgent)
    }
    @MainActor func testFetchVideoShotNormalizesBVIDAndDecodesMetadata() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "video shot request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"img_x_len":10,"img_y_len":10,"img_x_size":160,"img_y_size":90,"image":["https://image.example.com/shot.jpg"],"index":[0,10]}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let metadata = try await api.fetchVideoShot(bvid: " BV1shot ", cid: 1005)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertTrue(metadata.isUsable)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/player/videoshot")
        XCTAssertEqual(Self.queryValues(for: request), ["bvid": "BV1shot", "cid": "1005", "index": "1"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com/video/BV1shot")
        XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "session-value")
    }
    @MainActor func testFetchDanmakuBuildsXMLRequestParsesAndUsesResourceCache() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        await DanmakuResourceCache.shared.clear()
        let requestExpectation = expectation(description: "XML danmaku request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request, body: #"<?xml version="1.0"?><i><d p="1.5,1,25,16777215,0,0,0,42">测试弹幕</d></i>"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let cid = 9_100_001
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", guestModeEnabled: true)
        let first = try await api.fetchDanmaku(cid: cid)
        let second = try await api.fetchDanmaku(cid: cid)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(first.map(\.text), ["测试弹幕"])
        XCTAssertEqual(second, first)
        XCTAssertEqual(recorder.requests.count, 1)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.host, "comment.bilibili.com")
        XCTAssertEqual(request.url?.path, "/\(cid).xml")
        XCTAssertNil(request.url?.query)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), BiliAPIClient.webUserAgent)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/xml,text/xml,*/*")
        XCTAssertEqual(request.cachePolicy, .returnCacheDataElseLoad)
        XCTAssertEqual(request.timeoutInterval, 8)
        let cookies = cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNotNil(cookies["buvid3"])
        XCTAssertNil(cookies["SESSDATA"])
        await DanmakuResourceCache.shared.clear()
    }
    @MainActor func testDanmakuPrefetchRetriesOnceWithoutAnotherPlaybackTick() async throws {
        let cid = 9_100_311
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if recorder.requests.count == 1 { return Self.response(for: request, statusCode: 503, data: Data()) }
            return Self.response(for: request, data: Self.protobufDanmakuSegmentData())
        }
        defer { RequestContractURLProtocol.reset() }
        let model = try makeDanmakuDetailModel(cid: cid)
        model.loadDanmakuSegment(cid: cid, segmentIndex: 2, generation: model.danmakuLoadGeneration)
        let load = try XCTUnwrap(model.danmakuSegmentTasks[2])
        await load.value
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertEqual(model.danmakuItems.map(\.id), ["\(cid)-seg2-42"])
    }
    @MainActor func testDanmakuBackSeekReloadsAnEvictedSegmentFromCache() async throws {
        let cid = 9_100_312
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, data: Self.protobufDanmakuSegmentData())
        }
        defer { RequestContractURLProtocol.reset() }
        let model = try makeDanmakuDetailModel(cid: cid)
        model.isDanmakuUnderPlaybackLoad = true
        model.scheduleDanmakuSegments(cid: cid, around: 0, force: false)
        let first = try XCTUnwrap(model.danmakuSegmentTasks[1])
        await first.value
        XCTAssertEqual(model.danmakuItems.map(\.id), ["\(cid)-seg1-42"])
        model.scheduleDanmakuSegments(cid: cid, around: 6 * 360 + 20, force: false)
        let later = try XCTUnwrap(model.danmakuSegmentTasks[7])
        await later.value
        XCTAssertNil(model.danmakuSegmentItems[1])
        model.scheduleDanmakuSegments(cid: cid, around: 0, force: false)
        let back = try XCTUnwrap(model.danmakuSegmentTasks[1])
        await back.value
        XCTAssertEqual(model.danmakuItems.map(\.id), ["\(cid)-seg1-42"])
        XCTAssertEqual(recorder.requests.count, 2)
    }
    @MainActor func testOverlappingDanmakuSegmentsPublishBothResultsAndPreserveSelfSentItem() async throws {
        let cid = 9_100_313
        let selfSent = DanmakuItem(
            id: "own", time: 366, mode: 1, fontSize: 25, color: 0xFF_FF_FF, text: "自己发送", isSelfSent: true)
        RequestContractURLProtocol.install { request in
            Self.response(for: request, data: Self.protobufDanmakuSegmentData())
        }
        defer { RequestContractURLProtocol.reset() }
        let model = try makeDanmakuDetailModel(cid: cid)
        // Repeat on warm cache too, where adjacent results often come back in the same turn.
        for _ in 0..<8 {
            model.resetDanmakuLoad(clearItems: true)
            model.loadDanmakuSegment(cid: cid, segmentIndex: 2, generation: model.danmakuLoadGeneration)
            model.loadDanmakuSegment(cid: cid, segmentIndex: 1, generation: model.danmakuLoadGeneration)
            model.insertSelfSentDanmaku(selfSent, cid: cid)
            let tasks = Array(model.danmakuSegmentTasks.values)
            for task in tasks { await task.value }
            XCTAssertEqual(Set(model.danmakuItems.map(\.id)), ["\(cid)-seg1-42", "\(cid)-seg2-42", "own"])
        }
    }
    @MainActor func testLateDanmakuSegmentDoesNotReenterWindowAfterDistantSeek() async throws {
        let cid = 9_100_314
        let entered = expectation(description: "old segment request starts")
        let release = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            if Self.queryValues(for: request)["segment_index"] == "1" {
                entered.fulfill()
                _ = release.wait(timeout: .now() + 3)
            }
            return Self.response(for: request, data: Self.protobufDanmakuSegmentData())
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let model = try makeDanmakuDetailModel(cid: cid)
        model.isDanmakuUnderPlaybackLoad = true
        model.scheduleDanmakuSegments(cid: cid, around: 0, force: false)
        let old = try XCTUnwrap(model.danmakuSegmentTasks[1])
        await fulfillment(of: [entered], timeout: 2)
        model.scheduleDanmakuSegments(cid: cid, around: 6 * 360 + 20, force: false)
        let latest = try XCTUnwrap(model.danmakuSegmentTasks[7])
        release.signal()
        await old.value
        await latest.value
        XCTAssertNil(model.danmakuSegmentItems[1])
        XCTAssertEqual(model.danmakuItems.map(\.id), ["\(cid)-seg7-42"])
    }
    @MainActor private func makeDanmakuDetailModel(cid: Int) throws -> VideoDetailViewModel {
        let api = try makeAPI(cookieHeader: "", configure: { _, libraryStore in libraryStore.setDanmakuEnabled(true) })
        let data = Data(#"{"bvid":"BV1xx411c7mD","title":"分段测试","duration":3000,"cid":\#(cid)}"#.utf8)
        let seed = try JSONDecoder.bili.decode(VideoItem.self, from: data)
        return VideoDetailViewModel(
            seedVideo: seed, api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore,
            sponsorBlockService: SponsorBlockService())
    }
    @MainActor func testFetchDanmakuSegmentNormalizesIndexBuildsProtobufRequestAndParses() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        await DanmakuResourceCache.shared.clear()
        let requestExpectation = expectation(description: "protobuf danmaku request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, data: Self.protobufDanmakuSegmentData())
        }
        defer { RequestContractURLProtocol.reset() }
        let cid = 9_100_002
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", guestModeEnabled: true)
        let items = try await api.fetchDanmakuSegment(cid: cid, segmentIndex: 0)
        let cachedItems = try await api.fetchDanmakuSegment(cid: cid, segmentIndex: 0)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(items.map(\.id), ["\(cid)-seg1-42"])
        XCTAssertEqual(items.map(\.text), ["分段弹幕"])
        XCTAssertEqual(items.first?.time, 1.5)
        XCTAssertEqual(cachedItems, items)
        XCTAssertEqual(recorder.requests.count, 1)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.host, "api.bilibili.com")
        XCTAssertEqual(request.url?.path, "/x/v2/dm/web/seg.so")
        XCTAssertEqual(Self.queryValues(for: request), ["type": "1", "oid": "\(cid)", "segment_index": "1"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), BiliAPIClient.webUserAgent)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/octet-stream,*/*")
        XCTAssertEqual(request.cachePolicy, .returnCacheDataElseLoad)
        XCTAssertEqual(request.timeoutInterval, 8)
        let cookies = cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNotNil(cookies["buvid3"])
        XCTAssertNil(cookies["SESSDATA"])
        await DanmakuResourceCache.shared.clear()
    }
    @MainActor func testFetchLiveRoomsBuildsAnonymousRequestAndDecodesFallbackRoomList() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "live recommendation request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"list":[{"roomid":31415,"title":"直播测试","uname":"主播","live_status":1}]}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001; buvid3=live-guest-buvid")
        let rooms = try await api.fetchLiveRooms(page: 3, refreshIndex: 7)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(rooms.map(\.roomID), [31_415])
        let request = try XCTUnwrap(recorder.request)
        let url = try XCTUnwrap(request.url)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(url.host, "api.live.bilibili.com")
        XCTAssertEqual(url.path, "/xlive/web-interface/v1/webMain/getMoreRecList")
        let query = Self.queryValues(in: components)
        XCTAssertEqual(query["platform"], "web")
        XCTAssertEqual(query["page"], "3")
        XCTAssertEqual(query["page_size"], "20")
        XCTAssertEqual(query["fresh_idx"], "7")
        XCTAssertEqual(query["fresh_type"], "3")
        XCTAssertNotNil(query["_"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://live.bilibili.com")
        XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["buvid3"], "live-guest-buvid")
        XCTAssertNil(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"])
    }
    @MainActor func testFetchLiveRoomInfoBuildsRoomScopedRequestAndDecodes() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "live room info request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"room_id":24680,"uid":1001,"title":"直播间","live_status":1,"online":12}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let info = try await api.fetchLiveRoomInfo(roomID: 24_680)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(info.roomID, 24_680)
        XCTAssertEqual(info.title, "直播间")
        let request = try XCTUnwrap(recorder.request)
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.host, "api.live.bilibili.com")
        XCTAssertEqual(url.path, "/room/v1/Room/get_info")
        XCTAssertEqual(Self.queryValues(for: request), ["room_id": "24680"])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://live.bilibili.com/24680")
    }
    @MainActor func testLiveFeedLoadsTheNextShortPageAndSkipsDuplicatePages() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            let ids: [Int]
            switch Self.queryValue(named: "page", in: request) {
            case "1", "2": ids = [701, 702]
            case "3": ids = [702, 703]
            default: ids = []
            }
            let rooms = ids.map { id in "{\"roomid\":\(id),\"title\":\"房间 \(id)\",\"uname\":\"主播 \(id)\"}" }.joined(
                separator: ",")
            return Self.response(for: request, body: "{\"code\":0,\"data\":{\"recommend_room_list\":[\(rooms)]}}")
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let model = LiveViewModel(api: api)
        await LiveFeedWarmCache.shared.store([])
        await model.loadInitial()
        XCTAssertEqual(model.rooms.map(\.id), [701, 702])
        XCTAssertTrue(model.hasMore)
        await model.loadMore()
        XCTAssertEqual(model.rooms.map(\.id), [701, 702, 703])
        await model.loadMore()
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(model.rooms.map(\.id), [701, 702, 703])
        XCTAssertEqual(recorder.requests.compactMap { Self.queryValue(named: "page", in: $0) }, ["1", "2", "3", "4"])
        await LiveFeedWarmCache.shared.store([])
    }
    @MainActor func testLiveFeedUsesAreaAndSubcategoryForPaginationAndRefresh() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path.hasSuffix("/Area/getList") == true {
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":[{"id":"2","name":"网游","list":[{"id":"86","parent_id":"2","name":"英雄联盟"}]}]}
                        """)
            }
            let page = Int(Self.queryValue(named: "page", in: request) ?? "") ?? 0
            let area = Int(Self.queryValue(named: "area_id", in: request) ?? "") ?? 0
            let id = 900 + area + page
            return Self.response(
                for: request, body: "{\"code\":0,\"data\":[{\"roomid\":\(id),\"title\":\"直播间\",\"uname\":\"UP 主\"}]}")
        }
        defer { RequestContractURLProtocol.reset() }
        let model = LiveViewModel(api: try makeAPI(cookieHeader: ""))
        await model.loadCategories()
        let group = try XCTUnwrap(model.categories.first)
        let child = try XCTUnwrap(group.children.first)
        model.selectCategory(LiveFeedCategory(parentID: group.id))
        await model.loadInitial()
        await model.loadMore()
        XCTAssertEqual(model.rooms.map(\.id), [901, 902])
        model.selectCategory(LiveFeedCategory(parentID: group.id, areaID: child.id))
        XCTAssertTrue(model.rooms.isEmpty)
        await model.loadInitial()
        XCTAssertEqual(model.rooms.map(\.id), [987])
        await model.refresh()
        XCTAssertEqual(model.rooms.map(\.id), [988])
        let roomRequests = recorder.requests.filter { $0.url?.path == "/room/v1/area/getRoomList" }
        XCTAssertEqual(
            roomRequests.compactMap { Self.queryValue(named: "parent_area_id", in: $0) }, ["2", "2", "2", "2"])
        XCTAssertEqual(roomRequests.compactMap { Self.queryValue(named: "area_id", in: $0) }, ["0", "0", "86", "86"])
        XCTAssertEqual(roomRequests.compactMap { Self.queryValue(named: "page", in: $0) }, ["1", "2", "1", "2"])
    }
    @MainActor func testFollowedLiveFeedSkipsOfflineRoomsAndClearsOnLogout() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            // The followed feed puts live rooms first. An offline tail ends pagination.
            return Self.response(for: request, body: """
                {"code":0,"data":{"totalPage":2,"live_count":1,"list":[
                    {"roomid":802,"title":"正在播","uname":"关注乙","live_status":1,"room_cover":"https://example.com/live.jpg"},
                    {"roomid":801,"title":"未开播","uname":"关注甲","live_status":0}
                ]}}
                """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let model = LiveViewModel(api: api, source: .followed)
        await model.loadInitial()
        XCTAssertEqual(model.rooms.map(\.id), [802])
        XCTAssertEqual(model.rooms.first?.displayCover, "https://example.com/live.jpg")
        XCTAssertFalse(model.hasMore)
        await model.loadMore()
        XCTAssertEqual(recorder.requests.compactMap { Self.queryValue(named: "page", in: $0) }, ["1"])
        XCTAssertTrue(recorder.requests.allSatisfy { $0.url?.path == "/xlive/web-ucenter/v1/xfetter/FeedList" })
        XCTAssertTrue(
            recorder.requests.allSatisfy { $0.value(forHTTPHeaderField: "Cookie")?.contains("DedeUserID=1001") == true }
        )
        try api.sessionStore.logout()
        XCTAssertTrue(model.requiresLogin)
        XCTAssertTrue(model.rooms.isEmpty)
        await model.refresh()
        XCTAssertEqual(recorder.requests.count, 1)
    }
    @MainActor func testFetchLiveStreamInfoBuildsWebAndAndroidRequestsAndDecodesCandidate() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "web and android live play requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            let platform = Self.queryValue(named: "platform", in: request)
            if platform == "web" {
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"playurl_info":{"playurl":{"stream":[],"g_qn_desc":[{"qn":10000,"desc":"原画"}]}}}}
                        """)
            }
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"playurl_info":{"playurl":{"stream":[{"protocol_name":"http_hls","format":[{"format_name":"fmp4","codec":[{"codec_name":"avc","current_qn":10000,"accept_qn":[10000],"base_url":"/live.m3u8","url_info":[{"host":"https://live.example.com","extra":"?token=android"}]}]}]}],"g_qn_desc":[{"qn":10000,"desc":"原画"}]}}}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let result = try await api.fetchLiveStreamInfo(roomID: 13_579, quality: 10_000)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(
            result.candidates.map(\.url.absoluteString), ["https://live.example.com/live.m3u8?token=android"])
        XCTAssertEqual(result.playableQualities.map(\.qn), [10_000])
        let requests = recorder.requests.filter { $0.url?.path == "/xlive/web-room/v2/index/getRoomPlayInfo" }
        XCTAssertEqual(requests.count, 2)
        let queriesByPlatform = Dictionary(
            uniqueKeysWithValues: requests.compactMap { request in
                Self.queryValue(named: "platform", in: request).map { ($0, Self.queryValues(for: request)) }
            })
        XCTAssertEqual(queriesByPlatform["web"]?["room_id"], "13579")
        XCTAssertEqual(queriesByPlatform["web"]?["protocol"], "0,1")
        XCTAssertEqual(queriesByPlatform["web"]?["format"], "0,1,2")
        XCTAssertEqual(queriesByPlatform["web"]?["codec"], "0,1")
        XCTAssertEqual(queriesByPlatform["web"]?["qn"], "10000")
        XCTAssertEqual(queriesByPlatform["android"]?["room_id"], "13579")
        XCTAssertEqual(queriesByPlatform["android"]?["protocol"], "0,1")
        XCTAssertEqual(queriesByPlatform["android"]?["format"], "0,1,2")
        XCTAssertEqual(queriesByPlatform["android"]?["codec"], "0")
        XCTAssertEqual(queriesByPlatform["android"]?["qn"], "10000")
    }
    @MainActor func testFetchLiveStreamInfoSkipsAndroidHedgeWhenWebRespondsQuickly() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "web live play request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"playurl_info":{"playurl":{"stream":[{"protocol_name":"http_hls","format":[{"format_name":"fmp4","codec":[{"codec_name":"hevc","current_qn":10000,"accept_qn":[10000],"base_url":"/live.m3u8","url_info":[{"host":"https://live.example.com","extra":"?token=web"}]}]}]}],"g_qn_desc":[{"qn":10000,"desc":"原画"}]}}}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let result = try await api.fetchLiveStreamInfo(roomID: 24_680, quality: 10_000)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(result.candidates.map(\.url.absoluteString), ["https://live.example.com/live.m3u8?token=web"])
        let requests = recorder.requests.filter { $0.url?.path == "/xlive/web-room/v2/index/getRoomPlayInfo" }
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(Self.queryValue(named: "platform", in: try XCTUnwrap(requests.first)), "web")
    }
    @MainActor func testFetchLiveDanmakuConnectionInfoUsesTransportSessionAndDecodesToken() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let requestExpectation = expectation(description: "live danmaku request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            guard request.url?.host == "api.live.bilibili.com" else {
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}
                        """)
            }
            requestExpectation.fulfill()
            return Self.response(
                for: request,
                body: """
                    {"code":0,"data":{"token":"live-token","host_list":[{"host":"broadcast.example.com","wss_port":443}]}}
                    """)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RequestContractURLProtocol.self]
        configuration.urlCache = nil
        let transportSession = URLSession(configuration: configuration)
        let info = try await api.fetchLiveDanmakuConnectionInfo(
            roomID: 97531, cookieHeader: "SESSDATA=transport-session", transportSession: transportSession)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(info.token, "live-token")
        XCTAssertEqual(info.hostList.first?.host, "broadcast.example.com")
        let request = try XCTUnwrap(recorder.requests.last(where: { $0.url?.host == "api.live.bilibili.com" }))
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.path, "/xlive/web-room/v1/index/getDanmuInfo")
        let query = Self.queryValues(for: request)
        XCTAssertEqual(query["id"], "97531")
        XCTAssertEqual(query["type"], "0")
        XCTAssertEqual(query["web_location"], "444.8")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cookie"), "SESSDATA=transport-session")
    }
    @MainActor func testHomeRecommendWebBuildsSignedPaginationAndLimitRequest() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            return Self.response(for: request, body: #"{"code":0,"data":{"item":[]}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", recommendSource: .web)
        let videos = try await api.fetchRecommendFeed(freshIndex: 9, limit: 99)
        XCTAssertTrue(videos.isEmpty)
        let request = try XCTUnwrap(
            recorder.requests.first(where: { $0.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" }))
        let query = Self.queryValues(for: request)
        XCTAssertEqual(query["fresh_idx"], "9")
        XCTAssertEqual(query["brush"], "9")
        XCTAssertEqual(query["fresh_idx_1h"], "9")
        XCTAssertEqual(query["fresh_type"], "4")
        XCTAssertEqual(query["ps"], "50")
        XCTAssertNotNil(query["w_rid"])
        XCTAssertNotNil(query["wts"])
    }
    @MainActor func testHomeRecommendAppGuestFallsBackToWebWithoutAccessKey() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/v2/feed/index": return Self.response(for: request, body: #"{"code":0,"data":{"item":[]}}"#)
            case "/x/web-interface/nav":
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            default: return Self.response(for: request, body: #"{"code":0,"data":{"item":[]}}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key",
            guestModeEnabled: true, recommendSource: .app)
        let videos = try await api.fetchRecommendFeed(freshIndex: 4, limit: 3)
        XCTAssertTrue(videos.isEmpty)
        let appRequests = recorder.requests.filter { $0.url?.path == "/x/v2/feed/index" }
        XCTAssertEqual(appRequests.count, 2)
        for request in appRequests {
            let query = Self.queryValues(for: request)
            XCTAssertEqual(query["idx"], "4")
            XCTAssertNil(query["ps"])
            XCTAssertNil(query["page_size"])
            XCTAssertNil(query["login_event"])
            XCTAssertNil(query["access_key"])
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Origin"))
            XCTAssertNil(request.value(forHTTPHeaderField: "Referer"))
            XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(request.value(forHTTPHeaderField: "buvid") ?? ""))
        }
        let primaryQuery = Self.queryValues(for: try XCTUnwrap(appRequests.first))
        XCTAssertEqual(primaryQuery["mobi_app"], "android_i")
        XCTAssertEqual(primaryQuery["build"], "8430300")
        XCTAssertEqual(primaryQuery["device"], "phone")
        XCTAssertEqual(primaryQuery["column"], "2")
        XCTAssertEqual(primaryQuery["flush"], "8")
        XCTAssertEqual(primaryQuery["guidance"], "1")
        XCTAssertEqual(primaryQuery["https_url_req"], "1")
        XCTAssertNotNil(recorder.requests.first(where: { $0.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" }))
    }
    @MainActor func testHomeRecommendAppReturnsPrimaryProfileResultWithoutWebFallback() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"item":[{"id":123,"bvid":"BV1HomeFeedTest","title":"推荐视频","goto":"av","idx":12}]}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key", recommendSource: .app)
        let videos = try await api.fetchRecommendFeed(freshIndex: 0, limit: 1)
        XCTAssertEqual(videos.map(\.bvid), ["BV1HomeFeedTest"])
        let appRequests = recorder.requests.filter { $0.url?.path == "/x/v2/feed/index" }
        XCTAssertEqual(appRequests.count, 1)
        let appRequest = try XCTUnwrap(appRequests.first)
        let appQuery = Self.queryValues(for: appRequest)
        XCTAssertEqual(appQuery["access_key"], "app-access-key")
        XCTAssertEqual(appQuery["mobi_app"], "android_i")
        XCTAssertEqual(appQuery["build"], "8430300")
        XCTAssertNil(appQuery["login_event"])
        XCTAssertNil(appQuery["ps"])
        XCTAssertNil(appRequest.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(appRequest.value(forHTTPHeaderField: "Origin"))
        XCTAssertNil(appRequest.value(forHTTPHeaderField: "Referer"))
        XCTAssertEqual(appRequest.value(forHTTPHeaderField: "x-bili-mid"), "1001")
        XCTAssertEqual(appRequest.value(forHTTPHeaderField: "x-bili-aurora-zone"), "sh001")
        XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(appRequest.value(forHTTPHeaderField: "buvid") ?? ""))
        XCTAssertNil(recorder.requests.first(where: { $0.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" }))
    }
    @MainActor func testHomeRecommendAppLoggedInWithoutAccessKeyAutomaticallyFallsBackToWeb() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"item":[{"id":789,"bvid":"BV1WebAccountFallback","title":"网页账号推荐","goto":"av"}]}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: nil, recommendSource: .app)
        let videos = try await api.fetchRecommendFeed(freshIndex: 0, limit: 1)
        XCTAssertEqual(videos.map(\.bvid), ["BV1WebAccountFallback"])
        XCTAssertTrue(recorder.requests.filter { $0.url?.path == "/x/v2/feed/index" }.isEmpty)
        let webRequest = try XCTUnwrap(
            recorder.requests.first(where: { $0.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" }))
        XCTAssertEqual(cookieValues(in: webRequest.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "session-value")
        XCTAssertEqual(HomeRecommendDiagnosticsStore.shared.snapshot.fallbackFromSource, .app)
        XCTAssertEqual(HomeRecommendDiagnosticsStore.shared.snapshot.fallbackReason, "missing-access-key")
    }
    @MainActor func testHomeRecommendAppAPIErrorsFallBackToWeb() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/v2/feed/index": return Self.response(for: request, body: #"{"code":-500,"message":"app failed"}"#)
            case "/x/web-interface/nav":
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            default:
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"item":[{"id":456,"bvid":"BV1HomeFallback","title":"网页兜底视频","goto":"av"}]}}"#
                )
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key", recommendSource: .app)
        let videos = try await api.fetchRecommendFeed(freshIndex: 5, limit: 2)
        XCTAssertEqual(videos.map(\.bvid), ["BV1HomeFallback"])
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/x/v2/feed/index" }.count, 2)
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" }.count, 1)
    }
    @MainActor func testHomeRecommendCoalescesConcurrentIdenticalRequests() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            Thread.sleep(forTimeInterval: 0.15)
            return Self.response(for: request, body: #"{"code":0,"data":{"item":[]}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", recommendSource: .web)
        async let first = api.fetchRecommendFeed(freshIndex: 6, limit: 8)
        async let second = api.fetchRecommendFeed(freshIndex: 6, limit: 8)
        let results = try await [first, second]
        XCTAssertEqual(results.map(\.count), [0, 0])
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" }.count, 1)
    }
    /// Issue #78: the portrait player's own stream (a fresh first page included) never resets or advances the home
    /// feed's app cursor.
    @MainActor func testPortraitRecommendStreamKeepsTheHomeAppCursor() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"item":[{"id":123,"bvid":"BV1PortraitFeedTest","title":"推荐视频","goto":"av","idx":12}]}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key", recommendSource: .app)
        await api.setHomeRecommendAppFeedIndex(42)
        let videos = try await api.fetchRecommendFeed(freshIndex: 0, limit: 1, cursorScope: .portraitFeed)
        XCTAssertEqual(videos.map(\.bvid), ["BV1PortraitFeedTest"])
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/x/v2/feed/index" }.count, 1)
        let homeCursor = await api.homeRecommendAppFeedIndex(defaulting: -1)
        XCTAssertEqual(homeCursor, 42, "the portrait stream must not reset or advance the home cursor")
        let portraitCursor = await api.homeRecommendAppFeedIndex(defaulting: -1, scope: .portraitFeed)
        XCTAssertNotEqual(portraitCursor, 42)
    }
    @MainActor func testVideoHistoryReportsWebHeartbeatBodyAndReferer() async throws {
        let requestExpectation = expectation(description: "history heartbeat request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: #"{"code":0,"data":null}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001; bili_jct=csrf-value; buvid3=buvid-value")
        try await api.reportVideoHistory(aid: 123, cid: 456, progress: 12.9, duration: 300.8, bvid: "  BV1TEST  ")
        await fulfillment(of: [requestExpectation], timeout: 2)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/click-interface/web/heartbeat")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com/video/BV1TEST")
        XCTAssertEqual(
            formValues(in: request),
            ["bvid": "BV1TEST", "cid": "456", "csrf": "csrf-value", "played_time": "12", "type": "3"])
        XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "session-value")
    }
    @MainActor func testPGCVideoHistoryHeartbeatReportsType4WithEpisodeAndSeasonID() async throws {
        let requestExpectation = expectation(description: "pgc history heartbeat request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: #"{"code":0,"data":null}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001; bili_jct=csrf-value; buvid3=buvid-value")
        try await api.reportVideoHistory(
            aid: 1157500000, cid: 3488000000, progress: 95, duration: 1248, bvid: "BV1PGCTest",
            pgcSeasonID: 48729, pgcEpisodeID: 1234567)
        await fulfillment(of: [requestExpectation], timeout: 2)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/click-interface/web/heartbeat")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com/bangumi/play/ep1234567")
        XCTAssertEqual(
            formValues(in: request),
            [
                "aid": "1157500000", "bvid": "BV1PGCTest", "cid": "3488000000", "csrf": "csrf-value",
                "epid": "1234567", "played_time": "95", "sid": "48729", "type": "4",
            ])
    }
    @MainActor func testRequireCSRFReturnsMainAccountToken() async throws {
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001; bili_jct=csrf-value")
        let csrf = try await api.requireCSRF()
        XCTAssertEqual(csrf, "csrf-value")
    }
    @MainActor func testRequireCSRFRejectsLoggedOutSession() async throws {
        let api = try makeAPI(cookieHeader: "")
        do {
            _ = try await api.requireCSRF()
            XCTFail("Expected missing login credential")
        } catch let error as BiliAPIError {
            guard case .missingSESSDATA = error else { return XCTFail("Unexpected API error: \(error)") }
        }
    }
    @MainActor func testRequireCSRFRejectsAuthenticatedSessionWithoutToken() async throws {
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        do {
            _ = try await api.requireCSRF()
            XCTFail("Expected missing CSRF token")
        } catch let error as BiliAPIError {
            guard case .missingCSRF = error else { return XCTFail("Unexpected API error: \(error)") }
        }
    }
    @MainActor func testVideoHistoryFallsBackFromHeartbeatToWebHistory() async throws {
        let requestExpectation = expectation(description: "history fallback requests captured")
        requestExpectation.expectedFulfillmentCount = 2
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            if request.url?.path == "/x/click-interface/web/heartbeat" {
                return Self.response(for: request, body: #"{"code":-1,"message":"heartbeat failed","data":null}"#)
            }
            return Self.response(for: request, body: #"{"code":0,"data":null}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001; bili_jct=csrf-value")
        try await api.reportVideoHistory(aid: 123, cid: 456, progress: 42, duration: 120)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertEqual(
            recorder.requests.map { $0.url?.path }, ["/x/click-interface/web/heartbeat", "/x/v2/history/report"])
        let request = try XCTUnwrap(recorder.requests.last)
        XCTAssertEqual(
            formValues(in: request),
            [
                "aid": "123", "cid": "456", "csrf": "csrf-value", "duration": "120", "ga": "1",
                "gaia_source": "web_normal", "progress": "42", "type": "3",
            ])
    }
    @MainActor func testVideoHistoryUsesSignedAppAccessKeyRouteWhenWebCredentialIsUnavailable() async throws {
        let requestExpectation = expectation(description: "app history request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, body: #"{"code":0,"data":null}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001; buvid3=buvid-value", accessKey: "app-access-key")
        try await api.reportVideoHistory(aid: 123, cid: 456, progress: 7, duration: 80)
        await fulfillment(of: [requestExpectation], timeout: 2)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/v2/history/report")
        XCTAssertEqual(request.value(forHTTPHeaderField: "app-key"), "android")
        let fields = formValues(in: request)
        XCTAssertEqual(fields["access_key"], "app-access-key")
        XCTAssertEqual(fields["aid"], "123")
        XCTAssertEqual(fields["cid"], "456")
        XCTAssertEqual(fields["duration"], "80")
        XCTAssertEqual(fields["gaia_source"], "app_normal")
        XCTAssertEqual(fields["progress"], "7")
        XCTAssertEqual(fields["type"], "3")
        XCTAssertNotNil(fields["sign"])
        XCTAssertNotNil(fields["ts"])
    }
    @MainActor func testOfficialVideoListenPlaylistBuildsCursorQualityAndSortRequest() async throws {
        let requestExpectation = expectation(description: "official listen playlist request captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            let responseMessage = Data([0x10, 0x01, 0x18, 0x01])
            return Self.response(for: request, data: BiliListenerPlaylistCodec.frame(responseMessage))
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001; buvid3=buvid-value", accessKey: "app-access-key")
        let page = try await api.fetchOfficialVideoListenPlaylist(
            aid: 123, cid: 456, cursor: "  cursor-token  ", sortOrder: .reverse)
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertTrue(page.reachedStart)
        XCTAssertTrue(page.reachedEnd)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.host, "app.bilibili.com")
        XCTAssertEqual(request.url?.path, BiliListenerPlaylistCodec.endpointPath)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "authorization"), "identify_v1 app-access-key")
        let expectedBody = try BiliListenerPlaylistCodec.encodeRequest(
            aid: 123, cid: 456, cursor: "cursor-token", sortOrder: .reverse)
        XCTAssertEqual(requestBodyData(from: request), BiliListenerPlaylistCodec.frame(expectedBody))
    }
    @MainActor func testOfficialVideoListenPlaylistRejectsInvalidAnchorBeforeRequest() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, data: Data())
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key")
        do {
            _ = try await api.fetchOfficialVideoListenPlaylist(aid: 123, cid: nil)
            XCTFail("Expected invalid anchor")
        } catch let error as BiliListenerPlaylistError { XCTAssertEqual(error, .invalidAnchor) }
        XCTAssertTrue(recorder.requests.isEmpty)
    }
    @MainActor func testOfficialVideoListenPlaylistRejectsMissingAccessKeyBeforeRequest() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, data: Data())
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001")
        do {
            _ = try await api.fetchOfficialVideoListenPlaylist(aid: 123, cid: 456)
            XCTFail("Expected missing access key")
        } catch let error as BiliListenerPlaylistError { XCTAssertEqual(error, .missingAccessKey) }
        XCTAssertTrue(recorder.requests.isEmpty)
    }
    @MainActor func testOfficialVideoListenPlaylistRejectsHTTPFailureAfterBuvidFallback() async throws {
        let requestExpectation = expectation(description: "official listen playlist HTTP failure captured")
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            requestExpectation.fulfill()
            return Self.response(for: request, statusCode: 503, data: Data())
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001; buvid4=buvid4-value", accessKey: "app-access-key")
        do {
            _ = try await api.fetchOfficialVideoListenPlaylist(aid: 123, cid: 456)
            XCTFail("Expected HTTP failure")
        } catch let error as BiliListenerPlaylistError { XCTAssertEqual(error, .invalidHTTPStatus(503)) }
        await fulfillment(of: [requestExpectation], timeout: 2)
        XCTAssertFalse(recorder.request?.value(forHTTPHeaderField: "buvid")?.isEmpty ?? true)
    }
    @MainActor func testOfficialVideoListenPlaylistRejectsBiliStatus() async throws {
        RequestContractURLProtocol.install { request in
            Self.response(
                for: request,
                headerFields: [
                    "Content-Type": "application/grpc", "bili-status-code": "7",
                    "bili-status-message": "permission%20denied",
                ], data: Data([0]))
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key")
        do {
            _ = try await api.fetchOfficialVideoListenPlaylist(aid: 123, cid: 456)
            XCTFail("Expected Bili status failure")
        } catch let error as BiliListenerPlaylistError { XCTAssertEqual(error, .grpcStatus(7, "permission denied")) }
    }
    @MainActor func testOfficialVideoListenPlaylistRejectsEmptyResponse() async throws {
        RequestContractURLProtocol.install { request in Self.response(for: request, data: Data()) }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=session-value; DedeUserID=1001", accessKey: "app-access-key")
        do {
            _ = try await api.fetchOfficialVideoListenPlaylist(aid: 123, cid: 456)
            XCTFail("Expected invalid response")
        } catch let error as BiliListenerPlaylistError { XCTAssertEqual(error, .invalidResponse) }
    }
    @MainActor func testRelatedStartupPackageWarmupJoinsPendingEarlyPlayURLPrefetch() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let preloadCenter = VideoPreloadCenter.shared
        await preloadCenter.clearPlayURLCache()
        let playURLStarted = expectation(description: "related play URL preload started")
        let playURLRequestCounter = RequestContractCounter()
        let responseGate = DispatchSemaphore(value: 0)
        let webpageGate = RequestContractAsyncGate()
        RequestContractURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            if request.url?.path == "/x/player/wbi/playurl" {
                if playURLRequestCounter.increment() == 1 { playURLStarted.fulfill() }
                _ = responseGate.wait(timeout: .now() + 2)
                return Self.response(for: request, body: Self.playableDASHResponse(quality: 80))
            }
            return Self.response(for: request, body: #"{"code":-404,"message":"unexpected"}"#)
        }
        defer {
            for _ in 0..<8 { responseGate.signal() }
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=session-value; DedeUserID=1001", playURLCache: PlayURLCache(),
            webPagePlayInfoStreamFetch: { _, _ in
                await webpageGate.wait()
                return BiliWebPagePlayInfoStreamResult(
                    json: Self.playableDASHResponse(quality: 80), fullPageData: nil, receivedByteCount: 128,
                    expectedByteCount: 128, elapsedMilliseconds: 1)
            })
        let video = VideoItem(
            bvid: "BV1relatedPending\(UUID().uuidString)", aid: 1, title: "Related pending preload", pic: nil,
            desc: nil, duration: 120, pubdate: nil, owner: nil, stat: nil, cid: 24_686, pages: nil, dimension: nil)
        let earlyDisposition = await preloadCenter.preloadRelatedPlayURLAfterFirstFrame(
            video, api: api, preferredQuality: 80)
        await fulfillment(of: [playURLStarted], timeout: 2)
        let warmupDisposition = await preloadCenter.preloadRelatedStartupPackageAfterFirstFrame(
            video, preferredQuality: 80)
        XCTAssertEqual(earlyDisposition, .started)
        XCTAssertEqual(warmupDisposition, .joined)
        for _ in 0..<8 { responseGate.signal() }
        await webpageGate.release()
        _ = await preloadCenter.pendingPlayURL(
            for: video.bvid, cid: 24_686, page: nil, preferredQuality: 80, maximumPendingWait: 2_000_000_000)
        await preloadCenter.cancelAll()
    }
    @MainActor func testRecommendationFeedbackMapsServerReasonsAndCancellationWithSignedMainAccount() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":null}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", accessKey: "main-access-key")
        let metadata = try XCTUnwrap(HomeFeedbackTestData.video().recommendationFeedback)
        for kind in [RecommendationFeedbackKind.dislike, .feedback] {
            for cancel in [false, true] {
                let reason = try XCTUnwrap(metadata.reasons(for: kind).first)
                try await api.submitRecommendationFeedback(
                    metadata: metadata, kind: kind, reason: reason, cancel: cancel)
                let request = try XCTUnwrap(recorder.request)
                let query = Self.queryValues(for: request)
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.url?.host, "app.bilibili.com")
                XCTAssertEqual(request.url?.path, cancel ? "/x/feed/dislike/cancel" : "/x/feed/dislike")
                XCTAssertEqual(query["goto"], "av")
                XCTAssertEqual(query["id"], "1001")
                XCTAssertEqual(query[kind.requestKey], String(reason.id!))
                XCTAssertNil(query[kind == .dislike ? "feedback_id" : "reason_id"])
                XCTAssertEqual(query["access_key"], "main-access-key")
                XCTAssertEqual(query["appkey"], BiliAppSigner.Profile.androidHD.appKey)
                XCTAssertEqual(query["build"], BiliAppSigner.Profile.androidLogin.build)
                XCTAssertEqual(query["mobi_app"], "android_i")
                XCTAssertEqual(query["platform"], "android")
                XCTAssertEqual(query["device"], "phone")
                XCTAssertEqual(query["mid"], "123")
                XCTAssertEqual(query["rid"], "21")
                XCTAssertEqual(query["tag_id"], "12345")
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Origin"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Referer"))
                XCTAssertEqual(request.value(forHTTPHeaderField: "env"), "prod")
                XCTAssertEqual(request.value(forHTTPHeaderField: "app-key"), "android64")
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-bili-mid"), "1001")
                XCTAssertEqual(
                    request.value(forHTTPHeaderField: "x-bili-aurora-eid"),
                    BiliRiskControlIdentity.auroraEid(for: "1001"))
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-bili-aurora-zone"), "sh001")
                XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(request.value(forHTTPHeaderField: "buvid") ?? ""))
                var unsigned = query
                unsigned.removeValue(forKey: "sign")
                let timestamp = try XCTUnwrap(query["ts"].flatMap(Int.init))
                XCTAssertEqual(
                    query["sign"], BiliAppSigner.sign(unsigned, profile: .androidHD, timestamp: timestamp)["sign"])
                XCTAssertNotNil(query["ts"])
                XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            }
        }
    }
    @MainActor func testRecommendationFeedbackGuestAndMissingAccessKeyNeverSendRequest() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        let metadata = try XCTUnwrap(HomeFeedbackTestData.video().recommendationFeedback)
        let reason = try XCTUnwrap(metadata.reasons(for: .dislike).first)
        for (key, guest) in [(Optional<String>.none, false), ("main-access-key", true)] {
            let api = try makeAPI(
                cookieHeader: "SESSDATA=main; DedeUserID=1001", accessKey: key, guestModeEnabled: guest)
            do {
                try await api.submitRecommendationFeedback(metadata: metadata, kind: .dislike, reason: reason)
                XCTFail("Anonymous feedback must be rejected")
            } catch {}
        }
        XCTAssertNil(recorder.request)
    }
    @MainActor func testHomeColdStartRestoresSnapshotImmediatelyThenUpgradesToFreshRecommendationsWhenUnscrolled()
        async throws
    {
        let entered = expectation(description: "Fresh recommendations requested")
        let release = DispatchSemaphore(value: 0)
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            entered.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"item":[{"id":123,"bvid":"BV1HomeFresh","title":"新推荐","goto":"av","idx":12}]}}"#
            )
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=test; DedeUserID=\(Int.random(in: 100_000_000...999_999_999))",
            accessKey: "app-access-key", recommendSource: .app)
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let snapshotURL = HomeFeedSnapshotCache.snapshotURL(
            mode: .recommend, guestModeEnabled: false, recommendSource: .app,
            accountIdentityKey: api.sessionStore.recommendCacheIdentityKey(guestModeEnabled: false))
        defer { try? FileManager.default.removeItem(at: snapshotURL) }
        model.snapshotCoordinator.save(videos: [try HomeFeedbackTestData.video()], mode: .recommend)
        let restored = await model.snapshotCoordinator.load(mode: .recommend)
        XCTAssertFalse(try XCTUnwrap(restored).videos.isEmpty)
        let load = Task { await model.loadInitial() }
        await fulfillment(of: [entered], timeout: 3)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(
            model.videos.isEmpty,
            "Cold start must show skeleton placeholders instead of restoring previous disk snapshot")
        XCTAssertEqual(model.state, .loading)
        XCTAssertTrue(model.isRefreshing)
        XCTAssertTrue(model.isBackgroundColdStartRefreshing)
        release.signal()
        await load.value
        XCTAssertEqual(model.videos.map(\.bvid), ["BV1HomeFresh"])
        XCTAssertEqual(model.pendingColdStartFreshCount, 0)
        XCTAssertEqual(model.state, .loaded)
        XCTAssertFalse(model.isBackgroundColdStartRefreshing)
        await model.loadInitial()  // Returning from another page reuses the current model.
        XCTAssertEqual(model.videos.map(\.bvid), ["BV1HomeFresh"])
        XCTAssertEqual(recorder.requests.count, 1)
    }
    @MainActor func testHomeColdStartStagesFreshRecommendationsBehindBannerAfterUserScrolls() async throws {
        // Scroll-safe banner helper remains functional when fresh recommendations arrive during an active feed session.
        let api = try makeAPI(
            cookieHeader: "SESSDATA=test; DedeUserID=\(Int.random(in: 100_000_000...999_999_999))",
            accessKey: "app-access-key", recommendSource: .app)
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let cachedVideo = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"id":1,"bvid":"BV1","title":"旧缓存"}"#.utf8))
        let freshVideo = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"id":123,"bvid":"BV1HomeFresh","title":"新推荐"}"#.utf8))
        model.updateFeed([cachedVideo])
        model.isDisplayingColdStartSnapshot = true
        model.setBackgroundColdStartRefreshing(true)
        model.markColdStartScrollInteractionIfNeeded()
        model.stagePendingColdStartFreshVideos([freshVideo])
        XCTAssertEqual(
            model.videos.map(\.bvid), ["BV1"], "Scrolling users must not have cards replaced underneath them")
        XCTAssertEqual(model.pendingColdStartFreshCount, 1)
        XCTAssertEqual(model.pendingColdStartFreshVideos.map(\.bvid), ["BV1HomeFresh"])
        model.applyPendingColdStartFreshVideos()
        XCTAssertEqual(model.videos.map(\.bvid), ["BV1HomeFresh", "BV1"])
        XCTAssertEqual(model.lastSeenMarkerIndex, 1)
        XCTAssertEqual(model.pendingColdStartFreshCount, 0)
    }
    @MainActor func testHomeColdStartKeepsRestoredSnapshotWhenInitialNetworkRequestFails() async throws {
        let entered = expectation(description: "Initial network request started")
        let release = DispatchSemaphore(value: 0)
        let attempts = RequestContractCounter()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            guard request.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" else {
                // Other tests can still be finishing background detail loads.
                // They must not fulfil or contribute to this request's gate.
                return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
            }
            recorder.record(request)
            // Gate only the first attempt; normal retries must not over-fulfill.
            if attempts.increment() == 1 {
                entered.fulfill()
                _ = release.wait(timeout: .now() + 5)
            }
            throw URLError(.notConnectedToInternet)
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=\(Int.random(in: 100_000_000...999_999_999))")
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let snapshotURL = HomeFeedSnapshotCache.snapshotURL(
            mode: .recommend, guestModeEnabled: false, recommendSource: .web,
            accountIdentityKey: api.sessionStore.recommendCacheIdentityKey(guestModeEnabled: false))
        defer { try? FileManager.default.removeItem(at: snapshotURL) }
        model.snapshotCoordinator.save(videos: [try HomeFeedbackTestData.video()], mode: .recommend)
        let load = Task { await model.loadInitial() }
        await fulfillment(of: [entered], timeout: 3)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(model.videos.isEmpty)
        XCTAssertEqual(model.state, .loading)
        release.signal()
        await load.value
        XCTAssertTrue(model.videos.isEmpty)
        if case .failed = model.state {
            // Expected failure state when initial cold-start fetch fails without flashing stale snapshot.
        } else { XCTFail("Expected failed state, got \(model.state)") }
        XCTAssertEqual(recorder.requests.count, BiliNetworkRetryPolicy.api.attempts)
    }
    @MainActor func testHomeColdStartKeepsSkeletonWhenNoSnapshotExists() async throws {
        let entered = expectation(description: "Fresh recommendations requested")
        let release = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            entered.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"item":[{"id":123,"bvid":"BV1HomeFresh","title":"新推荐","goto":"av","idx":12}]}}"#
            )
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=test; DedeUserID=\(Int.random(in: 100_000_000...999_999_999))",
            accessKey: "app-access-key", recommendSource: .app)
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let load = Task { await model.loadInitial() }
        await fulfillment(of: [entered], timeout: 3)
        XCTAssertTrue(model.videos.isEmpty)
        XCTAssertEqual(model.state, .loading)
        release.signal()
        await load.value
        XCTAssertEqual(model.videos.map(\.bvid), ["BV1HomeFresh"])
        XCTAssertEqual(model.state, .loaded)
    }
    @MainActor func testHomeFeedbackSuccessRemovesOnlyCurrentVideoAndRejectsInFlightReinsertion() async throws {
        RequestContractURLProtocol.install { request in Self.response(for: request, body: #"{"code":0}"#) }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", accessKey: "main-access-key")
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let videos = try [
            HomeFeedbackTestData.video(id: 1), HomeFeedbackTestData.video(id: 2, mid: 456),
            HomeFeedbackTestData.video(id: 3),
        ]
        model.updateFeed(videos)
        model.updateLastSeenMarkerIndex(2)
        let reason = try XCTUnwrap(videos[0].recommendationFeedback?.reasons(for: .dislike).first)
        await model.performRecommendationFeedback(video: videos[0], kind: .dislike, reason: reason)
        XCTAssertEqual(model.videos.map(\.id), ["BV2", "BV3"])
        XCTAssertEqual(model.lastSeenMarkerIndex, 1)
        XCTAssertEqual(model.recommendationFeedbackNotice, .success(reason.toast!))
        XCTAssertTrue(api.libraryStore.blockedHomeRecommendationUPMIDs.isEmpty)
        model.updateFeed(videos)  // Response started before feedback completed.
        XCTAssertEqual(model.videos.map(\.id), ["BV2", "BV3"])
        XCTAssertFalse(model.isSubmittingRecommendationFeedback)
        let relaunchedModel = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        relaunchedModel.updateFeed(videos)
        XCTAssertEqual(relaunchedModel.videos.map(\.id), ["BV2", "BV3"])
    }
    @MainActor func testHomeFeedbackAndRemoteBlockFailureDoNotMutateFeedOrBlocks() async throws {
        RequestContractURLProtocol.install { request in
            Self.response(for: request, body: #"{"code":-400,"message":"操作失败"}"#)
        }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main; DedeUserID=1001; bili_jct=csrf", accessKey: "main-access-key")
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let video = try HomeFeedbackTestData.video()
        model.updateFeed([video])
        let reason = try XCTUnwrap(video.recommendationFeedback?.reasons(for: .dislike).first)
        await model.performRecommendationFeedback(video: video, kind: .dislike, reason: reason)
        XCTAssertEqual(model.videos, [video])
        XCTAssertTrue(model.hiddenRecommendationIDs.isEmpty)
        await model.blockRecommendationUP(try XCTUnwrap(video.owner), synchronize: true)
        XCTAssertEqual(model.videos, [video])
        XCTAssertTrue(api.libraryStore.blockedHomeRecommendationUPMIDs.isEmpty)
        XCTAssertTrue(model.recommendationFeedbackNotice?.message.contains("失败") == true)
    }
    @MainActor func testLocalBlockPrunesRecommendationRowsRetainedFeedAndFutureResponses() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        let api = try makeAPI(cookieHeader: "")
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let videos = try [
            HomeFeedbackTestData.video(id: 1), HomeFeedbackTestData.video(id: 2, mid: 456),
            HomeFeedbackTestData.video(id: 3),
        ]
        model.updateFeed(videos)
        model.retainedRecommendVideos = videos
        model.retainedRecommendLastSeenMarkerIndex = 2
        api.libraryStore.blockHomeRecommendationUP(mid: 123)
        XCTAssertEqual(model.retainedRecommendVideos.map(\.id), ["BV2"])
        XCTAssertEqual(model.retainedRecommendLastSeenMarkerIndex, 1)
        XCTAssertEqual(model.videos.map(\.id), ["BV2"])
        model.updateFeed(videos)
        XCTAssertEqual(model.videos.map(\.id), ["BV2"])
        api.libraryStore.unblockHomeRecommendationUP(mid: 123)
        model.updateFeed(videos)
        await model.blockRecommendationUP(try XCTUnwrap(videos[0].owner), synchronize: false)
        XCTAssertEqual(model.videos.map(\.id), ["BV2"])
        XCTAssertNil(recorder.request)
        model.mode = .popular
        model.updateFeed(videos)
        XCTAssertEqual(model.videos, videos)
        model.mode = .recommend
        model.updateFeed(videos)
        XCTAssertEqual(model.videos.map(\.id), ["BV2"])
        XCTAssertTrue(api.libraryStore.containsBlockedHomeRecommendationUP(mid: 123))
    }
    @MainActor func testRemoteBlockReusesRelationAPIAndPersistsOnlyAfterSuccess() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001; bili_jct=csrf")
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let video = try HomeFeedbackTestData.video()
        model.updateFeed([video])
        XCTAssertTrue(model.canSynchronizeRecommendationBlock)
        await model.blockRecommendationUP(try XCTUnwrap(video.owner), synchronize: true)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/relation/modify")
        XCTAssertEqual(request.httpMethod, "POST")
        let form = formValues(in: request)
        XCTAssertEqual(form["fid"], "123")
        XCTAssertEqual(form["act"], "5")
        XCTAssertEqual(form["re_src"], "11")
        XCTAssertEqual(form["csrf"], "csrf")
        XCTAssertTrue(api.libraryStore.containsBlockedHomeRecommendationUP(mid: 123))
        XCTAssertTrue(model.videos.isEmpty)
    }
    @MainActor func testRemoteBlockSupportsExistingSignedAppAccessKeyFallback() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", accessKey: "main-access-key")
        try await api.blockUploader(mid: 123)
        let form = formValues(in: try XCTUnwrap(recorder.request))
        XCTAssertEqual(form["access_key"], "main-access-key")
        XCTAssertEqual(form["act"], "5")
        XCTAssertEqual(form["fid"], "123")
        XCTAssertNotNil(form["sign"])
        XCTAssertNil(form["csrf"])
    }
    @MainActor func testHomeFeedbackUndoCancelsRemoteDislikeAndRestoresVideoAndMarker() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", accessKey: "main-access-key")
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let videos = try [
            HomeFeedbackTestData.video(id: 1), HomeFeedbackTestData.video(id: 2, mid: 456),
            HomeFeedbackTestData.video(id: 3),
        ]
        model.updateFeed(videos)
        model.retainedRecommendVideos = videos
        model.updateLastSeenMarkerIndex(2)
        model.retainedRecommendLastSeenMarkerIndex = 2
        let reason = try XCTUnwrap(videos[0].recommendationFeedback?.reasons(for: .dislike).first)
        await model.performRecommendationFeedback(video: videos[0], kind: .dislike, reason: reason)
        XCTAssertTrue(model.canUndoRecommendationFeedback)
        XCTAssertEqual(model.videos.map(\.id), ["BV2", "BV3"])
        XCTAssertEqual(model.lastSeenMarkerIndex, 1)
        await model.undoLastRecommendationFeedback()
        XCTAssertEqual(recorder.requests.compactMap { $0.url?.path }, ["/x/feed/dislike", "/x/feed/dislike/cancel"])
        XCTAssertFalse(model.canUndoRecommendationFeedback)
        XCTAssertNil(model.recommendationFeedbackNotice)
        XCTAssertTrue(model.hiddenRecommendationIDs.isEmpty)
        XCTAssertEqual(model.videos.map(\.id), ["BV1", "BV2", "BV3"])
        XCTAssertEqual(model.retainedRecommendVideos.map(\.id), ["BV1", "BV2", "BV3"])
        XCTAssertEqual(model.lastSeenMarkerIndex, 2)
        XCTAssertEqual(model.retainedRecommendLastSeenMarkerIndex, 2)
        let relaunchedAfterUndo = HomeViewModel(
            api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        relaunchedAfterUndo.updateFeed(videos)
        XCTAssertEqual(relaunchedAfterUndo.videos.map(\.id), ["BV1", "BV2", "BV3"])
    }
    @MainActor func testFallbackVideoDislikeUsesPureAppSignedPostAndSupportsUndo() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":null}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", accessKey: "main-access-key")
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let webVideo = try XCTUnwrap(
            JSONDecoder.bili.decode(
                RecommendFeedItem.self,
                from: Data(#"{"id":5555,"bvid":"BV1WebDislike","title":"网页视频","owner":{"mid":321,"name":"WebUP"}}"#.utf8)
            ).asVideoItem())
        let otherVideo = try HomeFeedbackTestData.video(id: 2, mid: 456)
        model.updateFeed([webVideo, otherVideo])

        await model.performFallbackVideoDislike(video: webVideo)
        XCTAssertEqual(model.videos.map(\.id), ["BV2"])
        XCTAssertTrue(model.canUndoRecommendationFeedback)
        let dislikeReq = try XCTUnwrap(recorder.requests.last)
        XCTAssertEqual(dislikeReq.httpMethod, "POST")
        XCTAssertEqual(dislikeReq.url?.host, "app.bilibili.com")
        XCTAssertEqual(dislikeReq.url?.path, "/x/v2/view/dislike")
        let dislikeForm = formValues(in: dislikeReq)
        XCTAssertEqual(dislikeForm["aid"], "5555")
        XCTAssertEqual(dislikeForm["dislike"], "0")
        XCTAssertEqual(dislikeForm["access_key"], "main-access-key")
        XCTAssertEqual(dislikeForm["appkey"], BiliAppSigner.Profile.androidHD.appKey)
        XCTAssertNotNil(dislikeForm["sign"])
        XCTAssertNil(dislikeReq.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(dislikeReq.value(forHTTPHeaderField: "Origin"))
        XCTAssertNil(dislikeReq.value(forHTTPHeaderField: "Referer"))
        XCTAssertEqual(dislikeReq.value(forHTTPHeaderField: "app-key"), "android64")
        XCTAssertEqual(dislikeReq.value(forHTTPHeaderField: "x-bili-mid"), "1001")
        XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(dislikeReq.value(forHTTPHeaderField: "buvid") ?? ""))

        let relaunched = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        relaunched.updateFeed([webVideo, otherVideo])
        XCTAssertEqual(relaunched.videos.map(\.id), ["BV2"])

        await model.undoLastRecommendationFeedback()
        let cancelReq = try XCTUnwrap(recorder.requests.last)
        XCTAssertEqual(cancelReq.url?.path, "/x/v2/view/dislike")
        XCTAssertEqual(formValues(in: cancelReq)["dislike"], "1")
        XCTAssertEqual(model.videos.map(\.id), ["BV1WebDislike", "BV2"])
    }
    @MainActor func testLocalHideWithoutAccessKeyPersistsAndShowsLoginHintWithUndo() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", accessKey: nil)
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let videos = try [HomeFeedbackTestData.video(id: 1), HomeFeedbackTestData.video(id: 2, mid: 456)]
        model.updateFeed(videos)
        model.hideRecommendationLocally(video: videos[0])
        XCTAssertTrue(recorder.requests.isEmpty)
        XCTAssertEqual(model.videos.map(\.id), ["BV2"])
        XCTAssertTrue(model.recommendationFeedbackNotice?.message.contains("短信/扫码登录") == true)
        let relaunched = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        relaunched.updateFeed(videos)
        XCTAssertEqual(relaunched.videos.map(\.id), ["BV2"])
        await model.undoLastRecommendationFeedback()
        XCTAssertEqual(model.videos.map(\.id), ["BV1", "BV2"])
    }
    @MainActor func testUploaderAndRegionDislikeReasonsApplySoftFiltersAndRestoreAllOnUndo() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":null}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", accessKey: "main-access-key")
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let json1 = """
            {"id":9001,"param":"1001","bvid":"BV1","card_goto":"av","goto":"av","title":"视频1","owner":{"mid":123,"name":"UP123"},
             "args":{"up_id":123,"up_name":"UP123","rid":21,"rname":"日常","tid":888},
             "three_point_v2":[{"type":"dislike","reasons":[{"id":4,"name":"UP主:UP123","toast":"将减少该UP推荐"},{"id":12,"name":"分区:日常","toast":"将减少日常推荐"}]}]}
            """
        let v1 = try XCTUnwrap(JSONDecoder.bili.decode(RecommendFeedItem.self, from: Data(json1.utf8)).asVideoItem())
        let v2 = try HomeFeedbackTestData.video(id: 2, mid: 123, rid: 99, tid: 777)
        let v3 = try HomeFeedbackTestData.video(id: 3, mid: 456, rid: 21, tid: 666)
        let v4 = try HomeFeedbackTestData.video(id: 4, mid: 789, rid: 88, tid: 555)
        let all = [v1, v2, v3, v4]
        model.updateFeed(all)

        let upReason = try XCTUnwrap(v1.recommendationFeedback?.reasons(for: .dislike).first(where: { $0.id == 4 }))
        await model.performRecommendationFeedback(video: v1, kind: .dislike, reason: upReason)
        XCTAssertEqual(model.videos.map(\.id), ["BV3", "BV4"])
        XCTAssertTrue(api.libraryStore.blockedHomeRecommendationUPMIDs.isEmpty)
        let relaunchedAfterUP = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        relaunchedAfterUP.updateFeed(all)
        XCTAssertEqual(relaunchedAfterUP.videos.map(\.id), ["BV3", "BV4"])
        await model.undoLastRecommendationFeedback()
        XCTAssertEqual(model.videos.map(\.id), ["BV1", "BV2", "BV3", "BV4"])

        let regionReason = try XCTUnwrap(v1.recommendationFeedback?.reasons(for: .dislike).first(where: { $0.id == 12 }))
        await model.performRecommendationFeedback(video: v1, kind: .dislike, reason: regionReason)
        XCTAssertEqual(model.videos.map(\.id), ["BV2", "BV4"])
        await model.undoLastRecommendationFeedback()
        XCTAssertEqual(model.videos.map(\.id), ["BV1", "BV2", "BV3", "BV4"])
    }
    @MainActor func testAppAccessKeyRefreshFlowChecksOAuthRefreshesConfirmsAndPersistsNewSession() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/passport-login/oauth2/info":
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"mid":1001,"access_token":"old-ak","expires_in":259200}}"#)
            case "/x/passport-login/oauth2/refresh_token":
                return Self.response(
                    for: request,
                    body: """
                        {"code":0,"data":{"status":0,"token_info":{"access_token":"new-ak","refresh_token":"new-rt","expires_in":2592000},
                        "cookie_info":{"cookies":[{"name":"SESSDATA","value":"new-sess"},{"name":"bili_jct","value":"new-csrf"},{"name":"DedeUserID","value":"1001"}]}}}
                        """)
            case "/x/passport-login/confirm/refresh":
                return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
            default:
                return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=old-sess; DedeUserID=1001; bili_jct=old-csrf", accessKey: "old-ak")
        try api.sessionStore.saveLoginCookies(
            [
                "SESSDATA": "old-sess", "DedeUserID": "1001", "bili_jct": "old-csrf",
                "access_key": "old-ak", "refresh_token": "old-rt",
            ],
            credentialKind: .appSMS)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        await api.ensureAppAccessKeyFreshIfNeeded(now: now)
        XCTAssertEqual(
            recorder.requests.compactMap { $0.url?.path },
            [
                "/x/passport-login/oauth2/info",
                "/x/passport-login/oauth2/refresh_token",
                "/x/passport-login/confirm/refresh",
            ])
        for req in recorder.requests {
            XCTAssertEqual(req.url?.host, "passport.bilibili.com")
            XCTAssertNil(req.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(req.value(forHTTPHeaderField: "Origin"))
            XCTAssertNil(req.value(forHTTPHeaderField: "Referer"))
            XCTAssertTrue(BiliRiskControlIdentity.isValidAppBuvid(req.value(forHTTPHeaderField: "buvid") ?? ""))
        }
        XCTAssertEqual(api.sessionStore.accessKey, "new-ak")
        XCTAssertEqual(api.sessionStore.sessdata, "new-sess")
        let meta = try XCTUnwrap(api.sessionStore.appTokenMetadata())
        XCTAssertEqual(meta.refreshToken, "new-rt")
        XCTAssertEqual(meta.expiresAt, Int(now.timeIntervalSince1970) + 2_592_000)
    }
    @MainActor func testAppAccessKeyInvalidatedWithoutRefreshTokenClearsDeadKeyAndRoutesRecommendToWeb() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/passport-login/oauth2/info":
                return Self.response(for: request, body: #"{"code":-101,"message":"账号未登录"}"#)
            case "/x/web-interface/nav":
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            default:
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"item":[{"id":999,"bvid":"BV1WebAfterDeadKey","title":"网页回退","goto":"av"}]}}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=valid-web-sess; DedeUserID=1001", accessKey: "dead-ak", recommendSource: .app)
        await api.ensureAppAccessKeyFreshIfNeeded()
        XCTAssertNil(api.sessionStore.accessKey)
        XCTAssertTrue(api.sessionStore.isLoggedIn)

        let videos = try await api.fetchRecommendFeed(freshIndex: 0, limit: 1)
        XCTAssertEqual(videos.map(\.bvid), ["BV1WebAfterDeadKey"])
        XCTAssertTrue(recorder.requests.filter { $0.url?.path == "/x/v2/feed/index" }.isEmpty)
        XCTAssertEqual(recorder.requests.filter { $0.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" }.count, 1)
    }
    @MainActor func testDesktopRecommendSourceUsesOfficialWindowsClientV1WBIParams() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/web-interface/nav" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            }
            return Self.response(
                for: request,
                body: #"{"code":0,"data":{"item":[{"id":301,"bvid":"BV1DesktopTest","title":"桌面端推荐","goto":"av"}]}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=desktop-sess; DedeUserID=1001", accessKey: nil, recommendSource: .desktop)
        _ = try await api.fetchRecommendFeed(freshIndex: 0, limit: nil, isPullRefresh: true)
        _ = try await api.fetchRecommendFeed(freshIndex: 1, limit: nil, isPullRefresh: true)
        _ = try await api.fetchRecommendFeed(freshIndex: 2, limit: nil, isPullRefresh: false)
        let rcmdRequests = recorder.requests.filter { $0.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" }
        XCTAssertEqual(rcmdRequests.count, 3)
        let q0 = Self.queryValues(for: rcmdRequests[0])
        let q1 = Self.queryValues(for: rcmdRequests[1])
        let q2 = Self.queryValues(for: rcmdRequests[2])
        XCTAssertEqual(q0["plat"], "1")
        XCTAssertEqual(q0["feed_version"], "V1")
        XCTAssertEqual(q0["ps"], "30")
        XCTAssertEqual(q0["fresh_type"], "0")
        XCTAssertEqual(q0["x_num"], "3")
        XCTAssertEqual(q0["y_num"], "4")
        XCTAssertEqual(q0["pc_wx_install"], "0")
        XCTAssertEqual(q0["pc_wx_gm_install"], "0")
        XCTAssertNotNil(q0["w_rid"])
        XCTAssertEqual(q1["fresh_type"], "3")
        XCTAssertEqual(q2["fresh_type"], "4")
        XCTAssertEqual(HomeRecommendDiagnosticsStore.shared.snapshot.source, .desktop)
        XCTAssertEqual(HomeRecommendDiagnosticsStore.shared.snapshot.profile, "desktop-wbi")
    }
    @MainActor func testMultiAccountRecommendPurposeRoutesFeedDislikeAndFeedbackToSelectedAccount() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/web-interface/nav":
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"wbi_img":{"img_url":"https://i.example.com/abc.png","sub_url":"https://i.example.com/def.png"}}}"#
                )
            case "/x/v2/feed/index", "/x/web-interface/wbi/index/top/feed/rcmd":
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"item":[{"id":501,"bvid":"BV1MultiRcmd","title":"多账号推荐","goto":"av","idx":50}]}}"#)
            default:
                return Self.response(for: request, body: #"{"code":0,"data":null}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main-sess; DedeUserID=1001", accessKey: "main-ak", recommendSource: .app)
        _ = try api.sessionStore.saveAdditionalAccount(
            [
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "SESSDATA", .value: "rcmd-sess"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "DedeUserID", .value: "2002"])!,
                HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: "access_key", .value: "rcmd-ak"])!,
            ], credentialKind: .appSMS)
        try api.sessionStore.selectRecommendAccount(mid: 2002)

        _ = try await api.fetchRecommendFeed(freshIndex: 0, limit: 1)
        let appReq = try XCTUnwrap(recorder.requests.last(where: { $0.url?.path == "/x/v2/feed/index" }))
        XCTAssertEqual(Self.queryValues(for: appReq)["access_key"], "rcmd-ak")
        XCTAssertEqual(appReq.value(forHTTPHeaderField: "x-bili-mid"), "2002")

        let video = try HomeFeedbackTestData.video()
        let metadata = try XCTUnwrap(video.recommendationFeedback)
        let reason = try XCTUnwrap(metadata.reasons(for: .dislike).first)
        try await api.submitRecommendationFeedback(metadata: metadata, kind: .dislike, reason: reason)
        let dislikeReq = try XCTUnwrap(recorder.requests.last(where: { $0.url?.path == "/x/feed/dislike" }))
        XCTAssertEqual(Self.queryValues(for: dislikeReq)["access_key"], "rcmd-ak")
        XCTAssertEqual(dislikeReq.value(forHTTPHeaderField: "x-bili-mid"), "2002")

        api.libraryStore.setHomeRecommendFeedSourcePreference(.desktop)
        _ = try await api.fetchRecommendFeed(freshIndex: 0, limit: 1)
        let desktopReq = try XCTUnwrap(
            recorder.requests.last(where: { $0.url?.path == "/x/web-interface/wbi/index/top/feed/rcmd" }))
        XCTAssertEqual(cookieValues(in: desktopReq.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "rcmd-sess")

        api.libraryStore.setHomeRecommendFeedSourcePreference(.app)
        try api.sessionStore.selectRecommendAccount(mid: 1001)
        _ = try await api.fetchRecommendFeed(freshIndex: 0, limit: 1)
        let mainAppReq = try XCTUnwrap(recorder.requests.last(where: { $0.url?.path == "/x/v2/feed/index" }))
        XCTAssertEqual(Self.queryValues(for: mainAppReq)["access_key"], "main-ak")
        XCTAssertEqual(mainAppReq.value(forHTTPHeaderField: "x-bili-mid"), "1001")
    }
    @MainActor func testHomeBlockUPUndoSupportsLocalAndRemoteUnblockWithExactMarker() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001; bili_jct=csrf")
        let model = HomeViewModel(api: api, libraryStore: api.libraryStore, sessionStore: api.sessionStore)
        let videos = try [
            HomeFeedbackTestData.video(id: 1, mid: 123), HomeFeedbackTestData.video(id: 2, mid: 456),
            HomeFeedbackTestData.video(id: 3, mid: 123), HomeFeedbackTestData.video(id: 4, mid: 789),
        ]
        model.updateFeed(videos)
        model.retainedRecommendVideos = videos
        model.updateLastSeenMarkerIndex(2)
        model.retainedRecommendLastSeenMarkerIndex = 2
        let owner = try XCTUnwrap(videos[0].owner)
        await model.blockRecommendationUP(owner, synchronize: false)
        XCTAssertTrue(recorder.requests.isEmpty)
        XCTAssertTrue(model.canUndoRecommendationFeedback)
        XCTAssertEqual(model.videos.map(\.id), ["BV2", "BV4"])
        XCTAssertEqual(model.lastSeenMarkerIndex, 1)
        await model.undoLastRecommendationFeedback()
        XCTAssertTrue(recorder.requests.isEmpty)
        XCTAssertFalse(model.canUndoRecommendationFeedback)
        XCTAssertFalse(api.libraryStore.containsBlockedHomeRecommendationUP(mid: 123))
        XCTAssertEqual(model.videos.map(\.id), ["BV1", "BV2", "BV3", "BV4"])
        XCTAssertEqual(model.lastSeenMarkerIndex, 2)
        await model.blockRecommendationUP(owner, synchronize: true)
        XCTAssertEqual(recorder.requests.compactMap { formValues(in: $0)["act"] }, ["5"])
        XCTAssertTrue(model.canUndoRecommendationFeedback)
        await model.undoLastRecommendationFeedback()
        XCTAssertEqual(recorder.requests.compactMap { formValues(in: $0)["act"] }, ["5", "6"])
        XCTAssertFalse(api.libraryStore.containsBlockedHomeRecommendationUP(mid: 123))
        XCTAssertEqual(model.videos.map(\.id), ["BV1", "BV2", "BV3", "BV4"])
        XCTAssertEqual(model.lastSeenMarkerIndex, 2)
    }
    @MainActor func testSpaceLoadsOnceWithoutEagerArchiveRequests() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"card":{"mid":123,"name":"用户","relation":{"is_follow":0}},"archive":{"count":0,"item":[]}}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001", accessKey: "test-access-key")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 123, name: "用户", face: nil), api: api)
        await model.loadInitial()
        await model.loadInitial()
        await model.loadSpaceOverview()
        XCTAssertEqual(recorder.requests.count, 1)
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/v2/space")
        let query = Self.queryValues(for: request)
        XCTAssertEqual(query["vmid"], "123")
        XCTAssertEqual(query["access_key"], "test-access-key")
        XCTAssertNotNil(query["sign"])
        XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie")?.contains("SESSDATA=test") == true)
        XCTAssertEqual(model.spaceOverviewState, .loaded)
        XCTAssertEqual(model.state, .idle)
    }
    @MainActor func testSpaceGuestDoesNotSendAccountCredentials() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":1001,"name":"用户"}}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=test; DedeUserID=1001", accessKey: "test-key", guestModeEnabled: true)
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "用户", face: nil), api: api)
        await model.loadInitial()
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url?.path, "/x/v2/space")
        for sent in recorder.requests {
            XCTAssertNil(Self.queryValues(for: sent)["access_key"])
            let cookies = sent.value(forHTTPHeaderField: "Cookie") ?? ""
            XCTAssertFalse(cookies.contains("SESSDATA"))
            XCTAssertFalse(cookies.contains("DedeUserID"))
        }
        let context = await api.uploaderProfileRequestContext()
        XCTAssertEqual(context.cookieHeader, context.anonymousCookieHeader)
        XCTAssertNil(context.appAccessKey)
        XCTAssertFalse(context.isLoggedIn)
        XCTAssertFalse(model.isOwnSpace)
        XCTAssertFalse(model.canChangeRelation)
    }
    @MainActor func testSpaceFailureUsesOnlyPublicCardFallback() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/v2/space" {
                return Self.response(for: request, body: #"{"code":-400,"message":"空间暂不可用"}"#)
            }
            return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":123,"name":"公开资料"}}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001", accessKey: "test-key")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 123, name: "用户", face: nil), api: api)
        await model.loadInitial()
        XCTAssertEqual(recorder.requests.map { $0.url!.path }, ["/x/v2/space", "/x/web-interface/card"])
        XCTAssertEqual(model.profile?.card?.name, "公开资料")
        XCTAssertEqual(model.profileState, .loaded)
        guard case .failed = model.spaceOverviewState else {
            return XCTFail("Missing overview cannot be reported as success")
        }
        XCTAssertFalse(recorder.requests[1].value(forHTTPHeaderField: "Cookie")?.contains("SESSDATA") == true)
        XCTAssertNil(model.spaceOverview)
    }
    @MainActor func testSpaceEmptyLoadedListsAreNotRepeated() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"items":[],"has_more":false}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 123, name: "用户", face: nil), api: api)
        await model.loadDynamicsIfNeeded()
        await model.loadDynamicsIfNeeded()
        XCTAssertEqual(model.dynamicState, .loaded)
        XCTAssertEqual(recorder.requests.count, 1)
    }
    @MainActor func testSpaceAccountSwitchReplacesModelAndRejectsOldActions() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":123,"name":"用户"}}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001; bili_jct=csrf")
        let owner = VideoOwner(mid: 123, name: "用户", face: nil)
        let holder = UploaderViewModelHolder()
        holder.configure(owner: owner, api: api)
        let old = try XCTUnwrap(holder.viewModel)
        try api.sessionStore.saveLoginCookies(
            ["SESSDATA": "other", "DedeUserID": "2002", "bili_jct": "newcsrf"], credentialKind: .web)
        holder.configure(owner: owner, api: api)
        XCTAssertFalse(holder.viewModel === old)
        XCTAssertFalse(old.isCurrentViewerContext)
        await old.loadSpaceOverview(force: true)
        await old.refreshDynamics()
        await old.refresh()
        let success = await old.toggleFollow()
        XCTAssertFalse(success)
        XCTAssertTrue(recorder.requests.isEmpty)
        let current = try XCTUnwrap(holder.viewModel)
        holder.configure(owner: owner, api: api)
        XCTAssertTrue(holder.viewModel === current)
        XCTAssertTrue(current.isCurrentViewerContext)
    }
    @MainActor func testSpaceDiscardsResponseAfterAccountSwitchWhileLoading() async throws {
        let entered = expectation(description: "Space request started")
        let release = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            entered.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":123,"name":"旧账号结果"}}}"#)
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 123, name: "用户", face: nil), api: api)
        let load = Task { await model.loadInitial() }
        await fulfillment(of: [entered], timeout: 3)
        try api.sessionStore.saveLoginCookies(["SESSDATA": "other", "DedeUserID": "2002"], credentialKind: .web)
        release.signal()
        await load.value
        XCTAssertNil(model.profile)
        XCTAssertNil(model.spaceOverview)
        XCTAssertFalse(model.isCurrentViewerContext)
    }
    @MainActor func testSpaceSingleFlightAndCancellationAllowRetry() async throws {
        let recorder = RequestContractRecorder()
        let entered = expectation(description: "Space request started")
        let release = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            entered.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":123,"name":"用户"}}}"#)
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(cookieHeader: "")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 123, name: "用户", face: nil), api: api)
        let load = Task { await model.loadInitial() }
        await fulfillment(of: [entered], timeout: 3)
        await model.loadSpaceOverview(force: true)
        XCTAssertEqual(recorder.requests.count, 1)
        load.cancel()
        release.signal()
        await load.value
        XCTAssertNil(model.spaceOverview)
        XCTAssertEqual(model.spaceOverviewState, .idle)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":123,"name":"重试成功"}}}"#)
        }
        await model.loadInitial()
        XCTAssertEqual(model.spaceOverviewState, .loaded)
        XCTAssertEqual(model.profile?.card?.name, "重试成功")
        XCTAssertEqual(recorder.requests.count, 2)
    }
    @MainActor func testOwnSpaceMissingModulesUseCapturedWebAccountAndLoadOnce() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/v2/space":
                return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":1001,"name":"自己"}}}"#)
            case "/x/v3/fav/folder/created/list-all":
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"list":[{"id":9,"title":"默认收藏夹","media_count":12,"attr":1}]}}"#)
            default:
                return Self.response(
                    for: request, body: #"{"code":0,"data":{"total":5,"list":[{"season_id":777,"title":"追番"}]}}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main; DedeUserID=1001",
            configure: { session, _ in
                _ = try session.saveAdditionalAccount([
                    Self.makeCookie(name: "DedeUserID", value: "2002"),
                    Self.makeCookie(name: "SESSDATA", value: "interaction-other"),
                ])
                try session.selectInteractionAccount(mid: 2002)
            })
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        await model.loadInitial()
        await model.loadInitial()
        XCTAssertEqual(
            recorder.requests.map { $0.url!.path },
            ["/x/v2/space", "/x/v3/fav/folder/created/list-all", "/x/space/bangumi/follow/list"])
        XCTAssertEqual(Self.queryValues(for: recorder.requests[1])["up_mid"], "1001")
        XCTAssertEqual(Self.queryValues(for: recorder.requests[2])["vmid"], "1001")
        XCTAssertEqual(Self.queryValues(for: recorder.requests[2])["ps"], "3")
        for request in recorder.requests.suffix(2) {
            XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie")?.contains("SESSDATA=main") == true)
        }
        XCTAssertEqual(model.favoritePreview?.items.first?.folder.id, 9)
        XCTAssertEqual(model.bangumiPreview?.count, 5)
        XCTAssertEqual(model.bangumiPreview?.items.first?.seasonID, 777)
        XCTAssertEqual(model.ownSpaceFavoritesState, .loaded)
        XCTAssertEqual(model.ownSpaceBangumiState, .loaded)
    }
    @MainActor func testOwnSpaceValidAPPPreviewsDoNotFetchSupplements() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"card":{"mid":1001},"favourite2":{"item":[{"id":9}]},"season":{"item":[{"param":"777","goto":"bangumi"}]}}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        await model.loadInitial()
        XCTAssertEqual(recorder.requests.count, 1)
        XCTAssertEqual(model.favoritePreview?.items.first?.folder.id, 9)
        XCTAssertEqual(model.bangumiPreview?.items.first?.seasonID, 777)
    }
    @MainActor func testOwnSpacePartialFailureRetriesOnlyFailedModuleAndPreservesOtherData() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/v2/space":
                return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":1001},"favourite2":"bad"}}"#)
            case "/x/v3/fav/folder/created/list-all":
                return Self.response(for: request, body: #"{"code":-500,"message":"暂不可用"}"#)
            default: return Self.response(for: request, body: #"{"code":0,"data":{"total":0,"list":[]}}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        await model.loadInitial()
        XCTAssertEqual(model.spaceOverviewState, .loaded)
        XCTAssertTrue(model.spaceOverview?.favoritesDecodingFailed == true)
        guard case .failed = model.ownSpaceFavoritesState else {
            return XCTFail("Missing module must retain its error")
        }
        XCTAssertEqual(model.ownSpaceBangumiState, .loaded)
        XCTAssertEqual(model.bangumiPreview?.count, 0)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"list":[]}}"#)
        }
        await model.loadOwnSpaceFavorites(force: true)
        await model.loadInitial()
        XCTAssertEqual(recorder.requests.count, 4)
        XCTAssertEqual(recorder.requests.last?.url?.path, "/x/v3/fav/folder/created/list-all")
        XCTAssertEqual(model.ownSpaceFavoritesState, .loaded)
        XCTAssertEqual(model.favoritePreview?.items.count, 0)
    }
    @MainActor func testOwnSpaceSupplementDiscardsAccountSwitchResponseAndStopsNextRequest() async throws {
        let recorder = RequestContractRecorder()
        let entered = expectation(description: "Favorite supplement started")
        let release = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/v2/space" {
                return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":1001}}}"#)
            }
            entered.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return Self.response(for: request, body: #"{"code":0,"data":{"list":[{"id":9}]}}"#)
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        let load = Task { await model.loadInitial() }
        await fulfillment(of: [entered], timeout: 3)
        try api.sessionStore.saveLoginCookies(["SESSDATA": "other", "DedeUserID": "2002"], credentialKind: .web)
        release.signal()
        await load.value
        XCTAssertNil(model.ownSpaceFavorites)
        XCTAssertNil(model.ownSpaceBangumi)
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertFalse(model.isCurrentViewerContext)
    }
    @MainActor func testOwnSpaceAPPFailureStillAllowsIndependentAuthenticatedPreviews() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch request.url?.path {
            case "/x/v2/space": return Self.response(for: request, body: #"{"code":-400,"message":"空间暂不可用"}"#)
            case "/x/web-interface/card":
                return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":1001,"name":"公开资料"}}}"#)
            case "/x/v3/fav/folder/created/list-all":
                return Self.response(for: request, body: #"{"code":0,"data":{"list":[{"id":9}]}}"#)
            default:
                return Self.response(for: request, body: #"{"code":0,"data":{"total":1,"list":[{"season_id":777}]}}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        await model.loadInitial()
        guard case .failed = model.spaceOverviewState else { return XCTFail("Overview error must stay visible") }
        XCTAssertEqual(model.profileState, .loaded)
        XCTAssertEqual(model.favoritePreview?.items.first?.folder.id, 9)
        XCTAssertEqual(model.bangumiPreview?.items.first?.seasonID, 777)
        XCTAssertEqual(recorder.requests.count, 4)
    }
    @MainActor func testOwnSpaceMalformedSupplementDoesNotErasePreviouslyLoadedPreview() async throws {
        RequestContractURLProtocol.install { request in
            switch request.url?.path {
            case "/x/v2/space": return Self.response(for: request, body: #"{"code":0,"data":{"card":{"mid":1001}}}"#)
            case "/x/v3/fav/folder/created/list-all":
                return Self.response(for: request, body: #"{"code":0,"data":{"list":[{"id":9}]}}"#)
            default:
                return Self.response(for: request, body: #"{"code":0,"data":{"total":1,"list":[{"season_id":777}]}}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        await model.loadInitial()
        RequestContractURLProtocol.install { request in
            Self.response(for: request, body: #"{"code":0,"data":{"total":5,"list":[{"title":"没有 season_id"}]}}"#)
        }
        await model.loadOwnSpaceBangumi(force: true)
        await model.loadOwnSpaceFavorites(force: true)
        guard case .failed = model.ownSpaceBangumiState else {
            return XCTFail("Malformed data must not become empty success")
        }
        guard case .failed = model.ownSpaceFavoritesState else {
            return XCTFail("Missing list must not become empty success")
        }
        XCTAssertEqual(model.bangumiPreview?.items.first?.seasonID, 777)
        XCTAssertEqual(model.favoritePreview?.items.first?.folder.id, 9)
    }
    @MainActor func testOwnSpaceServiceRejectsGuestAndOtherSpaceBeforeRequesting() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"list":[]}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        for guestMode in [true, false] {
            let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001", guestModeEnabled: guestMode)
            let snapshot = api.requestSnapshot()
            let mid = guestMode ? 1001 : 2002
            do {
                _ = try await api.fetchOwnSpaceFavoritePreview(mid: mid, snapshot: snapshot)
                XCTFail("Must reject unauthorized space")
            } catch {}
            do {
                _ = try await api.fetchOwnSpaceBangumiPreview(mid: mid, snapshot: snapshot)
                XCTFail("Must reject unauthorized space")
            } catch {}
        }
        XCTAssertTrue(recorder.requests.isEmpty)
    }
    @MainActor func testSpaceUnknownAPPFollowStatusUsesMainAccountRelation() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/v2/space" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"card":{"mid":123,"relation":{"is_follow":-999,"is_followed":1}},"relation":-999}}"#
                )
            }
            return Self.response(for: request, body: #"{"code":0,"data":{"attribute":0}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main; DedeUserID=1001",
            configure: { session, _ in
                _ = try session.saveAdditionalAccount([
                    Self.makeCookie(name: "DedeUserID", value: "2002"),
                    Self.makeCookie(name: "SESSDATA", value: "other"),
                ])
                try session.selectInteractionAccount(mid: 2002)
            })
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 123, name: "用户", face: nil), api: api)
        await model.loadInitial()
        XCTAssertFalse(model.isFollowing)
        XCTAssertEqual(model.profile?.following, false)
        XCTAssertEqual(model.viewerRelationState, .loaded)
        XCTAssertEqual(recorder.requests.map { $0.url!.path }, ["/x/v2/space", "/x/relation"])
        XCTAssertEqual(Self.queryValues(for: recorder.requests[1])["fid"], "123")
        XCTAssertTrue(recorder.requests[1].value(forHTTPHeaderField: "Cookie")?.contains("SESSDATA=main") == true)
    }
    @MainActor func testSpaceRefreshUnknownRelationDoesNotKeepCachedFollowingWithoutRecheck() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/relation" {
                return Self.response(for: request, body: #"{"code":0,"data":{"attribute":0}}"#)
            }
            return Self.response(
                for: request,
                body: recorder.requests.count == 1
                    ? #"{"code":0,"data":{"card":{"mid":123,"relation":{"is_follow":1}}}}"#
                    : #"{"code":0,"data":{"card":{"mid":123,"relation":{"is_follow":-999}}}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 123, name: "用户", face: nil), api: api)
        await model.loadInitial()
        XCTAssertTrue(model.isFollowing)
        await model.loadSpaceOverview(force: true)
        XCTAssertFalse(model.isFollowing)
        XCTAssertEqual(recorder.requests.map { $0.url!.path }, ["/x/v2/space", "/x/v2/space", "/x/relation"])
    }
    @MainActor func testSpaceUnknownRelationRefreshFailureClearsOldFollowStatus() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/relation" {
                return Self.response(for: request, body: #"{"code":-500,"message":"关系读取失败"}"#)
            }
            return Self.response(
                for: request,
                body: recorder.requests.count == 1
                    ? #"{"code":0,"data":{"card":{"mid":123,"relation":{"is_follow":1}}}}"#
                    : #"{"code":0,"data":{"card":{"mid":123,"relation":{"is_follow":-999}}}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=test; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 123, name: "用户", face: nil), api: api)
        await model.loadInitial()
        XCTAssertTrue(model.isFollowing)
        await model.loadSpaceOverview(force: true)
        XCTAssertNil(model.profile?.following)
        XCTAssertFalse(model.isFollowing)
        guard case .failed = model.viewerRelationState else { return XCTFail("失败应允许重试") }
    }
    @MainActor func testSpaceFavoritePageGuestCanReadAndDeduplicatesPagination() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            let pn = Self.queryValues(for: request)["pn"]
            return Self.response(
                for: request,
                body: pn == "1"
                    ? #"{"code":0,"data":{"medias":[{"id":11,"bvid":"BVSpaceFavorite11","type":2,"title":"第一条"}],"has_more":true}}"#
                    : #"{"code":0,"data":{"medias":[{"id":11,"bvid":"BVSpaceFavorite11","type":2,"title":"第一条"},{"id":12,"bvid":"BVSpaceFavorite12","type":2,"title":"第二条"}],"has_more":false}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", guestModeEnabled: true)
        let model = UploaderFavoriteFolderViewModel(folderID: 7001, api: api)
        await model.refresh()
        await model.loadMore()
        await model.loadMore()
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.entries.map(\.aid), [11, 12])
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(recorder.requests.count, 2)
        for request in recorder.requests {
            XCTAssertEqual(request.url?.path, "/x/v3/fav/resource/list")
            XCTAssertEqual(Self.queryValues(for: request)["media_id"], "7001")
            XCTAssertFalse(request.value(forHTTPHeaderField: "Cookie")?.contains("SESSDATA") == true)
        }
    }
    @MainActor func testSpacePrivateFolderServerErrorIsNotAnEmptySuccess() async throws {
        RequestContractURLProtocol.install { request in
            Self.response(for: request, body: #"{"code":-403,"message":"访问权限不足"}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let model = UploaderFavoriteFolderViewModel(folderID: 7001, api: api)
        await model.refresh()
        guard case .failed = model.state else { return XCTFail("Permission error must remain visible") }
        XCTAssertTrue(model.entries.isEmpty)
    }
    @MainActor func testSpaceFavoritePageLoadMoreFailurePreservesLoadedContentAndCursor() async throws {
        RequestContractURLProtocol.install { request in
            Self.response(
                for: request,
                body: Self.queryValues(for: request)["pn"] == "1"
                    ? #"{"code":0,"data":{"medias":[{"id":11,"bvid":"BVSpaceFavorite11","type":2,"title":"第一条"}],"has_more":true}}"#
                    : #"{"code":-500,"message":"暂不可用"}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let model = UploaderFavoriteFolderViewModel(folderID: 7001, api: api)
        await model.refresh()
        await model.loadMore()
        guard case .failed = model.loadMoreState else { return XCTFail("Load-more error must remain visible") }
        XCTAssertEqual(model.entries.map(\.aid), [11])
        RequestContractURLProtocol.install { request in
            XCTAssertEqual(Self.queryValues(for: request)["pn"], "2")
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"medias":[{"id":12,"bvid":"BVSpaceFavorite12","type":2,"title":"第二条"}],"has_more":false}}"#
            )
        }
        await model.loadMore()
        XCTAssertEqual(model.entries.map(\.aid), [11, 12])
        XCTAssertFalse(model.hasMore)
    }
    @MainActor func testSpaceFolderDiscardsAccountSwitchResponse() async throws {
        let entered = expectation(description: "Favorite page started")
        let release = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            entered.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return Self.response(
                for: request,
                body:
                    #"{"code":0,"data":{"medias":[{"id":11,"bvid":"BVSpaceFavorite11","type":2,"title":"旧内容"}],"has_more":false}}"#
            )
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001")
        let model = UploaderFavoriteFolderViewModel(folderID: 7001, api: api)
        let load = Task { await model.refresh() }
        await fulfillment(of: [entered], timeout: 3)
        try api.sessionStore.saveLoginCookies(["SESSDATA": "other", "DedeUserID": "2002"], credentialKind: .web)
        release.signal()
        await load.value
        XCTAssertTrue(model.entries.isEmpty)
    }
    @MainActor func testSpaceTabsUseMainAccountNotInteractionAccountAndHideOwnTabsForGuests() async throws {
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main; DedeUserID=1001",
            configure: { session, _ in
                _ = try session.saveAdditionalAccount([
                    Self.makeCookie(name: "DedeUserID", value: "2002"),
                    Self.makeCookie(name: "SESSDATA", value: "other"),
                ])
                try session.selectInteractionAccount(mid: 2002)
            })
        func model(_ mid: Int, api: BiliAPIClient) -> UploaderViewModel {
            UploaderViewModel(seedOwner: VideoOwner(mid: mid, name: "用户", face: nil), api: api)
        }
        XCTAssertEqual(model(1001, api: api).spaceSections, [.home, .dynamics, .videos, .favorites, .bangumi])
        XCTAssertEqual(model(2002, api: api).spaceSections, [.home, .dynamics, .videos])
        XCTAssertEqual(model(123, api: api).spaceSections, [.home, .dynamics, .videos])
        let guest = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", guestModeEnabled: true)
        XCTAssertEqual(model(1001, api: guest).spaceSections, [.home, .dynamics, .videos])
        let loggedOut = try makeAPI(cookieHeader: "")
        XCTAssertEqual(model(1001, api: loggedOut).spaceSections, [.home, .dynamics, .videos])
    }
    @MainActor func testOwnFavoritesTabFetchesCompleteFoldersEvenWithAPPPreviewAndKeepsCache() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/v2/space" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"card":{"mid":1001},"favourite2":{"item":[{"id":1}]},"season":{"item":[{"param":"777"}]}}}"#
                )
            }
            return Self.response(
                for: request, body: #"{"code":0,"data":{"count":3,"list":[{"id":1},{"id":2},{"id":3}]}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        await model.loadInitial()
        XCTAssertEqual(recorder.requests.count, 1)
        await model.loadOwnSpaceFavorites(requiresCompleteList: true)
        await model.loadOwnSpaceFavorites(requiresCompleteList: true)
        XCTAssertEqual(model.ownSpaceFavorites?.items.map { $0.folder.id }, [1, 2, 3])
        XCTAssertEqual(model.ownSpaceFavoritesState, .loaded)
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertEqual(Self.queryValues(for: recorder.requests.last!)["up_mid"], "1001")
    }
    @MainActor func testOwnBangumiTabPaginatesAndRetriesFailedPageWithoutRepeatingLoadedPage() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if Self.queryValues(for: request)["pn"] == "1" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"total":3,"list":[{"season_id":1,"title":"一"},{"season_id":2,"title":"二"}]}}"#
                )
            }
            if recorder.requests.count == 2 {
                return Self.response(for: request, body: #"{"code":-500,"message":"分页失败"}"#)
            }
            return Self.response(
                for: request,
                body: #"{"code":0,"data":{"total":3,"list":[{"season_id":2,"title":"二"},{"season_id":3,"title":"三"}]}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main; DedeUserID=1001",
            configure: { session, _ in
                _ = try session.saveAdditionalAccount([
                    Self.makeCookie(name: "DedeUserID", value: "2002"),
                    Self.makeCookie(name: "SESSDATA", value: "other"),
                ])
                try session.selectInteractionAccount(mid: 2002)
            })
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        await model.loadOwnBangumiList()
        await model.loadOwnBangumiList()
        XCTAssertTrue(model.ownBangumiHasMore)
        await model.loadMoreOwnBangumi()
        XCTAssertEqual(model.ownBangumiItems.compactMap(\.seasonID), [1, 2])
        guard case .failed = model.ownBangumiLoadMoreState else { return XCTFail("失败不能提交分页游标") }
        await model.loadMoreOwnBangumi()
        await model.loadMoreOwnBangumi()
        XCTAssertEqual(model.ownBangumiItems.compactMap(\.seasonID), [1, 2, 3])
        XCTAssertFalse(model.ownBangumiHasMore)
        XCTAssertEqual(recorder.requests.map { Self.queryValues(for: $0)["pn"] }, ["1", "2", "2"])
        for request in recorder.requests {
            XCTAssertEqual(Self.queryValues(for: request)["ps"], "20")
            XCTAssertEqual(Self.queryValues(for: request)["vmid"], "1001")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie")?.contains("SESSDATA=main") == true)
        }
    }
    @MainActor func testOtherAndGuestSpacesCannotLoadOwnLibraryTabs() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        for guest in [false, true] {
            let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", guestModeEnabled: guest)
            let model = UploaderViewModel(
                seedOwner: VideoOwner(mid: guest ? 1001 : 123, name: "用户", face: nil), api: api)
            await model.loadOwnSpaceFavorites(requiresCompleteList: true)
            await model.loadOwnBangumiList()
            await model.loadMoreOwnBangumi()
            XCTAssertNil(model.ownSpaceFavorites)
            XCTAssertTrue(model.ownBangumiItems.isEmpty)
        }
        XCTAssertTrue(recorder.requests.isEmpty)
    }
    @MainActor func testSpaceFavoriteCardPreviewsRequestThreeNewestItemsAndCacheEmptySlots() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            switch Self.queryValues(for: request)["media_id"] {
            case "9":
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"medias":[{"id":3,"bvid":"BVSpaceFavorite3","type":2,"title":"最新"},{"id":2,"bvid":"BVSpaceFavorite2","type":2,"title":"第二"},{"id":1,"bvid":"BVSpaceFavorite1","type":2,"title":"第三"},{"id":4,"bvid":"BVSpaceFavorite4","type":2,"title":"不展示"}]}}"#
                )
            case "10":
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"medias":[{"id":5,"bvid":"BVSpaceFavorite5","type":2,"title":"仅一项"}]}}"#)
            default:
                return Self.response(for: request, body: #"{"code":0,"data":{"medias":null,"info":{"media_count":0}}}"#)
            }
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", guestModeEnabled: true)
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 123, name: "他人", face: nil), api: api)
        await model.loadFavoriteFolderPreviews(folderIDs: [9, 9, 0, 10, 11])
        await model.loadFavoriteFolderPreviews(folderIDs: [9, 10, 11])
        XCTAssertEqual(model.favoriteFolderPreviews[9]?.compactMap(\.aid), [3, 2, 1])
        XCTAssertEqual(model.favoriteFolderPreviews[10]?.count, 1)
        XCTAssertEqual(model.favoriteFolderPreviews[11]?.count, 0)
        XCTAssertEqual(model.favoriteFolderPreviewStates[11], .loaded)
        XCTAssertEqual(recorder.requests.count, 3)
        for request in recorder.requests {
            XCTAssertEqual(Self.queryValues(for: request)["ps"], "3")
            XCTAssertEqual(Self.queryValues(for: request)["pn"], "1")
            XCTAssertEqual(Self.queryValues(for: request)["order"], "mtime")
            XCTAssertFalse(request.value(forHTTPHeaderField: "Cookie")?.contains("SESSDATA") == true)
        }
    }
    @MainActor func testSpaceFavoriteCardFailedRefreshKeepsPreviewAndRequiresExplicitRetry() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if recorder.requests.count == 2 {
                return Self.response(for: request, body: #"{"code":-403,"message":"没有权限"}"#)
            }
            return Self.response(
                for: request,
                body: #"{"code":0,"data":{"medias":[{"id":3,"bvid":"BVSpaceFavorite3","type":2,"title":"最新"}]}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        await model.loadFavoriteFolderPreviews(folderIDs: [9])
        await model.loadFavoriteFolderPreviews(folderIDs: [9], force: true)
        await model.loadFavoriteFolderPreviews(folderIDs: [9])
        XCTAssertEqual(model.favoriteFolderPreviews[9]?.compactMap(\.aid), [3])
        guard case .failed = model.favoriteFolderPreviewStates[9] else { return XCTFail("失败不能伪装成空收藏夹") }
        XCTAssertEqual(recorder.requests.count, 2)
        await model.loadFavoriteFolderPreviews(folderIDs: [9], force: true)
        XCTAssertEqual(model.favoriteFolderPreviewStates[9], .loaded)
        XCTAssertEqual(recorder.requests.count, 3)
    }
    @MainActor func testSpaceFavoriteCardSingleFlightAndAccountSwitchDiscardsResponse() async throws {
        let recorder = RequestContractRecorder()
        let entered = expectation(description: "Preview request started")
        let release = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            entered.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return Self.response(
                for: request,
                body: #"{"code":0,"data":{"medias":[{"id":3,"bvid":"BVSpaceFavorite3","type":2,"title":"旧账号"}]}}"#)
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001")
        let model = UploaderViewModel(seedOwner: VideoOwner(mid: 1001, name: "自己", face: nil), api: api)
        let load = Task { await model.loadFavoriteFolderPreviews(folderIDs: [9, 10]) }
        await fulfillment(of: [entered], timeout: 3)
        await model.loadFavoriteFolderPreviews(folderIDs: [9])
        try api.sessionStore.saveLoginCookies(["SESSDATA": "other", "DedeUserID": "2002"], credentialKind: .web)
        release.signal()
        await load.value
        XCTAssertTrue(model.favoriteFolderPreviews.isEmpty)
        XCTAssertEqual(recorder.requests.count, 1)
    }
    @MainActor func testPublicSpaceLibrariesUseAnonymousGuestContextAndRequestedOwner() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if request.url?.path == "/x/v3/fav/folder/created/list-all" {
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"count":1,"list":[{"id":9,"title":"公开收藏","attr":0,"media_count":3}]}}"#)
            }
            return Self.response(
                for: request, body: #"{"code":0,"data":{"total":1,"list":[{"season_id":7,"title":"公开追番"}]}}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001", guestModeEnabled: true)
        let snapshot = api.requestSnapshot()
        let favorites = try await api.fetchSpaceFavoriteFolders(mid: 123, snapshot: snapshot)
        let bangumi = try await api.fetchSpaceBangumiPage(mid: 123, snapshot: snapshot, page: 1)
        XCTAssertEqual(favorites.items.map { $0.folder.id }, [9])
        XCTAssertEqual(bangumi.list.compactMap(\.seasonID), [7])
        XCTAssertEqual(Self.queryValues(for: recorder.requests[0])["up_mid"], "123")
        XCTAssertEqual(Self.queryValues(for: recorder.requests[1])["vmid"], "123")
        XCTAssertEqual(Self.queryValues(for: recorder.requests[1])["ps"], "20")
        for request in recorder.requests {
            XCTAssertNil(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"])
        }
    }
    @MainActor func testSpaceLibraryBangumiPaginationRetriesSamePageAndUsesMainAccount() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if Self.queryValues(for: request)["pn"] == "1" {
                return Self.response(
                    for: request,
                    body:
                        #"{"code":0,"data":{"total":3,"list":[{"season_id":1,"title":"一"},{"season_id":2,"title":"二"}]}}"#
                )
            }
            if recorder.requests.count == 2 {
                return Self.response(for: request, body: #"{"code":-500,"message":"分页失败"}"#)
            }
            return Self.response(
                for: request,
                body: #"{"code":0,"data":{"total":3,"list":[{"season_id":2,"title":"二"},{"season_id":3,"title":"三"}]}}"#
            )
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(
            cookieHeader: "SESSDATA=main; DedeUserID=1001",
            configure: { session, _ in
                _ = try session.saveAdditionalAccount([
                    Self.makeCookie(name: "DedeUserID", value: "2002"),
                    Self.makeCookie(name: "SESSDATA", value: "other"),
                ])
                try session.selectInteractionAccount(mid: 2002)
            })
        let model = UploaderSpaceLibraryViewModel(
            owner: VideoOwner(mid: 123, name: "他人", face: nil), kind: .bangumi, api: api)
        await model.refresh()
        await model.loadMore()
        guard case .failed = model.loadMoreState else { return XCTFail("失败不能推进分页游标") }
        XCTAssertEqual(model.bangumi.compactMap(\.seasonID), [1, 2])
        await model.loadMore()
        await model.loadMore()
        XCTAssertEqual(model.bangumi.compactMap(\.seasonID), [1, 2, 3])
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(recorder.requests.map { Self.queryValues(for: $0)["pn"] }, ["1", "2", "2"])
        for request in recorder.requests {
            XCTAssertEqual(Self.queryValues(for: request)["vmid"], "123")
            XCTAssertEqual(cookieValues(in: request.value(forHTTPHeaderField: "Cookie"))["SESSDATA"], "main")
        }
    }
    @MainActor func testSpaceLibraryPrivateFailurePreservesLoadedFolders() async throws {
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            if recorder.requests.count == 1 {
                return Self.response(
                    for: request,
                    body: #"{"code":0,"data":{"count":1,"list":[{"id":9,"title":"公开","attr":0,"media_count":3}]}}"#)
            }
            return Self.response(for: request, body: #"{"code":53013,"message":"用户隐私设置未公开"}"#)
        }
        defer { RequestContractURLProtocol.reset() }
        let api = try makeAPI(cookieHeader: "")
        let model = UploaderSpaceLibraryViewModel(
            owner: VideoOwner(mid: 123, name: "他人", face: nil), kind: .favorites, api: api)
        await model.refresh()
        await model.refresh()
        XCTAssertEqual(model.folders.map { $0.folder.id }, [9])
        guard case .failed(let message) = model.state else { return XCTFail("隐私拒绝不能显示为空列表成功") }
        XCTAssertTrue(message.contains("用户隐私设置未公开"))
    }
    @MainActor func testSpaceLibraryAccountSwitchDiscardsInFlightResponseAndBlocksFurtherRequests() async throws {
        let recorder = RequestContractRecorder()
        let entered = expectation(description: "Public library request started")
        let release = DispatchSemaphore(value: 0)
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            entered.fulfill()
            _ = release.wait(timeout: .now() + 5)
            return Self.response(
                for: request, body: #"{"code":0,"data":{"total":1,"list":[{"season_id":7,"title":"旧身份内容"}]}}"#)
        }
        defer {
            release.signal()
            RequestContractURLProtocol.reset()
        }
        let api = try makeAPI(cookieHeader: "SESSDATA=main; DedeUserID=1001")
        let model = UploaderSpaceLibraryViewModel(
            owner: VideoOwner(mid: 123, name: "他人", face: nil), kind: .bangumi, api: api)
        let load = Task { await model.refresh() }
        await fulfillment(of: [entered], timeout: 3)
        await model.refresh()
        try api.sessionStore.saveLoginCookies(["SESSDATA": "other", "DedeUserID": "2002"], credentialKind: .web)
        release.signal()
        await load.value
        await model.refresh()
        await model.loadMore()
        XCTAssertTrue(model.bangumi.isEmpty)
        XCTAssertEqual(recorder.requests.count, 1)
    }
    @MainActor private func makeAPI(
        cookieHeader: String, accessKey: String? = nil, playURLCache: PlayURLCache = .shared,
        guestModeEnabled: Bool = false, recommendSource: HomeRecommendFeedSourcePreference = .web,
        configure: ((SessionStore, LibraryStore) throws -> Void)? = nil,
        webPagePlayInfoStreamFetch:
            @escaping @Sendable (URLRequest, Float) async throws -> BiliWebPagePlayInfoStreamResult = {
                request, priority in
                try await BiliWebPagePlayInfoStreamingSession.shared.fetch(request: request, priority: priority)
            }
    ) throws -> BiliAPIClient {
        let keychainService = "BiliAPIClientRequestContractTests.\(UUID().uuidString)"
        let keychain = KeychainStore.inMemory(service: keychainService)
        let cookieValues = cookieHeader.split(separator: ";").reduce(into: [String: String]()) { values, item in
            let parts = item.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { return }
            values[String(parts[0]).trimmingCharacters(in: .whitespaces)] = String(parts[1]).trimmingCharacters(
                in: .whitespaces)
        }
        try keychain.save(cookieHeader, for: "LOGIN_COOKIE_HEADER")
        try keychain.save(cookieValues["SESSDATA"] ?? "", for: "SESSDATA")
        if let accessKey { try keychain.save(accessKey, for: "ACCESS_KEY") }
        try keychain.save(LoginCredentialKind.web.rawValue, for: "LOGIN_CREDENTIAL_KIND")
        let sessionStore = SessionStore(keychain: keychain)
        if cookieValues["DedeUserID"] != nil { try sessionStore.saveLoginCookies(cookieValues, credentialKind: .web) }
        let libraryStore = LibraryStore(userDefaults: UserDefaults(suiteName: keychainService)!)
        libraryStore.setGuestModeEnabled(guestModeEnabled)
        libraryStore.setHomeRecommendFeedSourcePreference(recommendSource)
        try configure?(sessionStore, libraryStore)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RequestContractURLProtocol.self]
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        return BiliAPIClient(
            session: session, sessionStore: sessionStore, libraryStore: libraryStore,
            homeRecommendDiagnosticsStore: .shared, playURLCache: playURLCache,
            webPagePlayInfoStreamFetch: webPagePlayInfoStreamFetch)
    }
    private nonisolated static func response(for request: URLRequest, body: String) -> (HTTPURLResponse, Data) {
        response(for: request, data: Data(body.utf8))
    }
    private nonisolated static func makeCookie(name: String, value: String) -> HTTPCookie {
        HTTPCookie(properties: [.domain: ".bilibili.com", .path: "/", .name: name, .value: value, .secure: "TRUE"])!
    }
    private nonisolated static func response(
        for request: URLRequest, statusCode: Int = 200,
        headerFields: [String: String] = ["Content-Type": "application/json"], data: Data
    ) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: statusCode, httpVersion: "HTTP/1.1", headerFields: headerFields)!
        return (response, data)
    }
    private nonisolated static func protobufDanmakuSegmentData() -> Data {
        let element =
            protobufVarintField(1, value: 42) + protobufVarintField(2, value: 1_500) + protobufVarintField(3, value: 1)
            + protobufVarintField(4, value: 25) + protobufVarintField(5, value: 16_777_215)
            + protobufLengthDelimitedField(7, payload: Array("分段弹幕".utf8))
        return Data(protobufLengthDelimitedField(1, payload: element))
    }
    private nonisolated static func protobufVarintField(_ fieldNumber: Int, value: UInt64) -> [UInt8] {
        protobufVarint(UInt64(fieldNumber << 3)) + protobufVarint(value)
    }
    private nonisolated static func protobufLengthDelimitedField(_ fieldNumber: Int, payload: [UInt8]) -> [UInt8] {
        protobufVarint(UInt64((fieldNumber << 3) | 2)) + protobufVarint(UInt64(payload.count)) + payload
    }
    private nonisolated static func protobufVarint(_ value: UInt64) -> [UInt8] {
        var remaining = value
        var bytes = [UInt8]()
        repeat {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while remaining != 0
        return bytes
    }
    private nonisolated static func playableDASHResponse(quality: Int, acceptedQualities: [Int]? = nil) -> String {
        let acceptedQualityList = (acceptedQualities ?? [quality]).map(String.init).joined(separator: ",")
        return
            #"{"code":0,"data":{"quality":\#(quality),"accept_quality":[\#(acceptedQualityList)],"dash":{"video":[{"id":\#(quality),"base_url":"https://video.example.com/video.m4s","codecs":"avc1.640028","codecid":7,"mime_type":"video/mp4"}],"audio":[{"id":30280,"base_url":"https://audio.example.com/audio.m4s","codecs":"mp4a.40.2","mime_type":"audio/mp4"}]}}}"#
    }
    @MainActor private func startupSchedulerDiagnostics(for metricsID: String, containing expectedText: String)
        async throws -> String
    {
        for _ in 0..<50 {
            let message = PlayerPerformanceStore.shared.session(for: metricsID)?.startupSchedulerMessage ?? ""
            if message.contains(expectedText) { return message }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return PlayerPerformanceStore.shared.session(for: metricsID)?.startupSchedulerMessage ?? ""
    }
    private nonisolated static func videoItemResponse(bvid: String, aid: Int) -> String {
        #"{"code":0,"data":{"bvid":"\#(bvid)","aid":\#(aid),"title":"视频详情"}}"#
    }
    private func cookieValues(in header: String?) -> [String: String] {
        (header ?? "").split(separator: ";").reduce(into: [:]) { values, item in
            let pair = item.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { return }
            values[String(pair[0]).trimmingCharacters(in: .whitespaces)] = String(pair[1]).trimmingCharacters(
                in: .whitespaces)
        }
    }
    private nonisolated static func queryValues(in components: URLComponents) -> [String: String] {
        components.queryItems?.reduce(into: [:]) { values, item in values[item.name] = item.value ?? "" } ?? [:]
    }
    private nonisolated static func queryValues(for request: URLRequest) -> [String: String] {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return [:]
        }
        return Self.queryValues(in: components)
    }
    private nonisolated static func queryValue(named name: String, in request: URLRequest) -> String? {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        return components.queryItems?.first(where: { $0.name == name })?.value
    }
    private func formValues(in request: URLRequest) -> [String: String] {
        guard let body = requestBodyData(from: request), let bodyString = String(data: body, encoding: .utf8),
            let components = URLComponents(string: "?\(bodyString)")
        else { return [:] }
        return Self.queryValues(in: components)
    }
    func testCanonicalCacheURLStringStripsVolatileWBIAndAppSigningParams() throws {
        let asciiA = try XCTUnwrap(
            URL(string: "https://app.bilibili.com/x/v2/space?vmid=321&ts=1700000001&sign=aaa111&dm_img_str=abc&dm_cover_img_str=def"))
        let asciiB = try XCTUnwrap(
            URL(string: "https://app.bilibili.com/x/v2/space?sign=bbb222&dm_cover_img_str=xyz&vmid=321&dm_img_str=uvw&ts=1700000999"))
        XCTAssertEqual(
            BiliAPIClient.canonicalCacheURLString(for: asciiA),
            BiliAPIClient.canonicalCacheURLString(for: asciiB))
        XCTAssertEqual(
            BiliAPIClient.canonicalCacheURLString(for: asciiA),
            "https://app.bilibili.com/x/v2/space?vmid=321")

        let encodedA = try XCTUnwrap(
            URL(string: "https://api.bilibili.com/x/space/wbi/acc/info?mid=321&dm_img_inter=%7B%22ds%22%3A%5B%5D%7D&dm_img_str=randA1&dm_cover_img_str=randCoverA1&wts=1700000001&w_rid=rid1"))
        let encodedB = try XCTUnwrap(
            URL(string: "https://api.bilibili.com/x/space/wbi/acc/info?w_rid=rid2&wts=1700000999&dm_cover_img_str=randCoverB2&dm_img_str=randB2&dm_img_inter=%7B%22ds%22%3A%5B%5D%7D&mid=321"))
        let canonicalA = BiliAPIClient.canonicalCacheURLString(for: encodedA)
        let canonicalB = BiliAPIClient.canonicalCacheURLString(for: encodedB)
        XCTAssertEqual(canonicalA, canonicalB)
        XCTAssertFalse(canonicalA.contains("dm_img_str="))
        XCTAssertFalse(canonicalA.contains("dm_cover_img_str="))
        XCTAssertFalse(canonicalA.contains("wts="))
        XCTAssertFalse(canonicalA.contains("w_rid="))
        XCTAssertTrue(canonicalA.contains("mid=321"))
    }

    func testReadRequestCoalescingKeyIgnoresPerRequestTraceIDHeader() throws {
        let urlA = try XCTUnwrap(
            URL(string: "https://app.bilibili.com/x/v2/space?vmid=321&ts=1700000001&sign=sigA"))
        let urlB = try XCTUnwrap(
            URL(string: "https://app.bilibili.com/x/v2/space?vmid=321&ts=1700000002&sign=sigB"))
        var reqA = URLRequest(url: urlA)
        reqA.httpMethod = "GET"
        reqA.setValue("android-login", forHTTPHeaderField: "app-key")
        reqA.setValue("aaaa:1111:0:0", forHTTPHeaderField: "x-bili-trace-id")
        reqA.setValue("buvid3=abc", forHTTPHeaderField: "Cookie")

        var reqB = URLRequest(url: urlB)
        reqB.httpMethod = "GET"
        reqB.setValue("android-login", forHTTPHeaderField: "app-key")
        reqB.setValue("bbbb:2222:0:0", forHTTPHeaderField: "X-Bili-Trace-Id")
        reqB.setValue("buvid3=abc", forHTTPHeaderField: "Cookie")

        let keyA = try XCTUnwrap(BiliAPIClient.readRequestCoalescingKey(for: reqA))
        let keyB = try XCTUnwrap(BiliAPIClient.readRequestCoalescingKey(for: reqB))
        XCTAssertEqual(keyA, keyB)

        reqB.setValue("android-hd", forHTTPHeaderField: "app-key")
        let keyDifferentApp = try XCTUnwrap(BiliAPIClient.readRequestCoalescingKey(for: reqB))
        XCTAssertNotEqual(keyA, keyDifferentApp)
    }

    @MainActor func testSessionStorePrecomputedSnapshotsMatchMainActorResolution() throws {
        let store = SessionStore(
            keychain: KeychainStore.inMemory(service: "SessionStorePrecomputedTests.\(UUID().uuidString)"))
        func assertSnapshotsConsistent() {
            for multiAccount in [false, true] {
                for purpose in BiliAccountPurpose.allCases {
                    let expected = store.credentialSnapshot(for: purpose, multiAccountEnabled: multiAccount)
                    let actual = store.threadSafeCredentialSnapshot(for: purpose, multiAccountEnabled: multiAccount)
                    XCTAssertEqual(actual, expected, "Mismatch for purpose=\(purpose) multi=\(multiAccount)")
                    for guestMode in [false, true] {
                        let expectedKey = store.recommendCacheIdentityKey(guestModeEnabled: guestMode)
                        let actualKey = store.threadSafeRecommendCacheIdentityKey(guestModeEnabled: guestMode)
                        XCTAssertEqual(actualKey, expectedKey)
                        let combined = store.threadSafeRequestCredentials(
                            for: purpose, multiAccountEnabled: multiAccount, guestModeEnabled: guestMode)
                        XCTAssertEqual(combined.account, expected)
                        XCTAssertEqual(combined.recommendCacheIdentityKey, expectedKey)
                    }
                }
            }
        }

        // Logged out
        assertSnapshotsConsistent()

        // Single account login
        try store.saveLoginCookies(
            ["SESSDATA": "main-sess", "DedeUserID": "1001", "bili_jct": "csrf-1001", "buvid3": "buvid-1001",
             "access_key": "ak-1001"],
            credentialKind: .appQRCodeTV)
        assertSnapshotsConsistent()

        // Multi-account with distinct roles
        try store.saveLoginCookies(
            ["SESSDATA": "play-sess", "DedeUserID": "2002", "bili_jct": "csrf-2002", "buvid3": "buvid-2002"],
            credentialKind: .web)
        try store.selectMainAccount(mid: 1001)
        try store.selectPlaybackAccount(mid: 2002)
        try store.selectDynamicFeedAccount(mid: 2002)
        try store.selectInteractionAccount(mid: 1001)
        assertSnapshotsConsistent()

        // History policies
        try store.setHistoryAccountPolicy(.playback)
        assertSnapshotsConsistent()
        try store.setHistoryAccountPolicy(.disabled)
        assertSnapshotsConsistent()

        // Logout
        try store.logout()
        assertSnapshotsConsistent()
    }

    @MainActor func testBypassingLocalCacheDoesNotPopulateThreeTierCache() async throws {
        await BiliAPIResponseMemoryCache.shared.clear()
        let api = try makeAPI(cookieHeader: "")
        let base = try XCTUnwrap(URL(string: "https://api.bilibili.com"))
        let path = "/test/bypass-cache-\(UUID().uuidString)"
        let recorder = RequestContractRecorder()
        RequestContractURLProtocol.install { request in
            recorder.record(request)
            return Self.response(for: request, body: #"{"code":0,"data":{"value":"fresh"}}"#)
        }
        defer { RequestContractURLProtocol.reset() }

        let _: BiliResponse<EmptyPayload> = try await api.get(
            base: base, path: path, query: [:], cookieHeader: "",
            cachePolicy: .reloadIgnoringLocalCacheData, responseCachePolicy: .short)
        let probeRequest = try await api.makeRequest(base: base, path: path, query: [:], cookieHeader: "")
        let cacheKey = try XCTUnwrap(BiliAPIClient.responseCacheKey(for: probeRequest))
        let memEntry = await BiliAPIResponseMemoryCache.shared.freshData(for: cacheKey)
        XCTAssertNil(memEntry)
        XCTAssertNil(BiliAPIDecodedObjectCache.shared.freshValue(for: cacheKey, as: BiliResponse<EmptyPayload>.self))
        XCTAssertEqual(recorder.requests.count, 1)
    }

    func testStoryFeedItemCooperationFlagControlsPortraitFeedDetailProbe() throws {
        let singleJSON = Data(#"""
            {"bvid":"BV1single","param":"101","goto":"vertical_av","title":"普通竖屏视频",
             "owner":{"mid":10,"name":"单人UP"},"stat":{"like":5},
             "dimension":{"width":1080,"height":1920},"player_args":{"aid":101,"cid":201,"type":"av"}}
            """#.utf8)
        let singleItem = try XCTUnwrap(JSONDecoder.bili.decode(StoryFeedItem.self, from: singleJSON).asVideoItem())
        XCTAssertEqual(singleItem.staff, [])
        XCTAssertFalse(VideoDetailViewModel.shouldProbeCoAuthoredDetail(for: singleItem))

        let coopFlagJSON = Data(#"""
            {"bvid":"BV1coopFlag","param":"102","goto":"vertical_av","title":"联合投稿无staff列表",
             "owner":{"mid":10,"name":"主UP"},"stat":{"like":5},"rights":{"is_cooperation":1},
             "dimension":{"width":1080,"height":1920},"player_args":{"aid":102,"cid":202,"type":"av"}}
            """#.utf8)
        let coopFlagItem = try XCTUnwrap(JSONDecoder.bili.decode(StoryFeedItem.self, from: coopFlagJSON).asVideoItem())
        XCTAssertNil(coopFlagItem.staff)
        XCTAssertTrue(VideoDetailViewModel.shouldProbeCoAuthoredDetail(for: coopFlagItem))

        let coopEmbeddedJSON = Data(#"""
            {"bvid":"BV1coopStaff","param":"103","goto":"vertical_av","title":"联合投稿带staff",
             "owner":{"mid":10,"name":"主UP"},"stat":{"like":5},
             "staff":[{"mid":10,"title":"UP主","name":"主UP"},{"mid":20,"title":"参演","name":"合作UP"}],
             "dimension":{"width":1080,"height":1920},"player_args":{"aid":103,"cid":203,"type":"av"}}
            """#.utf8)
        let coopEmbeddedItem = try XCTUnwrap(
            JSONDecoder.bili.decode(StoryFeedItem.self, from: coopEmbeddedJSON).asVideoItem())
        XCTAssertTrue(coopEmbeddedItem.isCoAuthored)
        XCTAssertFalse(VideoDetailViewModel.shouldProbeCoAuthoredDetail(for: coopEmbeddedItem))
    }

    private func requestBodyData(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

@MainActor private struct PgcSummaryRefreshHarness: View {
    let viewModel: VideoDetailViewModel
    @ObservedObject var gate: VideoDetailContentUpdateGate
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let onHeight: (CGFloat, Int?) -> Void
    var body: some View {
        let _ = gate.revision
        let renderedCID = viewModel.detail.cid
        VideoDetailLoadedDetailContentPage(
            viewModel: viewModel, detail: viewModel.detail, layoutWidth: 390, mountsSecondaryContent: false,
            runtimeSettings: runtimeSettings, onShowNetworkDiagnostics: {}, onShowFavoriteFolders: {},
            onShowCoinPicker: {}, showsRecommendations: false
        ).fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGFloat.self) {
            $0.size.height
        } action: { onHeight($0, renderedCID) }
    }
}

private nonisolated final class HydrationSnapshotRecorder: HomeFeedSnapshotStoring {
    let saved = OSAllocatedUnfairLock(initialState: [[VideoItem]]())
    func save(videos: [VideoItem], context: HomeFeedSnapshotContext, lastSeenMarkerIndex: Int?) {
        saved.withLock { $0.append(videos) }
    }
    func load(context: HomeFeedSnapshotContext) async -> HomeFeedSnapshotRestore? { nil }
}

private final class RequestContractRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storedRequests: [URLRequest] = []
    var request: URLRequest? {
        lock.lock()
        defer { lock.unlock() }
        return storedRequests.last
    }
    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return storedRequests
    }
    func record(_ request: URLRequest) {
        lock.lock()
        storedRequests.append(request)
        lock.unlock()
    }
}

private nonisolated enum StaleResponseDecodeGate {
    static let entered = DispatchSemaphore(value: 0)
    static let release = DispatchSemaphore(value: 0)
}

private nonisolated struct GatedStaleResponse: Decodable, Sendable {
    let value: String
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        value = try container.decode(String.self)
        if value == "stale" {
            StaleResponseDecodeGate.entered.signal()
            guard StaleResponseDecodeGate.release.wait(timeout: .now() + 10) == .success else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Decode gate timed out")
            }
        }
    }
}

private final class RequestContractCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
    var currentValue: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private actor RequestContractAsyncGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isReleased = false
    private(set) var isWaiting = false
    func wait() async {
        guard !isReleased else { return }
        isWaiting = true
        await withCheckedContinuation { continuation in
            if isReleased {
                isWaiting = false
                continuation.resume()
            } else { self.continuation = continuation }
        }
    }
    func release() {
        isReleased = true
        isWaiting = false
        continuation?.resume()
        continuation = nil
    }
}

private actor RequestContractCompletionFlag {
    private(set) var didComplete = false
    func markCompleted() { didComplete = true }
}

private final class RequestContractURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)
    private static let state = HandlerState()
    static func install(_ handler: @escaping Handler) { state.install(handler) }
    static func reset() { state.reset() }
    override class func canInit(with request: URLRequest) -> Bool {
        [
            "api.bilibili.com", "api.live.bilibili.com", "app.bilibili.com", "comment.bilibili.com",
            "passport.bilibili.com", "s.search.bilibili.com", "space.bilibili.com", "www.bilibili.com",
        ].contains(request.url?.host)
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let result: (HTTPURLResponse, Data) = try Self.currentHandler()(request)
            client?.urlProtocol(self, didReceive: result.0, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: result.1)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
    private static func currentHandler() throws -> Handler { try state.currentHandler() }
    private final class HandlerState: @unchecked Sendable {
        private let lock = NSLock()
        private var handler: Handler?
        func install(_ handler: @escaping Handler) {
            lock.lock()
            self.handler = handler
            lock.unlock()
        }
        func reset() {
            lock.lock()
            handler = nil
            lock.unlock()
        }
        func currentHandler() throws -> Handler {
            lock.lock()
            let handler = self.handler
            lock.unlock()
            guard let handler else { throw URLError(.badServerResponse) }
            return handler
        }
    }
}
