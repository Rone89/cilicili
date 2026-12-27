import Combine
import Foundation
import SwiftUI
import UIKit
import XCTest

@testable import bili

final class VideoPlaybackOrderPolicyTests: XCTestCase {
    @MainActor func testVideoPlaybackOrderDefaultsToPauseAndPersistsIndependentlyFromListenOrder() {
        let suiteName = "VideoPlaybackOrderPolicyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.videoPlaybackOrder, .pause)
        XCTAssertEqual(store.videoListenPlaybackOrder, .sequential)
        store.setVideoPlaybackOrder(.autoPlayRelated)
        store.setVideoListenPlaybackOrder(.repeatList)
        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(restored.videoPlaybackOrder, .autoPlayRelated)
        XCTAssertEqual(restored.videoListenPlaybackOrder, .repeatList)
    }
    @MainActor func testSingleVideoResolutionAcrossAllFiveOrdersAndRelatedDedup() {
        let current = makeVideo(bvid: "BV1MAIN", aid: 100, cid: 1001)
        let relatedA = makeVideo(bvid: "BV1RELA", aid: 201, cid: 2001)
        let relatedB = makeVideo(bvid: "BV1RELB", aid: 202, cid: 2002)
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .pause, detail: current, selectedCID: 1001, pgcSeasonInfo: nil,
                relatedVideos: [relatedA, relatedB]), .pause)
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .listOrder, detail: current, selectedCID: 1001, pgcSeasonInfo: nil,
                relatedVideos: [relatedA, relatedB]), .pause)
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .singleCycle, detail: current, selectedCID: 1001, pgcSeasonInfo: nil,
                relatedVideos: [relatedA, relatedB]), .replayCurrent)
        // 单视频无列表时，列表循环退化为循环当前视频（对齐 PiliPlus）
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .listCycle, detail: current, selectedCID: 1001, pgcSeasonInfo: nil,
                relatedVideos: [relatedA, relatedB]), .replayCurrent)
        // 自动连播：跳过与当前相同或已播过的推荐，防 A↔B 死循环
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .autoPlayRelated, detail: current, selectedCID: 1001, pgcSeasonInfo: nil,
                relatedVideos: [current, relatedA, relatedB]), .selectRelatedVideo(relatedA))
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .autoPlayRelated, detail: current, selectedCID: 1001, pgcSeasonInfo: nil,
                relatedVideos: [relatedA, relatedB],
                visitedRelatedKeys: [VideoListenQueueBuilder.contentKey(for: relatedA)]), .selectRelatedVideo(relatedB))
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .autoPlayRelated, detail: current, selectedCID: 1001, pgcSeasonInfo: nil,
                relatedVideos: [relatedA], visitedRelatedKeys: [VideoListenQueueBuilder.contentKey(for: relatedA)]),
            .pause)
    }
    @MainActor func testMultiPartVideoResolutionAcrossOrders() {
        let p1 = VideoPage(cid: 11, page: 1, part: "P1", duration: 60, dimension: nil)
        let p2 = VideoPage(cid: 22, page: 2, part: "P2", duration: 60, dimension: nil)
        let p3 = VideoPage(cid: 33, page: 3, part: "P3", duration: 60, dimension: nil)
        let video = makeVideo(bvid: "BV1PARTS", aid: 300, cid: 11, pages: [p1, p2, p3])
        let related = makeVideo(bvid: "BV1NEXTREL", aid: 301, cid: 4001)
        // 中间分 P：顺序/列表循环/自动连播均前进到下一 P；单个循环留在本 P
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .listOrder, detail: video, selectedCID: 11, pgcSeasonInfo: nil, relatedVideos: [related]),
            .selectPage(p2))
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .singleCycle, detail: video, selectedCID: 22, pgcSeasonInfo: nil, relatedVideos: [related]),
            .replayCurrent)
        // 最后一 P：listOrder 停止、listCycle 回到 P1、autoPlayRelated 切相关推荐
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .listOrder, detail: video, selectedCID: 33, pgcSeasonInfo: nil, relatedVideos: [related]), .pause
        )
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .listCycle, detail: video, selectedCID: 33, pgcSeasonInfo: nil, relatedVideos: [related]),
            .selectPage(p1))
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .autoPlayRelated, detail: video, selectedCID: 33, pgcSeasonInfo: nil, relatedVideos: [related]),
            .selectRelatedVideo(related))
    }
    @MainActor func testMultiPartVideoInsideUgcSeasonCrossesFromLastPartToNextSeasonEpisode() throws {
        let seasonJSON = """
            {
              "id": 9001,
              "title": "系列合集",
              "sections": [
                {
                  "id": 1,
                  "title": "上篇",
                  "episodes": [
                    { "id": 1, "aid": 501, "bvid": "BV1EP1", "cid": 5011, "title": "第1集", "duration": 120 },
                    { "id": 2, "aid": 502, "bvid": "BV1EP2", "cid": 5021, "title": "第2集", "duration": 120 }
                  ]
                },
                {
                  "id": 2,
                  "title": "下篇",
                  "episodes": [
                    { "id": 3, "aid": 503, "bvid": "BV1EP3", "cid": 5031, "title": "第3集", "duration": 120 }
                  ]
                }
              ]
            }
            """
        let season = try JSONDecoder().decode(UgcSeason.self, from: Data(seasonJSON.utf8))
        let ep1P1 = VideoPage(cid: 5011, page: 1, part: "EP1-P1", duration: 60, dimension: nil)
        let ep1P2 = VideoPage(cid: 5012, page: 2, part: "EP1-P2", duration: 60, dimension: nil)
        let ep1 = makeVideo(bvid: "BV1EP1", aid: 501, cid: 5011, pages: [ep1P1, ep1P2], ugcSeason: season)
        let ep3 = makeVideo(bvid: "BV1EP3", aid: 503, cid: 5031, ugcSeason: season)
        let related = makeVideo(bvid: "BV1REL", aid: 600, cid: 6001)
        // EP1 的 P1 -> EP1 的 P2
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .listOrder, detail: ep1, selectedCID: 5011, pgcSeasonInfo: nil, relatedVideos: [related]),
            .selectPage(ep1P2))
        // EP1 的最后 P2 -> 跨层进入合集 EP2
        let crossAction = VideoPlaybackCompletionResolver.resolve(
            order: .listOrder, detail: ep1, selectedCID: 5012, pgcSeasonInfo: nil, relatedVideos: [related])
        if case .selectUgcSeasonEpisode(let target) = crossAction {
            XCTAssertEqual(target.bvid, "BV1EP2")
        } else { XCTFail("Expected next UGC season episode BV1EP2, got \(crossAction)") }
        // 跨章节：EP2 -> EP3
        let ep2 = makeVideo(bvid: "BV1EP2", aid: 502, cid: 5021, ugcSeason: season)
        let nextSectionAction = VideoPlaybackCompletionResolver.resolve(
            order: .listOrder, detail: ep2, selectedCID: 5021, pgcSeasonInfo: nil, relatedVideos: [related])
        if case .selectUgcSeasonEpisode(let target) = nextSectionAction {
            XCTAssertEqual(target.bvid, "BV1EP3")
        } else { XCTFail("Expected next section episode BV1EP3, got \(nextSectionAction)") }
        // 合集最后一集 EP3：listOrder 停止、listCycle 回到 EP1、autoPlayRelated 进推荐
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .listOrder, detail: ep3, selectedCID: 5031, pgcSeasonInfo: nil, relatedVideos: [related]), .pause
        )
        let cycleAction = VideoPlaybackCompletionResolver.resolve(
            order: .listCycle, detail: ep3, selectedCID: 5031, pgcSeasonInfo: nil, relatedVideos: [related])
        if case .selectUgcSeasonEpisode(let target) = cycleAction {
            XCTAssertEqual(target.bvid, "BV1EP1")
        } else { XCTFail("Expected cycle back to BV1EP1, got \(cycleAction)") }
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .autoPlayRelated, detail: ep3, selectedCID: 5031, pgcSeasonInfo: nil, relatedVideos: [related]),
            .selectRelatedVideo(related))
    }
    @MainActor func testPgcSeasonResolutionAdvancesAndLoopsWithoutAutoPlayingRelated() throws {
        let seasonJSON = """
            {
              "season_id": 888,
              "title": "测试番剧",
              "episodes": [
                { "id": 101, "ep_id": 101, "aid": 701, "bvid": "BV1PGC1", "cid": 7011, "title": "1", "long_title": "第一话" },
                { "id": 102, "ep_id": 102, "title": "预告" },
                { "id": 103, "ep_id": 103, "aid": 703, "bvid": "BV1PGC3", "cid": 7031, "title": "2", "long_title": "第二话" }
              ]
            }
            """
        let season = try JSONDecoder().decode(PgcSeasonInfo.self, from: Data(seasonJSON.utf8))
        let ep1 = try XCTUnwrap(season.allPlayableEpisodes.first?.videoItem(in: season))
        let ep3 = try XCTUnwrap(season.allPlayableEpisodes.last?.videoItem(in: season))
        let related = makeVideo(bvid: "BV1RELPGC", aid: 999, cid: 9991)
        // 自动跳过不可播条目 102，直接从 101 到 103
        let nextAction = VideoPlaybackCompletionResolver.resolve(
            order: .listOrder, detail: ep1, selectedCID: ep1.cid, pgcSeasonInfo: season, relatedVideos: [related])
        if case .selectPgcEpisode(let target) = nextAction {
            XCTAssertEqual(target.pgcEpisodeID, 103)
        } else { XCTFail("Expected next playable PGC episode 103, got \(nextAction)") }
        // PGC 末尾：autoPlayRelated 不切相关推荐，停止；listCycle 回到首集 101
        XCTAssertEqual(
            VideoPlaybackCompletionResolver.resolve(
                order: .autoPlayRelated, detail: ep3, selectedCID: ep3.cid, pgcSeasonInfo: season,
                relatedVideos: [related]), .pause)
        let loopAction = VideoPlaybackCompletionResolver.resolve(
            order: .listCycle, detail: ep3, selectedCID: ep3.cid, pgcSeasonInfo: season, relatedVideos: [related])
        if case .selectPgcEpisode(let target) = loopAction {
            XCTAssertEqual(target.pgcEpisodeID, 101)
        } else { XCTFail("Expected PGC loop back to 101, got \(loopAction)") }
    }
    @MainActor func testMineSearchCatalogFindsPlaybackOrderKeywords() {
        for query in ["播放顺序", "播完暂停", "顺序播放", "单个循环", "列表循环", "自动连播"] {
            let results = MineSearchCatalog.search(query)
            XCTAssertTrue(
                results.contains(where: { $0.id == "playback-settings" }),
                "Query '\(query)' should match playback-settings")
        }
    }
    func testRelatedSelectionPolicyExcludesWatchedAndBackfillsFromLaterCandidates() {
        let current = makeVideo(bvid: "BVCurrent", aid: 1, cid: 11)
        let watched1 = makeVideo(bvid: "BVWatched1", aid: 2, cid: 22)
        let watched2 = makeVideo(bvid: "BVWatched2", aid: 3, cid: 33)
        let fresh1 = makeVideo(bvid: "BVFresh1", aid: 4, cid: 44)
        let fresh2 = makeVideo(bvid: "BVFresh2", aid: 5, cid: 55)
        let fresh3 = makeVideo(bvid: "BVFresh3", aid: 6, cid: 66)
        let fresh4 = makeVideo(bvid: "BVFresh4", aid: 7, cid: 77)
        let fresh5 = makeVideo(bvid: "BVFresh5", aid: 8, cid: 88)
        let fresh6 = makeVideo(bvid: "BVFresh6", aid: 9, cid: 99)
        let selected = VideoDetailRelatedSelectionPolicy.selectRecommendations(
            from: [current, watched1, fresh1, watched2, fresh2, fresh1, fresh3, fresh4, fresh5, fresh6],
            currentBVID: "BVCurrent", watchedBVIDs: ["BVWatched1", "BVWatched2"],
            filterConfiguration: VideoRecommendationFilterConfiguration(
                minimumDurationSeconds: 0, minimumViewCount: 0, minimumLikeRatioPercent: 0, blockedKeywords: [],
                appliesToRelatedVideos: false), limit: 5)
        XCTAssertEqual(selected.map(\.bvid), ["BVFresh1", "BVFresh2", "BVFresh3", "BVFresh4", "BVFresh5"])

        let freshPool = (1...25).map { index in makeVideo(bvid: "BVFreshPool\(index)", aid: 100 + index, cid: 1000 + index) }
        XCTAssertEqual(VideoDetailViewModel.relatedRecommendationsLimit, 20)
        XCTAssertEqual(VideoDetailViewModel.minimumExpandedRelatedCount, 20)
        let selectedDefaultTwenty = VideoDetailRelatedSelectionPolicy.selectRecommendations(
            from: [current, watched1, watched2] + freshPool,
            currentBVID: "BVCurrent", watchedBVIDs: ["BVWatched1", "BVWatched2"],
            filterConfiguration: VideoRecommendationFilterConfiguration(
                minimumDurationSeconds: 0, minimumViewCount: 0, minimumLikeRatioPercent: 0, blockedKeywords: [],
                appliesToRelatedVideos: false),
            limit: VideoDetailViewModel.relatedRecommendationsLimit)
        XCTAssertEqual(
            selectedDefaultTwenty.map(\.bvid),
            (1...20).map { "BVFreshPool\($0)" }
        )
    }
    func testRelatedSelectionPolicyDoesNotPadWithWatchedAndFallsBackOnlyWhenAllWatched() {
        let watched = makeVideo(bvid: "BVWatched", aid: 2, cid: 22)
        let fresh = makeVideo(bvid: "BVFresh", aid: 3, cid: 33)
        let emptyConfig = VideoRecommendationFilterConfiguration(
            minimumDurationSeconds: 0, minimumViewCount: 0, minimumLikeRatioPercent: 0, blockedKeywords: [],
            appliesToRelatedVideos: false)
        let partial = VideoDetailRelatedSelectionPolicy.selectRecommendations(
            from: [watched, fresh], currentBVID: "BVCurrent", watchedBVIDs: ["BVWatched"],
            filterConfiguration: emptyConfig, limit: 5)
        XCTAssertEqual(partial.map(\.bvid), ["BVFresh"])
        let allWatched = VideoDetailRelatedSelectionPolicy.selectRecommendations(
            from: [watched], currentBVID: "BVCurrent", watchedBVIDs: ["BVWatched"], filterConfiguration: emptyConfig,
            limit: 5)
        XCTAssertEqual(allWatched.map(\.bvid), ["BVWatched"])
    }
    @MainActor func testLibraryStoreSessionWatchedBVIDsRespectIncognito() {
        let suiteName = "VideoPlaybackOrderPolicyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = LibraryStore(userDefaults: defaults)
        let videoA = makeVideo(bvid: "BVSessionA", aid: 101, cid: 1001)
        let videoB = makeVideo(bvid: "BVProgressB", aid: 102, cid: 1002)
        store.recordSessionWatchedVideo(bvid: videoA.bvid)
        store.recordPlaybackProgress(video: videoB, cid: videoB.cid, progress: 30, duration: 120)
        let watched = store.watchedVideoBVIDs()
        XCTAssertTrue(watched.contains("BVSessionA"))
        XCTAssertTrue(watched.contains("BVProgressB"))
        store.setIncognitoModeEnabled(true)
        XCTAssertTrue(store.watchedVideoBVIDs().isEmpty)
    }
    func testVideoPreloadCenterRetainsFullRelatedCandidatePool() async {
        let bvid = "BVRelatedPoolTest\(UUID().uuidString.prefix(6))"
        let candidates = (1...12).map { index in makeVideo(bvid: "BVCandidate\(index)", aid: index, cid: index * 10) }
        await VideoPreloadCenter.shared.storeRelatedVideos(candidates, for: bvid)
        let fullCached = await VideoPreloadCenter.shared.cachedRelatedVideos(for: bvid, limit: nil)
        let limitedCached = await VideoPreloadCenter.shared.cachedRelatedVideos(for: bvid, limit: 5)
        XCTAssertEqual(fullCached?.count, 12)
        XCTAssertEqual(limitedCached?.count, 5)
    }
    @MainActor func testDetailCollectionViewHostVirtualizesTwentyRelatedItems() {
        let store = VideoDetailRelatedRenderStore()
        let related = (1...20).map { index in
            makeVideo(bvid: "BVRelatedUIKit\(index)", aid: 200 + index, cid: 2000 + index)
        }
        store.update(related: related, state: .loaded, lastLoadTimedOut: false)

        let dependencies = AppDependencies()
        let runtimeSettings = VideoDetailRuntimeSettingsStore().snapshot
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: .light, appContentColorScheme: nil, appThemeTintColor: .blue, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .defaultValue,
            standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false, markRelatedVideoNavigation: nil, openVideo: nil, prewarmVideoRoute: nil,
            openAppURL: nil, openVideoOwnerRoute: nil,
            shouldAllowVideoRouteTap: { true }, commentContentOwnerMID: nil)
        let context = VideoDetailDetailPageContext(
            tab: .detail, layoutWidth: 390, topInset: 0, bottomInset: 20, minimumPlayerHeight: 0,
            standardHorizontalInset: 16, topContentPadding: 12, isActive: true, mountsSecondaryContent: true,
            contentRevision: 1, tabSwipeDriver: nil, contentTapGuard: nil, sheetDriver: nil,
            showsBottomEdgeEffect: false, showsTopEdgeEffect: false, showsVerticalScrollIndicator: true,
            usesSheetChrome: false, scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil)

        let host = VideoDetailDetailCollectionViewHost(
            store: store, detailBVID: "BVAnchorUIKit", usesPGCPlaceholderPresentation: false,
            runtimeSettings: runtimeSettings, summaryContent: AnyView(Color.clear.frame(height: 180)),
            cellEnvironment: cellEnvironment, context: context, retryRelated: {})
        let hostingController = UIHostingController(rootView: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        hostingController.view.layoutIfNeeded()

        func findCollectionView(in view: UIView) -> VideoDetailDetailCollectionView? {
            if let collectionView = view as? VideoDetailDetailCollectionView { return collectionView }
            for subview in view.subviews {
                if let found = findCollectionView(in: subview) { return found }
            }
            return nil
        }

        let collectionView = findCollectionView(in: hostingController.view)
        XCTAssertNotNil(collectionView)
        if let collectionView {
            collectionView.layoutIfNeeded()
            XCTAssertEqual(collectionView.numberOfSections, 3)
            XCTAssertEqual(collectionView.numberOfItems(inSection: 0), 1)
            XCTAssertEqual(collectionView.numberOfItems(inSection: 1), 1)
            XCTAssertEqual(collectionView.numberOfItems(inSection: 2), 20)
            let visibleCount = collectionView.visibleCells.count
            XCTAssertGreaterThan(visibleCount, 0)
            XCTAssertLessThan(visibleCount, 20)
        }
    }
    @MainActor func testDetailCollectionViewHostResizesSummaryCellWhenDescriptionExpands() {
        final class SummaryExpansionState: ObservableObject {
            @Published var expanded = false
        }
        struct ExpandableSummaryProbe: View {
            @ObservedObject var state: SummaryExpansionState
            var body: some View {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: state.expanded ? 240 : 120)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }

        let expansionState = SummaryExpansionState()
        let store = VideoDetailRelatedRenderStore()
        store.update(
            related: (1...4).map { makeVideo(bvid: "BVExpand\($0)", aid: 300 + $0, cid: 3000 + $0) },
            state: .loaded, lastLoadTimedOut: false)

        let dependencies = AppDependencies()
        let runtimeSettings = VideoDetailRuntimeSettingsStore().snapshot
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: .light, appContentColorScheme: nil, appThemeTintColor: .blue, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .defaultValue,
            standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false, markRelatedVideoNavigation: nil, openVideo: nil, prewarmVideoRoute: nil,
            openAppURL: nil, openVideoOwnerRoute: nil, shouldAllowVideoRouteTap: { true }, commentContentOwnerMID: nil)
        let context = VideoDetailDetailPageContext(
            tab: .detail, layoutWidth: 390, topInset: 0, bottomInset: 20, minimumPlayerHeight: 0,
            standardHorizontalInset: 16, topContentPadding: 12, isActive: true, mountsSecondaryContent: true,
            contentRevision: 1, tabSwipeDriver: nil, contentTapGuard: nil, sheetDriver: nil,
            showsBottomEdgeEffect: false, showsTopEdgeEffect: false, showsVerticalScrollIndicator: true,
            usesSheetChrome: false, scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil)

        let host = VideoDetailDetailCollectionViewHost(
            store: store, detailBVID: "BVExpandAnchor", usesPGCPlaceholderPresentation: false,
            runtimeSettings: runtimeSettings,
            summaryContent: AnyView(ExpandableSummaryProbe(state: expansionState)),
            cellEnvironment: cellEnvironment, context: context, retryRelated: {})
        let hostingController = UIHostingController(rootView: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        func findCollectionView(in view: UIView) -> VideoDetailDetailCollectionView? {
            if let collectionView = view as? VideoDetailDetailCollectionView { return collectionView }
            for subview in view.subviews {
                if let found = findCollectionView(in: subview) { return found }
            }
            return nil
        }

        guard let collectionView = findCollectionView(in: hostingController.view) else {
            XCTFail("Expected VideoDetailDetailCollectionView")
            return
        }
        collectionView.layoutIfNeeded()
        let summaryIndexPath = IndexPath(item: 0, section: 0)
        let collapsedFrame = collectionView.cellForItem(at: summaryIndexPath)?.frame ?? .zero
        XCTAssertEqual(collapsedFrame.minY, 12, accuracy: 2)
        XCTAssertEqual(collapsedFrame.height, 120, accuracy: 4)

        expansionState.expanded = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        collectionView.layoutIfNeeded()
        let expandedFrame = collectionView.cellForItem(at: summaryIndexPath)?.frame ?? .zero
        XCTAssertEqual(expandedFrame.minY, 12, accuracy: 2)
        XCTAssertEqual(expandedFrame.height, 240, accuracy: 4)
    }
    @MainActor func testSelectionDataCacheReusesBuiltPageAndUgcSeasonItems() throws {
        VideoDetailSelectionDataCache.resetForTesting()
        let pages = [
            VideoPage(cid: 11, page: 1, part: "P1", duration: 60, dimension: nil),
            VideoPage(cid: 22, page: 2, part: "P2", duration: 90, dimension: nil),
        ]
        let firstPages = VideoDetailSelectionDataCache.pageItems(
            pages: pages, selectedCID: 11, fallbackCoverURL: "https://example.com/p.jpg")
        let cachedPages = VideoDetailSelectionDataCache.pageItems(
            pages: pages, selectedCID: 11, fallbackCoverURL: "https://example.com/p.jpg")
        XCTAssertEqual(firstPages.count, 2)
        XCTAssertEqual(cachedPages.count, 2)
        XCTAssertEqual(VideoDetailSelectionDataCache.pageBuildCountForTesting, 1)

        _ = VideoDetailSelectionDataCache.pageItems(
            pages: pages, selectedCID: 22, fallbackCoverURL: "https://example.com/p.jpg")
        XCTAssertEqual(VideoDetailSelectionDataCache.pageBuildCountForTesting, 2)

        let seasonJSON = """
            {
              "id": 77,
              "title": "测试合集",
              "sections": [
                {
                  "id": 1,
                  "title": "正片",
                  "episodes": [
                    { "id": 1, "aid": 101, "bvid": "BVEp1", "cid": 1001, "title": "Ep1", "duration": 120 },
                    { "id": 2, "aid": 102, "bvid": "BVEp2", "cid": 1002, "title": "Ep2", "duration": 120 }
                  ]
                }
              ]
            }
            """
        let season = try JSONDecoder().decode(UgcSeason.self, from: Data(seasonJSON.utf8))
        let detail1 = makeVideo(bvid: "BVEp1", aid: 101, cid: 1001, ugcSeason: season)
        let detail2 = makeVideo(bvid: "BVEp2", aid: 102, cid: 1002, ugcSeason: season)

        let built1 = VideoDetailSelectionDataCache.ugcSeasonEntryData(season: season, detail: detail1)
        let built1Again = VideoDetailSelectionDataCache.ugcSeasonEntryData(season: season, detail: detail1)
        XCTAssertEqual(built1.items.count, 2)
        XCTAssertEqual(built1Again.items.count, 2)
        XCTAssertEqual(VideoDetailSelectionDataCache.seasonBuildCountForTesting, 1)

        let built2 = VideoDetailSelectionDataCache.ugcSeasonEntryData(season: season, detail: detail2)
        XCTAssertEqual(built2.items.first(where: \.isSelected)?.selectVideo?.bvid, "BVEp2")
        XCTAssertEqual(VideoDetailSelectionDataCache.seasonBuildCountForTesting, 2)
    }
    @MainActor func testDetailCollectionViewHostSplitsSummaryBlocksIndependently() {
        let store = VideoDetailRelatedRenderStore()
        store.update(
            related: (1...3).map { makeVideo(bvid: "BVSplitBlock\($0)", aid: 400 + $0, cid: 4000 + $0) },
            state: .loaded, lastLoadTimedOut: false)

        let dependencies = AppDependencies()
        let runtimeSettings = VideoDetailRuntimeSettingsStore().snapshot
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: .light, appContentColorScheme: nil, appThemeTintColor: .blue, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .defaultValue,
            standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false, markRelatedVideoNavigation: nil, openVideo: nil, prewarmVideoRoute: nil,
            openAppURL: nil, openVideoOwnerRoute: nil, shouldAllowVideoRouteTap: { true }, commentContentOwnerMID: nil)
        let context = VideoDetailDetailPageContext(
            tab: .detail, layoutWidth: 390, topInset: 0, bottomInset: 20, minimumPlayerHeight: 0,
            standardHorizontalInset: 16, topContentPadding: 12, isActive: true, mountsSecondaryContent: true,
            contentRevision: 1, tabSwipeDriver: nil, contentTapGuard: nil, sheetDriver: nil,
            showsBottomEdgeEffect: false, showsTopEdgeEffect: false, showsVerticalScrollIndicator: true,
            usesSheetChrome: false, scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil)

        let blocks = [
            VideoDetailSummaryBlock(id: .info, estimatedHeight: 96, content: AnyView(Color.clear.frame(height: 96))),
            VideoDetailSummaryBlock(id: .actions, estimatedHeight: 64, content: AnyView(Color.clear.frame(height: 64))),
            VideoDetailSummaryBlock(id: .ugcSeason, estimatedHeight: 72, content: AnyView(Color.clear.frame(height: 72))),
            VideoDetailSummaryBlock(id: .pageMenu, estimatedHeight: 68, content: AnyView(Color.clear.frame(height: 68))),
        ]
        let host = VideoDetailDetailCollectionViewHost(
            store: store, detailBVID: "BVSplitAnchor", usesPGCPlaceholderPresentation: false,
            runtimeSettings: runtimeSettings, summaryBlocks: blocks,
            cellEnvironment: cellEnvironment, context: context, retryRelated: {})
        let hostingController = UIHostingController(rootView: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))

        func findCollectionView(in view: UIView) -> VideoDetailDetailCollectionView? {
            if let collectionView = view as? VideoDetailDetailCollectionView { return collectionView }
            for subview in view.subviews {
                if let found = findCollectionView(in: subview) { return found }
            }
            return nil
        }

        guard let collectionView = findCollectionView(in: hostingController.view) else {
            XCTFail("Expected VideoDetailDetailCollectionView")
            return
        }
        collectionView.layoutIfNeeded()
        XCTAssertEqual(collectionView.numberOfItems(inSection: 0), 4)
        let frame0 = collectionView.cellForItem(at: IndexPath(item: 0, section: 0))?.frame ?? .zero
        let frame1 = collectionView.cellForItem(at: IndexPath(item: 1, section: 0))?.frame ?? .zero
        let frame2 = collectionView.cellForItem(at: IndexPath(item: 2, section: 0))?.frame ?? .zero
        let frame3 = collectionView.cellForItem(at: IndexPath(item: 3, section: 0))?.frame ?? .zero
        XCTAssertEqual(frame0.height, 96, accuracy: 2)
        XCTAssertEqual(frame1.height, 64, accuracy: 2)
        XCTAssertEqual(frame2.height, 72, accuracy: 2)
        XCTAssertEqual(frame3.height, 68, accuracy: 2)
        XCTAssertEqual(frame1.minY - frame0.maxY, VideoDetailSummarySpacingPolicy.infoToActions, accuracy: 2)
        XCTAssertEqual(frame2.minY - frame1.maxY, VideoDetailSummarySpacingPolicy.overviewToCard, accuracy: 2)
        XCTAssertEqual(frame3.minY - frame2.maxY, VideoDetailSummarySpacingPolicy.cardToCard, accuracy: 2)
    }
    @MainActor func testDetailCollectionViewHostRendersNativeStateCellWhenEmpty() {
        let store = VideoDetailRelatedRenderStore()
        store.update(related: [], state: .loaded, lastLoadTimedOut: false)

        let dependencies = AppDependencies()
        let runtimeSettings = VideoDetailRuntimeSettingsStore().snapshot
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: .light, appContentColorScheme: nil, appThemeTintColor: .blue, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .defaultValue,
            standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false, markRelatedVideoNavigation: nil,
            openVideo: nil, prewarmVideoRoute: nil, openAppURL: nil, openVideoOwnerRoute: nil,
            shouldAllowVideoRouteTap: { true }, commentContentOwnerMID: nil)
        let context = VideoDetailDetailPageContext(
            tab: .detail, layoutWidth: 390, topInset: 0, bottomInset: 20, minimumPlayerHeight: 0,
            standardHorizontalInset: 16, topContentPadding: 12, isActive: true, mountsSecondaryContent: true,
            contentRevision: 1, tabSwipeDriver: nil, contentTapGuard: nil, sheetDriver: nil,
            showsBottomEdgeEffect: false, showsTopEdgeEffect: false, showsVerticalScrollIndicator: true,
            usesSheetChrome: false, scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil)

        let host = VideoDetailDetailCollectionViewHost(
            store: store, detailBVID: "BVEmptyState", usesPGCPlaceholderPresentation: false,
            runtimeSettings: runtimeSettings, summaryContent: AnyView(Color.clear.frame(height: 120)),
            cellEnvironment: cellEnvironment, context: context, retryRelated: {})
        let hostingController = UIHostingController(rootView: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        func findCollectionView(in view: UIView) -> VideoDetailDetailCollectionView? {
            if let collectionView = view as? VideoDetailDetailCollectionView { return collectionView }
            for subview in view.subviews {
                if let found = findCollectionView(in: subview) { return found }
            }
            return nil
        }

        guard let collectionView = findCollectionView(in: hostingController.view) else {
            XCTFail("Expected VideoDetailDetailCollectionView")
            return
        }
        collectionView.layoutIfNeeded()
        XCTAssertEqual(collectionView.numberOfItems(inSection: 2), 1)
        let stateCell = collectionView.cellForItem(at: IndexPath(item: 0, section: 2))
        XCTAssertTrue(stateCell is VideoDetailRelatedStateCollectionViewCell)
    }
    func testDeceleratingTouchStopSkipsTopAndBottomOverscrollBounce() {
        XCTAssertFalse(
            VideoDetailDetailCollectionView.shouldStopDecelerationOnTouch(
                contentOffsetY: -42, minOffsetY: 0, maxOffsetY: 900, isDecelerating: true))
        XCTAssertFalse(
            VideoDetailDetailCollectionView.shouldStopDecelerationOnTouch(
                contentOffsetY: 948, minOffsetY: 0, maxOffsetY: 900, isDecelerating: true))
        XCTAssertFalse(
            VideoDetailDetailCollectionView.shouldStopDecelerationOnTouch(
                contentOffsetY: 200, minOffsetY: 0, maxOffsetY: 900, isDecelerating: false))
        XCTAssertTrue(
            VideoDetailDetailCollectionView.shouldStopDecelerationOnTouch(
                contentOffsetY: 200, minOffsetY: 0, maxOffsetY: 900, isDecelerating: true))
        XCTAssertTrue(
            VideoDetailDetailCollectionView.shouldStopDecelerationOnTouch(
                contentOffsetY: 0, minOffsetY: 0, maxOffsetY: 900, isDecelerating: true))
    }
    @MainActor func testNativeInfoCellExpandsAndCollapsesWithoutSwiftUIHost() {
        let descriptionStore = VideoDetailDescriptionRenderStore()
        var snapshot = VideoDetailDescriptionRenderSnapshot()
        snapshot.videoIdentity = "BVNativeInfo1"
        snapshot.bvidText = "BVNativeInfo1"
        snapshot.titleText = "纯 UIKit 顶部标题与展开简介测试标题：验证展开与收起动画零闪烁"
        snapshot.descriptionText = "第一行简介内容 01:23 跳转测试\n第二行简介内容\n第三行简介内容\n第四行简介内容"
        snapshot.viewCountText = "12.3万"
        snapshot.danmakuCountText = "456"
        snapshot.publishDateText = "2026-12-25"
        snapshot.hasResolvedDetailMetadata = true
        snapshot.isChargingExclusive = true
        descriptionStore.update(snapshot)

        let relatedStore = VideoDetailRelatedRenderStore()
        relatedStore.update(
            related: (1...4).map { makeVideo(bvid: "BVNativeRel\($0)", aid: 500 + $0, cid: 5000 + $0) },
            state: .loaded, lastLoadTimedOut: false)

        let dependencies = AppDependencies()
        let runtimeSettings = VideoDetailRuntimeSettingsStore().snapshot
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: .dark, appContentColorScheme: .dark, appThemeTintColor: .blue, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .defaultValue,
            standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false, markRelatedVideoNavigation: nil,
            openVideo: nil, prewarmVideoRoute: nil, openAppURL: nil, openVideoOwnerRoute: nil,
            shouldAllowVideoRouteTap: { true }, commentContentOwnerMID: nil)
        let context = VideoDetailDetailPageContext(
            tab: .detail, layoutWidth: 390, topInset: 0, bottomInset: 20, minimumPlayerHeight: 0,
            standardHorizontalInset: 16, topContentPadding: 12, isActive: true, mountsSecondaryContent: true,
            contentRevision: 1, tabSwipeDriver: nil, contentTapGuard: nil, sheetDriver: nil,
            showsBottomEdgeEffect: false, showsTopEdgeEffect: false, showsVerticalScrollIndicator: true,
            usesSheetChrome: false, scrollAdjustment: nil, onScrollOffsetChange: nil, onScrollPhaseChange: nil)

        let blocks = [
            VideoDetailSummaryBlock(
                id: .info, estimatedHeight: 92, content: AnyView(EmptyView()),
                nativeInfo: VideoDetailNativeInfoSpec(
                    descriptionStore: descriptionStore, defaultExpanded: false, commentTimestampJumpContext: nil)),
            VideoDetailSummaryBlock(id: .actions, estimatedHeight: 62, content: AnyView(Color.clear.frame(height: 62))),
        ]
        let host = VideoDetailDetailCollectionViewHost(
            store: relatedStore, detailBVID: "BVNativeInfo1", usesPGCPlaceholderPresentation: false,
            runtimeSettings: runtimeSettings, summaryBlocks: blocks,
            cellEnvironment: cellEnvironment, context: context, retryRelated: {})
        let hostingController = UIHostingController(rootView: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        func findCollectionView(in view: UIView) -> VideoDetailDetailCollectionView? {
            if let collectionView = view as? VideoDetailDetailCollectionView { return collectionView }
            for subview in view.subviews {
                if let found = findCollectionView(in: subview) { return found }
            }
            return nil
        }

        guard let collectionView = findCollectionView(in: hostingController.view) else {
            XCTFail("Expected VideoDetailDetailCollectionView")
            return
        }
        collectionView.layoutIfNeeded()
        let infoIndexPath = IndexPath(item: 0, section: 0)
        guard let infoCell = collectionView.cellForItem(at: infoIndexPath) as? VideoDetailInfoNativeCollectionViewCell else {
            XCTFail("Expected VideoDetailInfoNativeCollectionViewCell")
            return
        }
        let collapsedFrame = infoCell.frame
        XCTAssertEqual(collapsedFrame.minY, 12, accuracy: 2)
        XCTAssertGreaterThan(collapsedFrame.height, 44)

        guard let toggleControl = infoCell.contentView.subviews.first(where: { $0 is UIControl }) as? UIControl else {
            XCTFail("Expected header toggle UIControl")
            return
        }
        toggleControl.sendActions(for: .touchUpInside)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        collectionView.layoutIfNeeded()
        let expandedFrame = collectionView.cellForItem(at: infoIndexPath)?.frame ?? .zero
        XCTAssertEqual(expandedFrame.minY, 12, accuracy: 2)
        XCTAssertGreaterThan(expandedFrame.height, collapsedFrame.height + 60)

        toggleControl.sendActions(for: .touchUpInside)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        collectionView.layoutIfNeeded()
        let recollapsedFrame = collectionView.cellForItem(at: infoIndexPath)?.frame ?? .zero
        XCTAssertEqual(recollapsedFrame.minY, 12, accuracy: 2)
        XCTAssertEqual(recollapsedFrame.height, collapsedFrame.height, accuracy: 2)

        // When there is no description and the title fits within 1–2 lines, hide the expand button and use full width.
        var noDescSnapshot = VideoDetailDescriptionRenderSnapshot()
        noDescSnapshot.videoIdentity = "BVShortNoDesc"
        noDescSnapshot.titleText = "小米 18 Pro 深度评测"
        noDescSnapshot.descriptionText = "这个视频暂时没有简介。"
        noDescSnapshot.hasResolvedDetailMetadata = true
        let noDescStore = VideoDetailDescriptionRenderStore()
        noDescStore.update(noDescSnapshot)
        let shortMeasured = VideoDetailNativeInfoLayoutCalculator.measure(
            store: noDescStore, isExpanded: false, defaultExpanded: false,
            layoutWidth: 390, standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false,
            contentSizeCategory: .large, appThemeTintColor: .systemBlue, timestampDurationLimitSeconds: nil)
        XCTAssertFalse(shortMeasured.canToggle)
        XCTAssertEqual(shortMeasured.titleWidth, shortMeasured.contentWidth, accuracy: 0.5)

        let titleFont = AppTypography.Role.videoDetailTitle.uiFont(contentSizeCategory: .large)
        noDescSnapshot.titleText = "吴尚垠:龙队 半决赛你是咋了 咋连老萨这个白俄罗斯老头都打不过"
        noDescStore.update(noDescSnapshot)
        let twoLineMeasured = VideoDetailNativeInfoLayoutCalculator.measure(
            store: noDescStore, isExpanded: false, defaultExpanded: false,
            layoutWidth: 390, standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false,
            contentSizeCategory: .large, appThemeTintColor: .systemBlue, timestampDurationLimitSeconds: nil)
        XCTAssertFalse(twoLineMeasured.canToggle)
        XCTAssertGreaterThan(
            twoLineMeasured.titleHeight, titleFont.lineHeight * 1.5,
            "Two-line collapsed title must reserve full 2-line height instead of truncating at 1 line")

        noDescSnapshot.titleText = "这是一个超过两行折叠限制的超长视频标题测试文本，用于在没有视频简介时验证只有发生实际截断才会展示展开按钮"
        noDescStore.update(noDescSnapshot)
        let truncatedMeasured = VideoDetailNativeInfoLayoutCalculator.measure(
            store: noDescStore, isExpanded: false, defaultExpanded: false,
            layoutWidth: 390, standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false,
            contentSizeCategory: .large, appThemeTintColor: .systemBlue, timestampDurationLimitSeconds: nil)
        XCTAssertTrue(truncatedMeasured.canToggle)
        XCTAssertLessThan(truncatedMeasured.titleWidth, truncatedMeasured.contentWidth)
        XCTAssertGreaterThan(truncatedMeasured.titleHeight, titleFont.lineHeight * 1.5)
    }
    @MainActor func testDefaultExpandedDescriptionPlacesActionsAboveDescriptionWithAlignedTopPadding() {
        XCTAssertEqual(PlaybackDetailContentMetrics.topPadding, 20)

        let descriptionStore = VideoDetailDescriptionRenderStore()
        var snapshot = VideoDetailDescriptionRenderSnapshot()
        snapshot.videoIdentity = "BVDefaultExpand1"
        snapshot.bvidText = "BVDefaultExpand1"
        snapshot.titleText = "默认展开简介布局测试标题"
        snapshot.descriptionText = "第一段默认展开简介内容\n第二段默认展开简介内容"
        snapshot.viewCountText = "5.6万"
        snapshot.danmakuCountText = "128"
        snapshot.publishDateText = "2026-12-25"
        snapshot.hasResolvedDetailMetadata = true
        descriptionStore.update(snapshot)

        let relatedStore = VideoDetailRelatedRenderStore()
        relatedStore.update(
            related: (1...3).map { makeVideo(bvid: "BVDefExpRel\($0)", aid: 600 + $0, cid: 6000 + $0) },
            state: .loaded, lastLoadTimedOut: false)

        let dependencies = AppDependencies()
        let runtimeSettings = VideoDetailRuntimeSettingsStore().snapshot
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: .dark, appContentColorScheme: .dark, appThemeTintColor: .blue, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .defaultValue,
            standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false, markRelatedVideoNavigation: nil,
            openVideo: nil, prewarmVideoRoute: nil, openAppURL: nil, openVideoOwnerRoute: nil,
            shouldAllowVideoRouteTap: { true }, commentContentOwnerMID: nil)
        let context = VideoDetailDetailPageContext(
            tab: .detail, layoutWidth: 390, topInset: 0, bottomInset: 20, minimumPlayerHeight: 0,
            standardHorizontalInset: 16, topContentPadding: PlaybackDetailContentMetrics.topPadding, isActive: true,
            mountsSecondaryContent: true, contentRevision: 1, tabSwipeDriver: nil, contentTapGuard: nil,
            sheetDriver: nil, showsBottomEdgeEffect: false, showsTopEdgeEffect: false,
            showsVerticalScrollIndicator: true, usesSheetChrome: false, scrollAdjustment: nil,
            onScrollOffsetChange: nil, onScrollPhaseChange: nil)

        let nativeInfoSpec = VideoDetailNativeInfoSpec(
            descriptionStore: descriptionStore, defaultExpanded: true, commentTimestampJumpContext: nil)
        let blocks = [
            VideoDetailSummaryBlock(
                id: .info, estimatedHeight: 92, content: AnyView(EmptyView()), nativeInfo: nativeInfoSpec),
            VideoDetailSummaryBlock(id: .actions, estimatedHeight: 62, content: AnyView(Color.clear.frame(height: 62))),
            VideoDetailSummaryBlock(
                id: .expandedDescription, estimatedHeight: 44, content: AnyView(EmptyView()),
                nativeInfo: nativeInfoSpec),
        ]
        let host = VideoDetailDetailCollectionViewHost(
            store: relatedStore, detailBVID: "BVDefaultExpand1", usesPGCPlaceholderPresentation: false,
            runtimeSettings: runtimeSettings, summaryBlocks: blocks,
            cellEnvironment: cellEnvironment, context: context, retryRelated: {})
        let hostingController = UIHostingController(rootView: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        func findCollectionView(in view: UIView) -> VideoDetailDetailCollectionView? {
            if let collectionView = view as? VideoDetailDetailCollectionView { return collectionView }
            for subview in view.subviews {
                if let found = findCollectionView(in: subview) { return found }
            }
            return nil
        }

        guard let collectionView = findCollectionView(in: hostingController.view) else {
            XCTFail("Expected VideoDetailDetailCollectionView")
            return
        }
        collectionView.layoutIfNeeded()
        XCTAssertEqual(collectionView.numberOfItems(inSection: 0), 3)
        let infoCell = collectionView.cellForItem(at: IndexPath(item: 0, section: 0))
        let actionsCell = collectionView.cellForItem(at: IndexPath(item: 1, section: 0))
        let expandedCell = collectionView.cellForItem(at: IndexPath(item: 2, section: 0))
        let headerCell = collectionView.cellForItem(at: IndexPath(item: 0, section: 1))
        let firstRelatedCell = collectionView.cellForItem(at: IndexPath(item: 0, section: 2))
        XCTAssertTrue(infoCell is VideoDetailInfoNativeCollectionViewCell)
        XCTAssertTrue(expandedCell is VideoDetailExpandedDescriptionCollectionViewCell)
        XCTAssertEqual(actionsCell?.clipsToBounds, false)
        XCTAssertEqual(actionsCell?.contentView.clipsToBounds, false)
        XCTAssertEqual(infoCell?.frame.minY ?? 0, 20, accuracy: 2)
        XCTAssertEqual(
            (actionsCell?.frame.minY ?? 0) - (infoCell?.frame.maxY ?? 0),
            VideoDetailSummarySpacingPolicy.infoToActions, accuracy: 2)
        XCTAssertEqual(
            (expandedCell?.frame.minY ?? 0) - (actionsCell?.frame.maxY ?? 0),
            VideoDetailSummarySpacingPolicy.actionsToDescription, accuracy: 2)
        XCTAssertGreaterThan(expandedCell?.frame.height ?? 0, 24)
        XCTAssertEqual(
            (headerCell?.frame.minY ?? 0) - (expandedCell?.frame.maxY ?? 0),
            VideoDetailRelatedStyle.sectionTopPadding, accuracy: 2)
        XCTAssertEqual(
            (firstRelatedCell?.frame.minY ?? 0) - (headerCell?.frame.maxY ?? 0),
            VideoDetailRelatedStyle.sectionSpacing, accuracy: 2)
    }
    @MainActor func testEmptyInteractionNoticeAddsZeroGhostSpacing() {
        let interactionStore = VideoDetailInteractionRenderStore()
        let placeholderStore = VideoDetailPlayerPlaceholderRenderStore()
        var measuredHeight: CGFloat = 0
        let root = VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: VideoDetailActionStrip.Metrics.rowHeight)
            VideoDetailInteractionNotice(store: interactionStore)
            VideoDetailPlayURLNotice(placeholderStore: placeholderStore, retry: {})
        }
        .frame(width: 358, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _, newValue in
            measuredHeight = newValue
        }
        let hostingController = UIHostingController(rootView: root)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 200))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(measuredHeight, VideoDetailActionStrip.Metrics.rowHeight, accuracy: 1)
    }
    func testMoreMenuWatchLaterPolicySkipsEagerPrefetchAndMapsStates() {
        XCTAssertFalse(VideoDetailMoreMenuWatchLaterPolicy.prefetchesOnAppear)
        XCTAssertEqual(
            VideoDetailMoreMenuWatchLaterPolicy.menuTitle(
                isLoggedIn: false, isBusy: false, isLoading: false, effectiveAdded: nil),
            "登录后使用稍后再看")
        XCTAssertEqual(
            VideoDetailMoreMenuWatchLaterPolicy.menuTitle(
                isLoggedIn: true, isBusy: false, isLoading: false, effectiveAdded: nil),
            "添加到稍后再看")
        XCTAssertEqual(
            VideoDetailMoreMenuWatchLaterPolicy.menuTitle(
                isLoggedIn: true, isBusy: false, isLoading: false, effectiveAdded: true),
            "从稍后再看移除")
        XCTAssertEqual(
            VideoDetailMoreMenuWatchLaterPolicy.systemImage(effectiveAdded: true), "clock.badge.checkmark")
        XCTAssertEqual(VideoDetailMoreMenuWatchLaterPolicy.systemImage(effectiveAdded: nil), "clock")
        XCTAssertEqual(VideoDetailRelatedStyle.initialSyncPrepareRowLimit, 6)
        XCTAssertEqual(VideoDetailRelatedStyle.standardPrefetchArtworkLimit, 6)
        XCTAssertEqual(VideoDetailRelatedStyle.compactPrefetchArtworkLimit, 3)
    }
    @MainActor func testNativeCompactEntryCellRendersWithoutSwiftUIHostAndHandlesStepAndSheet() {
        let ep1 = VideoDetailCompactSelectionItem(
            id: 1, displayTitle: "第一集", numberLabel: "第1集", durationText: "10:00", badgeText: nil,
            coverURLString: nil, isSelected: true, isSelectable: true,
            selectVideo: makeVideo(bvid: "BVSeason1", aid: 701, cid: 7001), sectionID: "s1")
        let ep2 = VideoDetailCompactSelectionItem(
            id: 2, displayTitle: "第二集", numberLabel: "第2集", durationText: "12:00", badgeText: nil,
            coverURLString: nil, isSelected: false, isSelectable: true,
            selectVideo: makeVideo(bvid: "BVSeason2", aid: 702, cid: 7002), sectionID: "s1")

        var steppedItemID: Int?
        var presentedSheetTitle: String?
        let spec = VideoDetailNativeCompactEntrySpec(
            sectionTitle: "合集", sheetTitle: "测试合集", countUnit: "集",
            collectionTitle: "测试合集", items: [ep1, ep2],
            accessibilityIdentifier: "video.detail.seasonMenu.compact",
            selectItem: { item in steppedItemID = item.id })

        let store = VideoDetailRelatedRenderStore()
        store.update(
            related: (1...12).map { makeVideo(bvid: "BVCompactRel\($0)", aid: 800 + $0, cid: 8000 + $0) },
            state: .loaded, lastLoadTimedOut: false)

        let dependencies = AppDependencies()
        let runtimeSettings = VideoDetailRuntimeSettingsStore().snapshot
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: .light, appContentColorScheme: nil, appThemeTintColor: .blue, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .defaultValue,
            standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false, markRelatedVideoNavigation: nil,
            openVideo: nil, prewarmVideoRoute: nil, openAppURL: nil, openVideoOwnerRoute: nil,
            shouldAllowVideoRouteTap: { true }, commentContentOwnerMID: nil)
        let context = VideoDetailDetailPageContext(
            tab: .detail, layoutWidth: 390, topInset: 0, bottomInset: 20, minimumPlayerHeight: 0,
            standardHorizontalInset: 16, topContentPadding: PlaybackDetailContentMetrics.topPadding, isActive: true,
            mountsSecondaryContent: true, contentRevision: 1, tabSwipeDriver: nil, contentTapGuard: nil,
            sheetDriver: nil, showsBottomEdgeEffect: false, showsTopEdgeEffect: false,
            showsVerticalScrollIndicator: true, usesSheetChrome: false, scrollAdjustment: nil,
            onScrollOffsetChange: nil, onScrollPhaseChange: nil)

        let blocks = [
            VideoDetailSummaryBlock(
                id: .ugcSeason, estimatedHeight: 72, content: AnyView(EmptyView()), nativeCompactEntry: spec)
        ]
        let host = VideoDetailDetailCollectionViewHost(
            store: store, detailBVID: "BVSeason1", usesPGCPlaceholderPresentation: false,
            runtimeSettings: runtimeSettings, summaryBlocks: blocks,
            cellEnvironment: cellEnvironment, context: context, retryRelated: {},
            onPresentSelectionSheet: { payload in presentedSheetTitle = payload.sheetTitle })
        let hostingController = UIHostingController(rootView: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))

        func findCollectionView(in view: UIView) -> VideoDetailDetailCollectionView? {
            if let collectionView = view as? VideoDetailDetailCollectionView { return collectionView }
            for subview in view.subviews {
                if let found = findCollectionView(in: subview) { return found }
            }
            return nil
        }

        guard let collectionView = findCollectionView(in: hostingController.view) else {
            XCTFail("Expected VideoDetailDetailCollectionView")
            return
        }
        collectionView.layoutIfNeeded()
        guard
            let entryCell = collectionView.cellForItem(at: IndexPath(item: 0, section: 0))
                as? VideoDetailCompactEntryNativeCollectionViewCell
        else {
            XCTFail("Expected VideoDetailCompactEntryNativeCollectionViewCell")
            return
        }
        XCTAssertGreaterThanOrEqual(entryCell.frame.height, 70)

        func collectControls(in view: UIView) -> [UIControl] {
            var result: [UIControl] = []
            if let control = view as? UIControl { result.append(control) }
            for sub in view.subviews { result.append(contentsOf: collectControls(in: sub)) }
            return result
        }
        let controls = collectControls(in: entryCell.contentView)
        guard
            let cardTap = controls.first(where: { $0.accessibilityIdentifier == "video.detail.seasonMenu.compact" }),
            let nextButton = controls.first(where: { $0.accessibilityLabel == "下一集" }),
            let prevButton = controls.first(where: { $0.accessibilityLabel == "上一集" })
        else {
            XCTFail("Expected cardTap, prevButton, and nextButton controls")
            return
        }
        XCTAssertFalse(prevButton.isEnabled)
        XCTAssertTrue(nextButton.isEnabled)

        cardTap.sendActions(for: .touchUpInside)
        XCTAssertEqual(presentedSheetTitle, "测试合集")

        nextButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(steppedItemID, 2)
    }
    @MainActor func testNativeActionsCellRendersWithoutSwiftUIHostAndHandlesInteractionsAndNotices() {
        let descriptionStore = VideoDetailDescriptionRenderStore()
        var descSnapshot = VideoDetailDescriptionRenderSnapshot()
        descSnapshot.videoIdentity = "BVNativeActions1"
        descSnapshot.bvidText = "BVNativeActions1"
        descSnapshot.titleText = "纯 UIKit 操作行测试视频"
        descSnapshot.owner = VideoOwner(mid: 12345, name: "测试UP主", face: nil)
        descSnapshot.canFavorite = true
        descSnapshot.shareURL = URL(string: "https://www.bilibili.com/video/BVNativeActions1")
        descSnapshot.shareSubject = "纯 UIKit 操作行测试视频"
        descSnapshot.likeCount = 1280
        descSnapshot.coinCount = 320
        descSnapshot.favoriteCount = 640
        descSnapshot.hasResolvedDetailMetadata = true
        descriptionStore.update(descSnapshot)

        let interactionStore = VideoDetailInteractionRenderStore()
        let placeholderStore = VideoDetailPlayerPlaceholderRenderStore()
        let relatedStore = VideoDetailRelatedRenderStore()
        relatedStore.update(
            related: (1...4).map { makeVideo(bvid: "BVActRel\($0)", aid: 900 + $0, cid: 9000 + $0) },
            state: .loaded, lastLoadTimedOut: false)

        var followCount = 0
        var likeCount = 0
        var coinCount = 0
        var favoriteCount = 0
        var repostCount = 0
        var tripleCount = 0
        let spec = VideoDetailNativeActionsSpec(
            descriptionStore: descriptionStore,
            interactionStore: interactionStore,
            placeholderStore: placeholderStore,
            aid: 99999,
            showsNetworkDiagnosticsButton: false,
            onFollow: { followCount += 1 },
            onLike: { likeCount += 1 },
            onCoin: { coinCount += 1 },
            onFavorite: { favoriteCount += 1 },
            onRepost: { repostCount += 1 },
            onTripleAction: { tripleCount += 1 },
            onOpenDanmakuComposer: nil,
            onShowNetworkDiagnostics: {},
            onRetryPlayURL: {},
            onNoticeMessage: { _ in })

        let dependencies = AppDependencies()
        let runtimeSettings = VideoDetailRuntimeSettingsStore().snapshot
        let cellEnvironment = VideoDetailDetailCellEnvironment(
            dependencies: dependencies, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore,
            colorScheme: .light, appContentColorScheme: nil, appThemeTintColor: .blue, dynamicTypeSize: .large,
            actionButtonStyle: .plain, showsActionCounts: true, videoCoverAspectRatio: .defaultValue,
            standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false, markRelatedVideoNavigation: nil,
            openVideo: nil, prewarmVideoRoute: nil, openAppURL: nil, openVideoOwnerRoute: nil,
            shouldAllowVideoRouteTap: { true }, commentContentOwnerMID: 12345)
        let context = VideoDetailDetailPageContext(
            tab: .detail, layoutWidth: 390, topInset: 0, bottomInset: 20, minimumPlayerHeight: 0,
            standardHorizontalInset: 16, topContentPadding: PlaybackDetailContentMetrics.topPadding, isActive: true,
            mountsSecondaryContent: true, contentRevision: 1, tabSwipeDriver: nil, contentTapGuard: nil,
            sheetDriver: nil, showsBottomEdgeEffect: false, showsTopEdgeEffect: false,
            showsVerticalScrollIndicator: true, usesSheetChrome: false, scrollAdjustment: nil,
            onScrollOffsetChange: nil, onScrollPhaseChange: nil)

        let blocks = [
            VideoDetailSummaryBlock(
                id: .actions, estimatedHeight: VideoDetailActionStrip.Metrics.rowHeight,
                content: AnyView(EmptyView()), nativeActions: spec)
        ]
        let host = VideoDetailDetailCollectionViewHost(
            store: relatedStore, detailBVID: "BVNativeActions1", usesPGCPlaceholderPresentation: false,
            runtimeSettings: runtimeSettings, summaryBlocks: blocks,
            cellEnvironment: cellEnvironment, context: context, retryRelated: {})
        let hostingController = UIHostingController(rootView: host)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
        window.rootViewController = hostingController
        window.makeKeyAndVisible()
        hostingController.view.frame = window.bounds
        hostingController.view.setNeedsLayout()
        hostingController.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))

        func findCollectionView(in view: UIView) -> VideoDetailDetailCollectionView? {
            if let collectionView = view as? VideoDetailDetailCollectionView { return collectionView }
            for subview in view.subviews {
                if let found = findCollectionView(in: subview) { return found }
            }
            return nil
        }

        guard let collectionView = findCollectionView(in: hostingController.view) else {
            XCTFail("Expected VideoDetailDetailCollectionView")
            return
        }
        collectionView.layoutIfNeeded()
        let actionsIndexPath = IndexPath(item: 0, section: 0)
        guard
            let actionsCell = collectionView.cellForItem(at: actionsIndexPath)
                as? VideoDetailActionsNativeCollectionViewCell
        else {
            XCTFail("Expected VideoDetailActionsNativeCollectionViewCell")
            return
        }
        XCTAssertFalse(actionsCell.clipsToBounds)
        XCTAssertFalse(actionsCell.contentView.clipsToBounds)
        // Compact portrait renders dedicated creator identity row (44pt) + calibrated spacing + 4 circular actions (44pt).
        let expectedCompactHeight =
            VideoDetailActionStrip.Metrics.rowHeight * 2 + VideoDetailSummarySpacingPolicy.compactOwnerToActions
        XCTAssertEqual(actionsCell.frame.height, expectedCompactHeight, accuracy: 1)

        func collectViews(in view: UIView) -> [UIView] {
            var result: [UIView] = [view]
            for sub in view.subviews { result.append(contentsOf: collectViews(in: sub)) }
            return result
        }
        let allSubviews = collectViews(in: actionsCell.contentView)
        XCTAssertFalse(
            allSubviews.contains { String(describing: type(of: $0)).contains("HostingView") },
            "Pure UIKit actions cell must not embed any SwiftUI HostingView")

        let controls = allSubviews.compactMap { $0 as? UIControl }
        let buttons = allSubviews.compactMap { $0 as? UIButton }
        guard
            let ownerProfileControl = controls.first(where: { $0.accessibilityIdentifier == "video.detail.ownerMenu" }),
            let followButton = buttons.first(where: { $0.accessibilityIdentifier == "video.detail.ownerMenu.follow" }),
            let likeButton = buttons.first(where: { $0.accessibilityIdentifier == "video.detail.like" }),
            let coinButton = buttons.first(where: { $0.accessibilityIdentifier == "video.detail.coin" }),
            let favoriteButton = buttons.first(where: { $0.accessibilityIdentifier == "video.detail.favorite" }),
            let repostButton = buttons.first(where: { $0.accessibilityIdentifier == "video.detail.repost" }),
            let moreButton = buttons.first(where: { $0.accessibilityIdentifier == "video.detail.more" })
        else {
            XCTFail("Expected creator profile, follow button, and all 5 native action strip buttons")
            return
        }
        XCTAssertTrue(ownerProfileControl.isUserInteractionEnabled)
        XCTAssertLessThan(favoriteButton.frame.maxX, repostButton.frame.minX)
        XCTAssertLessThan(repostButton.frame.maxX, moreButton.frame.minX)
        XCTAssertNotNil(moreButton.menu)
        XCTAssertEqual(moreButton.menu?.children.count, 2)

        followButton.sendActions(for: .touchUpInside)
        likeButton.sendActions(for: .touchUpInside)
        coinButton.sendActions(for: .touchUpInside)
        favoriteButton.sendActions(for: .touchUpInside)
        repostButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(followCount, 1)
        XCTAssertEqual(likeCount, 1)
        XCTAssertEqual(coinCount, 1)
        XCTAssertEqual(favoriteCount, 1)
        XCTAssertEqual(repostCount, 1)
        XCTAssertEqual(tripleCount, 0)

        var likedState = VideoInteractionState()
        likedState.isLiked = true
        interactionStore.update(
            interactionState: likedState, interactionMessage: "已完成一键三连",
            isMutatingInteraction: false, isMutatingLike: false, isMutatingCoin: false,
            isMutatingFavorite: false, isMutatingFollow: false, playbackFallbackMessage: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        collectionView.layoutIfNeeded()

        let expandedHeight = collectionView.cellForItem(at: actionsIndexPath)?.frame.height ?? 0
        XCTAssertGreaterThanOrEqual(
            expandedHeight,
            VideoDetailActionStrip.Metrics.rowHeight
                + VideoDetailSummarySpacingPolicy.noticeTopSpacing
                + VideoDetailNoticePresentationPolicy.minimumNoticeHeight - 1)
        XCTAssertTrue(likeButton.accessibilityTraits.contains(.selected))

        let wideLayout = VideoDetailNativeActionsLayoutCalculator.measure(
            spec: spec, layoutWidth: 720, standardHorizontalInset: 24, isDuoUnfoldedInnerDisplay: true,
            actionButtonStyle: .liquidGlass, showsActionCounts: true, contentSizeCategory: .large,
            isAccessibilityDynamicType: false, activeFallbackMessage: nil, activeInteractionMessage: nil)
        XCTAssertTrue(wideLayout.usesWideOwnerStrip)
        XCTAssertEqual(wideLayout.totalHeight, VideoDetailActionStrip.Metrics.rowHeight, accuracy: 1)

        // Regression test: cancelling an in-flight avatar load in prepareForReuse() must reset URL tracking
        // so re-configuring the cell with the same avatar URL still loads and displays the image.
        let avatarURLString = "https://example.com/native-avatar-reuse-test.jpg"
        let pixelSize = VideoDetailActionStrip.Metrics.avatarPixelSize
        let resolvedAvatar = AvatarRemoteImageURLCache.resolve(urlString: avatarURLString, pixelSize: pixelSize)
        var avatarSnapshot = descSnapshot
        avatarSnapshot.owner = VideoOwner(mid: 12345, name: "测试UP主", face: avatarURLString)
        descriptionStore.update(avatarSnapshot)
        let reuseLayout = VideoDetailNativeActionsLayoutCalculator.measure(
            spec: spec, layoutWidth: 390, standardHorizontalInset: 16, isDuoUnfoldedInnerDisplay: false,
            actionButtonStyle: .plain, showsActionCounts: true, contentSizeCategory: .large,
            isAccessibilityDynamicType: false, activeFallbackMessage: nil, activeInteractionMessage: nil)
        let testCell = VideoDetailActionsNativeCollectionViewCell(frame: CGRect(x: 0, y: 0, width: 390, height: 44))
        let stateController = VideoDetailNativeActionsStateController()
        testCell.configure(
            layout: reuseLayout, spec: spec, environment: cellEnvironment, stateController: stateController,
            animatedTransitions: false)
        XCTAssertFalse(testCell.isShowingCompactOwnerAvatarImageForTesting)

        testCell.prepareForReuse()

        if let cacheURL = resolvedAvatar.thumbnailURL ?? resolvedAvatar.sourceURL {
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20))
            let stubAvatar = renderer.image { ctx in
                UIColor.systemPink.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            }
            let scale = testCell.traitCollection.displayScale > 0 ? testCell.traitCollection.displayScale : 3
            let cacheKey = RemoteImageDecodedMemoryStore.cacheKeyString(
                for: cacheURL, scale: scale, targetPixelSize: pixelSize, decodePolicy: .standard)
            RemoteImageDecodedMemoryStore.shared.store(
                stubAvatar, forCacheKey: cacheKey,
                identity: cacheURL.absoluteString.biliImageCacheIdentityURLString(),
                sourcePixelSize: CGSize(width: 20, height: 20))
        }
        testCell.configure(
            layout: reuseLayout, spec: spec, environment: cellEnvironment, stateController: stateController,
            animatedTransitions: false)
        XCTAssertTrue(
            testCell.isShowingCompactOwnerAvatarImageForTesting,
            "Avatar view must reload and display image when reconfigured with same URL after prepareForReuse()")
    }
    private func makeVideo(bvid: String, aid: Int, cid: Int, pages: [VideoPage]? = nil, ugcSeason: UgcSeason? = nil)
        -> VideoItem
    {
        VideoItem(
            bvid: bvid, aid: aid, title: bvid, pic: nil, desc: nil, duration: 120, pubdate: nil, owner: nil, stat: nil,
            cid: cid, pages: pages, dimension: nil, ugcSeason: ugcSeason)
    }
}
