import CoreGraphics
import UIKit
import XCTest

@testable import bili

/// Home portrait player (Issue #78): mode selection, ratio decisions, paging and feed pagination.
final class PortraitPlaybackModeTests: XCTestCase {
    // MARK: - Fixtures

    private func video(
        _ bvid: String, cid: Int? = nil, pages: [VideoPage]? = nil, dimension: VideoDimension? = nil,
        pgcEpisodeID: Int? = nil
    ) -> VideoItem {
        VideoItem(
            bvid: bvid, aid: 1, title: "title-\(bvid)", pic: nil, desc: nil, duration: 60, pubdate: nil, owner: nil,
            stat: nil, cid: cid, pages: pages, dimension: dimension, pgcEpisodeID: pgcEpisodeID)
    }
    private func page(cid: Int, width: Int, height: Int, rotate: Int = 0) -> VideoPage {
        VideoPage(
            cid: cid, page: 1, part: nil, duration: 60,
            dimension: VideoDimension(width: width, height: height, rotate: rotate))
    }

    // MARK: - Setting

    @MainActor func testPlaybackModeDefaultsToClassicAndPersists() {
        let suite = "PortraitPlaybackModeTests.mode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.homeVideoPlaybackMode, .classic)
        store.setHomeVideoPlaybackMode(.portrait)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).homeVideoPlaybackMode, .portrait)
        defaults.set("unknown", forKey: "cc.bili.home.videoPlaybackMode.v1")
        XCTAssertEqual(LibraryStore(userDefaults: defaults).homeVideoPlaybackMode, .classic)
    }
    @MainActor func testPortraitFeedControlsDefaultToPinnedAndPersistIndependentlyOfProgressBar() throws {
        let suite = "PortraitPlaybackModeTests.pinning.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(store.portraitFeedControlsPinned)
        store.setPortraitFeedControlsPinned(false)
        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(restored.portraitFeedControlsPinned)
        restored.setShowsVideoDetailPinnedProgressBar(true)
        XCTAssertFalse(restored.portraitFeedControlsPinned)
        restored.setPortraitFeedControlsPinned(true)
        let reopened = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(reopened.portraitFeedControlsPinned)
        XCTAssertTrue(reopened.showsVideoDetailPinnedProgressBar)
        XCTAssertEqual(reopened.homeVideoPlaybackMode, .classic)
    }
    @MainActor func testPortraitFeedControlsUpdateBoundRuntimeSettings() async throws {
        let suite = "PortraitPlaybackModeTests.runtime.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        let runtime = VideoDetailRuntimeSettingsStore()
        XCTAssertTrue(runtime.portraitFeedControlsPinned)
        store.setPortraitFeedControlsPinned(false)
        runtime.bind(store)
        XCTAssertFalse(runtime.portraitFeedControlsPinned)
        for pinned in [true, false] {
            store.setPortraitFeedControlsPinned(pinned)
            // RuntimeSettingsObserver enqueues its refresh on the main queue.
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
            XCTAssertEqual(runtime.portraitFeedControlsPinned, pinned)
        }
    }
    @MainActor func testPortraitInteractionCountsDefaultOffAndPersistIndependently() throws {
        let suite = "PortraitPlaybackModeTests.counts.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.showsPortraitInteractionCounts)
        store.setPortraitFeedControlsPinned(false)
        store.setShowsPortraitInteractionCounts(true)
        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(restored.showsPortraitInteractionCounts)
        XCTAssertFalse(restored.portraitFeedControlsPinned)
        XCTAssertFalse(restored.showsVideoDetailActionCounts)
        let archive = SettingsBackupService.exportArchive(from: defaults)
        XCTAssertEqual(archive.entries["cc.bili.videoDetail.showsPortraitInteractionCounts.v1"], .bool(true))
        restored.setShowsVideoDetailActionCounts(true)
        restored.setPortraitFeedControlsPinned(true)
        restored.setShowsPortraitInteractionCounts(false)
        let reopened = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(reopened.showsPortraitInteractionCounts)
        XCTAssertTrue(reopened.portraitFeedControlsPinned)
        XCTAssertTrue(reopened.showsVideoDetailActionCounts)
    }
    @MainActor func testPortraitInteractionCountsUpdateBoundRuntimeSettingsIndependently() async throws {
        let suite = "PortraitPlaybackModeTests.countsRuntime.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        let runtime = VideoDetailRuntimeSettingsStore()
        XCTAssertFalse(runtime.showsPortraitInteractionCounts)
        store.setShowsVideoDetailActionCounts(true)
        runtime.bind(store)
        XCTAssertFalse(runtime.showsPortraitInteractionCounts)
        XCTAssertTrue(runtime.showsActionCounts)
        for enabled in [true, false] {
            store.setShowsPortraitInteractionCounts(enabled)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
            XCTAssertEqual(runtime.showsPortraitInteractionCounts, enabled)
            XCTAssertTrue(runtime.portraitFeedControlsPinned)
            XCTAssertTrue(runtime.showsActionCounts)
        }
    }
    func testUploaderRowShowsUploaderFollowersAndTitle() {
        let owner = VideoOwner(mid: 7, name: "UP", face: nil)
        let full = PortraitFeedUploaderRowContent(owner: owner, fanCountText: "粉丝 1.2万", title: "  标题  ")
        XCTAssertEqual(full.uploader, owner)
        XCTAssertEqual(full.followerText, "粉丝 1.2万")
        XCTAssertEqual(full.title, "标题")
        // Before the profile loads the count is unknown and stays hidden.
        let loading = PortraitFeedUploaderRowContent(owner: owner, fanCountText: "粉丝 -", title: "标题")
        XCTAssertNil(loading.followerText)
        XCTAssertTrue(loading.isVisible)
        // Without an uploader the title still shows; without both the row is hidden.
        let titleOnly = PortraitFeedUploaderRowContent(owner: nil, fanCountText: "粉丝 1.2万", title: "标题")
        XCTAssertNil(titleOnly.uploader)
        XCTAssertNil(titleOnly.followerText)
        XCTAssertTrue(titleOnly.isVisible)
        XCTAssertFalse(PortraitFeedUploaderRowContent(owner: nil, fanCountText: "粉丝 -", title: " ").isVisible)
    }
    func testContentNoticeComesFromArgueInfo() throws {
        let json = #"{"bvid":"BV1","title":"t","argue_info":{"argue_msg":"含AI生成内容","argue_type":0,"argue_link":""}}"#
        let item = try JSONDecoder().decode(VideoItem.self, from: Data(json.utf8))
        XCTAssertEqual(item.contentNotice, "含AI生成内容")
        let empty = #"{"bvid":"BV1","title":"t","argue_info":{"argue_msg":"","argue_type":0}}"#
        XCTAssertNil(try JSONDecoder().decode(VideoItem.self, from: Data(empty.utf8)).contentNotice)
        let odd = #"{"bvid":"BV1","title":"t","argue_info":{"argue_msg":3}}"#
        XCTAssertNil(try JSONDecoder().decode(VideoItem.self, from: Data(odd.utf8)).contentNotice)
        let row = PortraitFeedUploaderRowContent(owner: nil, fanCountText: "粉丝 -", title: "", notice: " 含AI生成内容 ")
        XCTAssertEqual(row.notice, "含AI生成内容")
        XCTAssertTrue(row.isVisible)
        // The full detail's notice survives merging into a feed card's item.
        let card = video("BV1")
        XCTAssertEqual(card.mergingFilledValues(from: item).contentNotice, "含AI生成内容")
    }
    func testPlaybackModeIsIncludedInSettingsBackup() {
        XCTAssertTrue(SettingsBackupKeyFilter.isEligibleKey("cc.bili.home.videoPlaybackMode.v1"))
    }
    func testPlaybackModeTitles() {
        XCTAssertEqual(HomeVideoPlaybackMode.allCases.map(\.title), ["经典", "自动", "竖屏"])
    }

    // MARK: - Ratio and mode decisions

    func testMetadataRatioPrefersCurrentPage() throws {
        let item = video(
            "BV1", cid: 2, pages: [page(cid: 1, width: 1920, height: 1080), page(cid: 2, width: 1080, height: 1920)],
            dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
        let ratio = try XCTUnwrap(HomePortraitPlaybackPolicy.metadataAspectRatio(for: item))
        XCTAssertEqual(ratio, 1080.0 / 1920.0, accuracy: 0.0001)
    }
    func testMetadataRatioFallsBackToFirstPageThenVideo() throws {
        let firstPage = video("BV1", cid: 99, pages: [page(cid: 1, width: 1080, height: 1920)])
        XCTAssertLessThan(try XCTUnwrap(HomePortraitPlaybackPolicy.metadataAspectRatio(for: firstPage)), 0.9)
        let videoOnly = video("BV2", dimension: VideoDimension(width: 1280, height: 720, rotate: nil))
        XCTAssertGreaterThan(try XCTUnwrap(HomePortraitPlaybackPolicy.metadataAspectRatio(for: videoOnly)), 1)
        XCTAssertNil(HomePortraitPlaybackPolicy.metadataAspectRatio(for: video("BV3")))
    }
    func testMetadataRatioAppliesRotation() throws {
        let rotated = video("BV1", cid: 1, pages: [page(cid: 1, width: 1920, height: 1080, rotate: 1)])
        XCTAssertLessThan(try XCTUnwrap(HomePortraitPlaybackPolicy.metadataAspectRatio(for: rotated)), 0.9)
    }
    func testStreamRatioIgnoresMissingSizes() throws {
        XCTAssertNil(HomePortraitPlaybackPolicy.streamAspectRatio(width: nil, height: 1920))
        XCTAssertNil(HomePortraitPlaybackPolicy.streamAspectRatio(width: 0, height: 1920))
        let ratio = try XCTUnwrap(HomePortraitPlaybackPolicy.streamAspectRatio(width: 720, height: 1280))
        XCTAssertEqual(ratio, 0.5625, accuracy: 0.0001)
    }
    func testStreamRatioReadsPreloadedPlayInfo() throws {
        let json = """
            {"code":0,"quality":80,"dash":{"duration":60,"video":[
            {"id":80,"baseUrl":"https://upos.example.com/v.m4s","bandwidth":1000,"codecs":"avc1.640032",
            "width":1080,"height":1920}],"audio":[]}}
            """
        let data = try JSONDecoder().decode(PlayURLData.self, from: Data(json.utf8))
        let ratio = try XCTUnwrap(HomePortraitPlaybackPolicy.streamAspectRatio(of: data))
        XCTAssertTrue(HomePortraitPlaybackPolicy.opensPortraitFeed(mode: .automatic, aspectRatio: ratio))
        XCTAssertNil(HomePortraitPlaybackPolicy.streamAspectRatio(of: nil))
    }
    func testModeDecision() {
        XCTAssertFalse(HomePortraitPlaybackPolicy.opensPortraitFeed(mode: .classic, aspectRatio: 0.5))
        XCTAssertTrue(HomePortraitPlaybackPolicy.opensPortraitFeed(mode: .portrait, aspectRatio: 16.0 / 9))
        XCTAssertTrue(HomePortraitPlaybackPolicy.opensPortraitFeed(mode: .portrait, aspectRatio: nil))
        XCTAssertTrue(HomePortraitPlaybackPolicy.opensPortraitFeed(mode: .automatic, aspectRatio: 0.5625))
        XCTAssertFalse(HomePortraitPlaybackPolicy.opensPortraitFeed(mode: .automatic, aspectRatio: 1))
        XCTAssertFalse(HomePortraitPlaybackPolicy.opensPortraitFeed(mode: .automatic, aspectRatio: 16.0 / 9))
        // Unknown size keeps the classic flow, so automatic mode never pulls a page into fullscreen later.
        XCTAssertFalse(HomePortraitPlaybackPolicy.opensPortraitFeed(mode: .automatic, aspectRatio: nil))
    }
    func testOnlyRegularVideosAreEligible() {
        XCTAssertTrue(HomePortraitPlaybackPolicy.isEligible(video("BV1")))
        XCTAssertFalse(HomePortraitPlaybackPolicy.isEligible(video("  ")))
        XCTAssertFalse(HomePortraitPlaybackPolicy.isEligible(video("BV2", pgcEpisodeID: 5)))
    }
    func testEnvironmentOnlyAllowsUprightPhones() {
        let phone = CGSize(width: 440, height: 956)
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: phone, isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: false))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: phone, isDeviceLandscape: true,
                allowsUnrestrictedRootOrientation: false))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .pad, windowSize: CGSize(width: 820, height: 1180), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: true))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 956, height: 440), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: false))
        // iPhone Duo folded cover and unfolded inner screen keep the classic flow.
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 500, height: 900), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: false))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 669, height: 951), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: false))
    }

    // MARK: - Paging policy

    func testPagingDirectionFollowsFinger() {
        XCTAssertEqual(PortraitFeedPagingPolicy.direction(forTranslation: -10), .next)
        XCTAssertEqual(PortraitFeedPagingPolicy.direction(forTranslation: 10), .previous)
        XCTAssertNil(PortraitFeedPagingPolicy.direction(forTranslation: 0))
    }
    func testPagingCommitsOnDistanceOrFlick() {
        let height: CGFloat = 900
        XCTAssertTrue(
            PortraitFeedPagingPolicy.shouldCommit(
                translationY: -200, velocityY: 0, containerHeight: height, hasNeighbor: true))
        XCTAssertFalse(
            PortraitFeedPagingPolicy.shouldCommit(
                translationY: -60, velocityY: -100, containerHeight: height, hasNeighbor: true))
        XCTAssertTrue(
            PortraitFeedPagingPolicy.shouldCommit(
                translationY: -40, velocityY: -1200, containerHeight: height, hasNeighbor: true))
        XCTAssertTrue(
            PortraitFeedPagingPolicy.shouldCommit(
                translationY: 220, velocityY: 0, containerHeight: height, hasNeighbor: true))
    }
    func testPagingCancelsOnBackFlickOrMissingNeighbor() {
        XCTAssertFalse(
            PortraitFeedPagingPolicy.shouldCommit(
                translationY: -400, velocityY: 1200, containerHeight: 900, hasNeighbor: true))
        XCTAssertFalse(
            PortraitFeedPagingPolicy.shouldCommit(
                translationY: 400, velocityY: -1200, containerHeight: 900, hasNeighbor: true))
        XCTAssertFalse(
            PortraitFeedPagingPolicy.shouldCommit(
                translationY: -600, velocityY: -2000, containerHeight: 900, hasNeighbor: false))
        XCTAssertEqual(
            PortraitFeedPagingPolicy.displayedOffset(translationY: -100, hasNeighbor: false),
            -100 * PortraitFeedPagingPolicy.rubberBandFactor)
        XCTAssertEqual(PortraitFeedPagingPolicy.displayedOffset(translationY: -100, hasNeighbor: true), -100)
    }
    func testFeedItemsStartAtTappedVideoAndKeepOrder() {
        let candidates = [video("A"), video("B"), video("B"), video("C", pgcEpisodeID: 1), video("D")]
        let tapped = video("B", cid: 42)
        let initial = PortraitFeedPagingPolicy.initialItems(start: tapped, candidates: candidates)
        XCTAssertEqual(initial.items.map(\.bvid), ["A", "B", "D"])
        XCTAssertEqual(initial.index, 1)
        XCTAssertEqual(initial.items[initial.index].cid, 42)
        let missing = PortraitFeedPagingPolicy.initialItems(start: video("Z"), candidates: candidates)
        XCTAssertEqual(missing.items.map(\.bvid), ["Z", "A", "B", "D"])
        XCTAssertEqual(missing.index, 0)
    }
    func testAppendedItemsFollowTheSourceTail() {
        let existing = [video("A"), video("B")]
        let grown = [video("A"), video("B"), video("C"), video("A"), video("D")]
        XCTAssertEqual(
            PortraitFeedPagingPolicy.appendedItems(existing: existing, sourceVideos: grown).map(\.bvid), ["C", "D"])
        // A refreshed source does not reorder what was already shown.
        let replaced = [video("X"), video("B"), video("Y")]
        XCTAssertEqual(
            PortraitFeedPagingPolicy.appendedItems(existing: existing, sourceVideos: replaced).map(\.bvid), ["Y"])
        let unrelated = [video("X"), video("Y")]
        XCTAssertEqual(
            PortraitFeedPagingPolicy.appendedItems(existing: existing, sourceVideos: unrelated).map(\.bvid),
            ["X", "Y"])
    }
    func testLoadMoreLookahead() {
        XCTAssertFalse(PortraitFeedPagingPolicy.needsLoadMore(currentIndex: 0, count: 10))
        XCTAssertTrue(PortraitFeedPagingPolicy.needsLoadMore(currentIndex: 7, count: 10))
        XCTAssertTrue(PortraitFeedPagingPolicy.needsLoadMore(currentIndex: 9, count: 10))
    }

    // MARK: - Gesture zones

    func testLeftEdgeStaysWithTheBackGesture() {
        XCTAssertTrue(PlayerSurfacePortraitFeedZonePolicy.reservesSystemBackEdge(touchX: 10))
        XCTAssertFalse(PlayerSurfacePortraitFeedZonePolicy.reservesSystemBackEdge(touchX: 60))
    }

    // MARK: - Session pagination

    @MainActor func testLatePaginationCannotReclaimPlaybackAfterNavigation() {
        let dependencies = AppDependencies()
        let seed = video("A")
        let model = VideoDetailViewModel(
            seedVideo: seed, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        let session = PortraitFeedSession(startVideo: seed, candidates: [], source: nil)
        model.portraitFeed = session
        XCTAssertTrue(model.canPreloadPortraitNeighbors(for: "A"))
        XCTAssertFalse(model.canPreloadPortraitNeighbors(for: "B"))
        model.markExitingVideoDetailRoute()
        XCTAssertFalse(model.canPreloadPortraitNeighbors(for: "A"))
        model.clearExitingVideoDetailRoute()
        XCTAssertTrue(model.canPreloadPortraitNeighbors(for: "A"))
        model.isPlaybackInvalidatedForNavigation = true
        XCTAssertFalse(model.canPreloadPortraitNeighbors(for: "A"))
        model.isPlaybackInvalidatedForNavigation = false
        session.endPresentation()
        XCTAssertFalse(model.canPreloadPortraitNeighbors(for: "A"))
    }

    @MainActor func testAutoplayKeepsCurrentVideoAndBothNeighborsInSync() {
        let session = PortraitFeedSession(
            startVideo: video("A"), candidates: [video("B"), video("C")], source: nil)
        session.synchronizeCurrentVideo(video("B"))
        XCTAssertEqual(session.neighbor(.previous)?.bvid, "A")
        XCTAssertEqual(session.currentVideo?.bvid, "B")
        XCTAssertEqual(session.neighbor(.next)?.bvid, "C")
        session.synchronizeCurrentVideo(video("X"))
        session.synchronizeCurrentVideo(video("X", cid: 42))
        XCTAssertEqual(session.items.map(\.bvid), ["A", "B", "X", "C"])
        XCTAssertEqual(session.currentVideo?.bvid, "X")
        session.endPresentation()
        session.synchronizeCurrentVideo(video("C"))
        XCTAssertEqual(session.currentVideo?.bvid, "X")
        session.resumePresentation(showing: video("C"))
        XCTAssertEqual(session.neighbor(.previous)?.bvid, "X")
    }
    @MainActor func testDelayedRelatedListOnlyFillsItsOwnEmptyDetailSession() {
        let session = PortraitFeedSession(startVideo: video("A"), candidates: [], source: nil)
        session.appendRelatedVideosIfNeeded([video("X")], for: "other")
        XCTAssertNil(session.neighbor(.next))
        session.appendRelatedVideosIfNeeded(
            [video("A"), video("B"), video("B"), video("PGC", pgcEpisodeID: 2)], for: "A")
        session.appendRelatedVideosIfNeeded([video("C")], for: "A")
        XCTAssertEqual(session.items.map(\.bvid), ["A", "B"])
        let source = FakePortraitFeedSource(videos: [video("A")])
        let home = PortraitFeedSession(startVideo: video("A"), candidates: source.portraitFeedVideos, source: source)
        home.appendRelatedVideosIfNeeded([video("X")], for: "A")
        XCTAssertNil(home.neighbor(.next))
    }
    func testPortraitPlaybackCIDSkipsInvalidCandidates() {
        let pages = [page(cid: 0, width: 10, height: 20), page(cid: 42, width: 10, height: 20)]
        XCTAssertEqual(VideoDetailViewModel.portraitPlaybackCID(for: video("A", cid: 5, pages: pages)), 5)
        XCTAssertEqual(VideoDetailViewModel.portraitPlaybackCID(for: video("A", cid: 0, pages: pages)), 42)
        XCTAssertNil(VideoDetailViewModel.portraitPlaybackCID(for: video("A", cid: -1)))
        XCTAssertNil(VideoDetailViewModel.portraitPlaybackCID(for: video("A")))
    }

    @MainActor func testSessionMergesWhatTheHomeFeedGainedWithoutMovingCurrentVideo() async {
        let source = FakePortraitFeedSource(videos: [video("A"), video("B"), video("C")])
        let session = PortraitFeedSession(
            startVideo: video("B"), candidates: source.portraitFeedVideos, source: source, providers: [])
        XCTAssertEqual(session.currentVideo?.bvid, "B")
        XCTAssertEqual(session.neighbor(.previous)?.bvid, "A")
        XCTAssertEqual(session.neighbor(.next)?.bvid, "C")
        // The home feed loaded a page on its own; the portrait player picks it up without paging the home feed.
        source.append([video("D"), video("E")])
        session.loadMoreIfNeeded()
        XCTAssertEqual(session.items.map(\.bvid), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(session.currentVideo?.bvid, "B")
        XCTAssertFalse(session.isLoadingMore)
    }
    @MainActor func testEndedSessionStopsPaginationAndPaging() {
        let source = FakePortraitFeedSource(videos: [video("A")])
        let provider = CountingPortraitFeedProvider()
        let session = PortraitFeedSession(
            startVideo: video("A"), candidates: source.portraitFeedVideos, source: source, providers: [provider])
        session.endPresentation()
        XCTAssertFalse(session.isPresentationActive)
        session.loadMoreIfNeeded(force: true)
        XCTAssertFalse(session.isLoadingMore)
        XCTAssertEqual(provider.requestCount, 0)
        XCTAssertFalse(session.beginPagingGesture())
    }
    @MainActor func testResumedSessionContinuesFromTheVideoOnScreen() {
        let source = FakePortraitFeedSource(videos: [video("A"), video("B"), video("C")])
        let session = PortraitFeedSession(
            startVideo: video("A"), candidates: source.portraitFeedVideos, source: source)
        session.endPresentation()
        session.resumePresentation(showing: video("C"))
        XCTAssertTrue(session.isPresentationActive)
        XCTAssertEqual(session.currentVideo?.bvid, "C")
        session.endPresentation()
        // A video the detail page switched to in place (合集, auto-play) joins the list after the current one.
        session.resumePresentation(showing: video("X"))
        XCTAssertEqual(session.items.map(\.bvid), ["A", "B", "C", "X"])
        XCTAssertEqual(session.currentVideo?.bvid, "X")
        XCTAssertEqual(session.neighbor(.previous)?.bvid, "C")
    }
    @MainActor func testSessionFromDetailPageStartsWithItsVideoThenRelated() {
        // The 竖屏 button of a regular detail page: its own video first, then the related list, nothing above.
        let session = PortraitFeedSession(
            startVideo: video("D"), candidates: [video("R1"), video("D"), video("R2")], source: nil)
        XCTAssertEqual(session.items.map(\.bvid), ["R1", "D", "R2"])
        let fresh = PortraitFeedSession(startVideo: video("D"), candidates: [video("R1"), video("R2")], source: nil)
        XCTAssertEqual(fresh.items.map(\.bvid), ["D", "R1", "R2"])
        XCTAssertNil(fresh.neighbor(.previous))
        XCTAssertEqual(fresh.neighbor(.next)?.bvid, "R1")
    }

    // MARK: - Picture position

    func testLandscapePictureSitsAboveTheMiddleLikeTheOfficialClient() {
        let size = CGSize(width: 390, height: 844)
        let ratio: CGFloat = 16.0 / 9.0
        let lift = PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: ratio)
        let pictureHeight = size.width / ratio
        let pictureCenter = (size.height - pictureHeight) / 2 - lift + pictureHeight / 2
        XCTAssertEqual(pictureCenter / size.height, 0.41, accuracy: 0.001)
    }
    func testSquareTallAndUnknownPicturesStayCentered() {
        let size = CGSize(width: 390, height: 844)
        XCTAssertEqual(PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: 1), 0)
        XCTAssertEqual(PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: 9.0 / 16.0), 0)
        XCTAssertEqual(PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: 0), 0)
        XCTAssertEqual(PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: .nan), 0)
        XCTAssertEqual(PortraitFeedChromePolicy.aspectRatio(of: nil), 0)
    }
    /// Every iPhone portrait width the app runs on, from SE / mini to Pro Max.
    private let iPhonePortraitSizes: [CGSize] = [
        CGSize(width: 375, height: 667), CGSize(width: 375, height: 812), CGSize(width: 390, height: 844),
        CGSize(width: 393, height: 852), CGSize(width: 402, height: 874), CGSize(width: 414, height: 896),
        CGSize(width: 428, height: 926), CGSize(width: 430, height: 932), CGSize(width: 440, height: 956),
    ]
    func testLandscapePictureStaysOnScreenAndAboveTheMiddleOnEveryIPhone() {
        for size in iPhonePortraitSizes {
            for ratio: CGFloat in [16.0 / 9.0, 4.0 / 3.0, 2.39, 1.1] {
                let lift = PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: ratio)
                let pictureHeight = size.width / ratio
                let top = (size.height - pictureHeight) / 2 - lift
                XCTAssertGreaterThan(lift, 0, "\(size) \(ratio)")
                // Clear of the status bar and the top controls: about 120 pt on notch and Dynamic Island
                // phones, 80 pt on the home-button SE.
                let topChrome: CGFloat = size.height >= 812 ? 120 : 80
                XCTAssertGreaterThan(top, topChrome, "\(size) \(ratio)")
                XCTAssertLessThan(top + pictureHeight, size.height * 0.75, "\(size) \(ratio)")
            }
        }
    }
    func testDetailPlayerRowWithPortraitButtonFitsEveryIPhoneWidth() {
        // The inline row: play, quality + subtitle capsule, spacer, send danmaku, danmaku settings, 竖屏 and
        // fullscreen (six gaps). The time label sits beside the progress bar, not in this row. The widest quality
        // labels ("1080P60", "杜比视界") measure under 72 pt with their padding; one extra gap is kept as margin.
        let widestQualityLabel: CGFloat = 72
        for size in iPhonePortraitSizes {
            let metrics = PlayerNativeControlMetrics.adaptive(for: size)
            let spacing = PlayerPortraitFeedEntryLayoutPolicy.rowSpacing(
                controlSpacing: metrics.controlSpacing, showsEntry: true)
            let leadingCapsule = widestQualityLabel + 4 + 0.5 + metrics.controlHeight + 8
            let buttons = metrics.controlHeight * 5
            let width = buttons + leadingCapsule + spacing * 7
            XCTAssertLessThanOrEqual(width, size.width - metrics.horizontalEdgeInset * 2, "\(size)")
        }
        XCTAssertEqual(PlayerPortraitFeedEntryLayoutPolicy.rowSpacing(controlSpacing: 12, showsEntry: false), 12)
    }
    func testDanmakuRunsInTheBandAboveALandscapePicture() {
        for size in iPhonePortraitSizes {
            let topSafeInset: CGFloat = size.height >= 812 ? 59 : 20
            let ratio: CGFloat = 16.0 / 9.0
            guard
                let band = PortraitFeedChromePolicy.danmakuBand(
                    containerSize: size, aspectRatio: ratio, topSafeInset: topSafeInset)
            else {
                XCTFail("no band on \(size)")
                continue
            }
            let lift = PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: ratio)
            let pictureTop = (size.height - size.width / ratio) / 2 - lift
            XCTAssertLessThanOrEqual(band.maxY, pictureTop, "\(size)")
            XCTAssertGreaterThanOrEqual(band.minY, topSafeInset + PortraitFeedChromePolicy.danmakuBandTopChromeHeight)
            XCTAssertGreaterThanOrEqual(band.height, 56, "at least two lanes on \(size)")
            XCTAssertEqual(band.width, size.width)
        }
    }
    func testTallAndSquarePicturesKeepDanmakuOverThePicture() {
        let size = CGSize(width: 390, height: 844)
        XCTAssertNil(PortraitFeedChromePolicy.danmakuBand(containerSize: size, aspectRatio: 9.0 / 16.0, topSafeInset: 59))
        XCTAssertNil(PortraitFeedChromePolicy.danmakuBand(containerSize: size, aspectRatio: 1, topSafeInset: 59))
        // Too thin for a lane: a near-square picture on a short screen.
        XCTAssertNil(
            PortraitFeedChromePolicy.danmakuBand(
                containerSize: CGSize(width: 375, height: 667), aspectRatio: 1.06, topSafeInset: 20))
    }
    func testInteractionColumnSitsBelowTheMiddleAndClearOfTheBottomControls() {
        let inset = PortraitFeedChromePolicy.interactionTrailingInset
        XCTAssertEqual(inset, 10)
        for size in iPhonePortraitSizes {
            let sizing = PortraitFeedChromePolicy.interactionMetrics(containerWidth: size.width)
            XCTAssertTrue((40...48).contains(sizing.side), "\(size)")
            XCTAssertLessThanOrEqual(inset + sizing.side, PortraitFeedChromePolicy.uploaderTrailingClearance)
            // Like, comments, coin and favorite.
            let height = sizing.side * 4 + sizing.spacing * 3
            let center = size.height / 2 + PortraitFeedChromePolicy.columnCenterOffset(
                containerHeight: size.height, sizing: sizing)
            XCTAssertGreaterThan(center, size.height / 2, "\(size)")
            // Above the bottom controls: progress bar and buttons, about 116 pt, plus the home indicator.
            let bottomControls: CGFloat = size.height >= 812 ? 150 : 116
            XCTAssertLessThan(center + height / 2, size.height - bottomControls, "\(size)")
        }
    }
    func testPortraitStatsUseVideoTotalsAndDoNotCarryValuesBetweenVideos() throws {
        let stat = VideoStat(view: 999, reply: 73, like: 12_000, coin: 421, favorite: 340_000_000)
        XCTAssertNil(PortraitFeedInteractionCounts(enabled: false, stat: stat))
        let totals = try XCTUnwrap(PortraitFeedInteractionCounts(enabled: true, stat: stat))
        XCTAssertEqual(totals.likes, "1.2万")
        XCTAssertEqual(totals.replies, "73")
        XCTAssertEqual(totals.coins, "421")
        XCTAssertEqual(totals.favorites, "3.4亿")
        let changed = stat.updatingInteractionCounts(coinDelta: 2)
        XCTAssertEqual(PortraitFeedInteractionCounts(enabled: true, stat: changed)?.coins, "423")

        let pending = try XCTUnwrap(PortraitFeedInteractionCounts(enabled: true, stat: nil))
        XCTAssertEqual([pending.likes, pending.replies, pending.coins, pending.favorites], Array(repeating: "–", count: 4))
        let partial = VideoStat(view: nil, reply: 0, like: nil, coin: -1, favorite: 1)
        let next = try XCTUnwrap(PortraitFeedInteractionCounts(enabled: true, stat: partial))
        XCTAssertEqual([next.likes, next.replies, next.coins, next.favorites], ["–", "0", "–", "1"])
    }

    func testInteractionLabelsFitShortScreensWithoutResizingTheButtons() {
        for size in iPhonePortraitSizes + [CGSize(width: 320, height: 568)] {
            let plain = PortraitFeedChromePolicy.interactionMetrics(containerWidth: size.width)
            let counted = PortraitFeedChromePolicy.interactionMetrics(containerWidth: size.width, showsCounts: true)
            XCTAssertEqual(plain.countHeight, 0)
            XCTAssertEqual(plain.side, counted.side)
            XCTAssertEqual(plain.iconSize, counted.iconSize)
            XCTAssertGreaterThan(counted.countHeight, 0)
            let center = size.height / 2 + PortraitFeedChromePolicy.columnCenterOffset(
                containerHeight: size.height, sizing: counted)
            let bottomControls: CGFloat = size.height >= 812 ? 150 : 116
            XCTAssertGreaterThan(center - counted.columnHeight / 2, 120, "\(size)")
            XCTAssertLessThan(center + counted.columnHeight / 2, size.height - bottomControls, "\(size)")
        }
    }

    func testInteractionButtonsScaleWithTheScreenWidth() {
        XCTAssertEqual(PortraitFeedChromePolicy.interactionMetrics(containerWidth: 390).side, 44)
        XCTAssertEqual(PortraitFeedChromePolicy.interactionMetrics(containerWidth: 375).side, 42)
        XCTAssertEqual(PortraitFeedChromePolicy.interactionMetrics(containerWidth: 440).side, 48)
        XCTAssertEqual(PortraitFeedChromePolicy.interactionMetrics(containerWidth: 320).side, 40)
        let widths = iPhonePortraitSizes.map(\.width)
        let sides = widths.map { PortraitFeedChromePolicy.interactionMetrics(containerWidth: $0).side }
        XCTAssertEqual(sides, sides.sorted(), "never smaller on a wider screen")
    }
    func testLiftNeverMovesThePicturePastTheTop() {
        let size = CGSize(width: 390, height: 420)
        let ratio: CGFloat = 1.06
        let lift = PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: ratio)
        XCTAssertEqual(lift, (size.height - size.width / ratio) / 2, accuracy: 0.001)
        XCTAssertEqual(PortraitFeedChromePolicy.videoLift(containerSize: CGSize(width: 844, height: 390), aspectRatio: 16.0 / 9.0), 0)
    }
}

@MainActor private final class FakePortraitFeedSource: PortraitFeedSource {
    private(set) var portraitFeedVideos: [VideoItem]
    init(videos: [VideoItem]) { portraitFeedVideos = videos }
    func append(_ videos: [VideoItem]) { portraitFeedVideos += videos }
}

@MainActor private final class CountingPortraitFeedProvider: PortraitFeedPageProvider {
    private(set) var requestCount = 0
    func nextPortraitFeedPage(excluding knownBVIDs: Set<String>) async throws -> PortraitFeedPage {
        requestCount += 1
        return .videos([])
    }
}
