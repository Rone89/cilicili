import Combine
import CoreGraphics
import SwiftUI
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

    @MainActor func testPlaybackModeDefaultsToAutomaticAndPersists() {
        let suite = "PortraitPlaybackModeTests.mode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.homeVideoPlaybackMode, .automatic)
        store.setHomeVideoPlaybackMode(.portrait)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).homeVideoPlaybackMode, .portrait)
        defaults.set("unknown", forKey: "cc.bili.home.videoPlaybackMode.v1")
        XCTAssertEqual(LibraryStore(userDefaults: defaults).homeVideoPlaybackMode, .automatic)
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
        XCTAssertEqual(reopened.homeVideoPlaybackMode, .automatic)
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
    @MainActor func testPortraitInteractionCountsShareUnifiedVideoDetailActionCountsWithLegacyMigration() throws {
        let suite = "PortraitPlaybackModeTests.counts.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(store.showsVideoDetailActionCounts)
        store.setPortraitFeedControlsPinned(false)
        store.setShowsVideoDetailActionCounts(false)
        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(restored.showsVideoDetailActionCounts)
        XCTAssertFalse(restored.portraitFeedControlsPinned)
        let archive = SettingsBackupService.exportArchive(from: defaults)
        XCTAssertEqual(archive.entries["cc.bili.videoDetail.showsActionCounts.v1"], .bool(false))
        restored.setPortraitFeedControlsPinned(true)
        restored.setShowsVideoDetailActionCounts(true)
        let reopened = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(reopened.showsVideoDetailActionCounts)
        XCTAssertTrue(reopened.portraitFeedControlsPinned)

        // Legacy portrait-only key migrates cleanly when unified key has not been written yet.
        let legacySuite = "PortraitPlaybackModeTests.legacyCounts.\(UUID().uuidString)"
        let legacyDefaults = try XCTUnwrap(UserDefaults(suiteName: legacySuite))
        defer { legacyDefaults.removePersistentDomain(forName: legacySuite) }
        legacyDefaults.set(false, forKey: "cc.bili.videoDetail.showsPortraitInteractionCounts.v1")
        XCTAssertFalse(LibraryStore(userDefaults: legacyDefaults).showsVideoDetailActionCounts)
    }
    @MainActor func testUnifiedInteractionCountsUpdatesBoundRuntimeSettings() async throws {
        let suite = "PortraitPlaybackModeTests.countsRuntime.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        let runtime = VideoDetailRuntimeSettingsStore()
        XCTAssertTrue(runtime.showsActionCounts)
        runtime.bind(store)
        XCTAssertTrue(runtime.showsActionCounts)
        for enabled in [false, true] {
            store.setShowsVideoDetailActionCounts(enabled)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                DispatchQueue.main.async { continuation.resume() }
            }
            XCTAssertEqual(runtime.showsActionCounts, enabled)
            XCTAssertTrue(runtime.portraitFeedControlsPinned)
        }
    }
    func testUploaderRowShowsUploaderFollowersAndTitle() {
        let owner = VideoOwner(mid: 7, name: "UP", face: nil)
        let full = PortraitFeedUploaderRowContent(owner: owner, fanCountText: "粉丝 1.2万", title: "  标题  ")
        XCTAssertEqual(full.uploader, owner)
        XCTAssertNil(full.followerText, "Portrait playback must not display UP follower counts")
        XCTAssertEqual(full.title, "标题")
        XCTAssertFalse(
            PortraitFeedUploaderRowContent.showsStandaloneFollowButton,
            "Portrait feed must host follow inside the avatar menu instead of a standalone follow button")
        XCTAssertEqual(PortraitFeedUploaderRowContent.avatarFollowBadgeSymbol(isFollowing: false), "plus")
        XCTAssertEqual(PortraitFeedUploaderRowContent.avatarFollowBadgeSymbol(isFollowing: true), "checkmark")
        XCTAssertEqual(PortraitFeedUploaderRowContent.ownerMenuFollowTitle(isFollowing: false), "关注")
        XCTAssertEqual(PortraitFeedUploaderRowContent.ownerMenuFollowTitle(isFollowing: true), "已关注")
        XCTAssertEqual(PortraitFeedUploaderRowContent.ownerMenuFollowSymbol(isFollowing: false), "person.badge.plus")
        XCTAssertEqual(PortraitFeedUploaderRowContent.ownerMenuFollowSymbol(isFollowing: true), "checkmark")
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
        // iPhone Duo folded cover (portrait only) and unfolded inner displays (both portrait and landscape)
        // support portrait feed / 「视频流」, while folded cover landscape and standard-phone / iPad landscape stay classic.
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 466, height: 678), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: false))
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 669, height: 951), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: true))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 678, height: 466), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: false))
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 951, height: 669), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: true))
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 951, height: 669), isDeviceLandscape: true,
                allowsUnrestrictedRootOrientation: true))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.isEligibleEnvironment(
                userInterfaceIdiom: .pad, windowSize: CGSize(width: 1180, height: 820), isDeviceLandscape: true,
                allowsUnrestrictedRootOrientation: true))
    }

    func testPortraitSwipeFeedSupportsIPadInAllOrientationsAndWindowSizes() {
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                userInterfaceIdiom: .pad, windowSize: CGSize(width: 820, height: 1180), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: true))
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                userInterfaceIdiom: .pad, windowSize: CGSize(width: 1180, height: 820), isDeviceLandscape: true,
                allowsUnrestrictedRootOrientation: true))
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                userInterfaceIdiom: .pad, windowSize: CGSize(width: 500, height: 400), isDeviceLandscape: true,
                allowsUnrestrictedRootOrientation: true))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                userInterfaceIdiom: .pad, windowSize: .zero, isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: true))
        // Upright phone & Duo inner display stay allowed; standard phone landscape stays classic.
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 440, height: 956), isDeviceLandscape: false,
                allowsUnrestrictedRootOrientation: false))
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 951, height: 669), isDeviceLandscape: true,
                allowsUnrestrictedRootOrientation: true))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.isPortraitSwipeFeedEligibleEnvironment(
                userInterfaceIdiom: .phone, windowSize: CGSize(width: 956, height: 440), isDeviceLandscape: true,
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
        for size in iPhonePortraitSizes + [CGSize(width: 440, height: 956)] {
            let topSafeInset: CGFloat = size.height >= 812 ? 59 : 20
            let bottomSafeInset: CGFloat = size.height >= 812 ? 34 : 0
            let ratio: CGFloat = 16.0 / 9.0
            guard
                let band = PortraitFeedChromePolicy.danmakuBand(
                    containerSize: size, aspectRatio: ratio, topSafeInset: topSafeInset,
                    bottomSafeInset: bottomSafeInset)
            else {
                XCTFail("no band on \(size)")
                continue
            }
            let pictureRect = PortraitFeedChromePolicy.coverFrame(in: size, aspectRatio: ratio)
            let bottomControlsTop =
                size.height - bottomSafeInset - PortraitFeedChromePolicy.swipeFeedBottomBarClearance
                - PortraitFeedChromePolicy.danmakuBandBottomControlsHeight
            XCTAssertGreaterThanOrEqual(band.minY, topSafeInset + PortraitFeedChromePolicy.danmakuBandTopChromeHeight)
            XCTAssertLessThanOrEqual(band.maxY, bottomControlsTop + 0.5, "must stay clear of bottom uploader/progress on \(size)")
            XCTAssertGreaterThan(band.maxY, pictureRect.maxY, "full visible canvas must extend across and below 16:9 video on \(size)")
            XCTAssertEqual(band.width, size.width)
        }
    }
    func testTallAndSquarePicturesKeepDanmakuOverThePicture() {
        let size = CGSize(width: 390, height: 844)
        XCTAssertNil(PortraitFeedChromePolicy.danmakuBand(containerSize: size, aspectRatio: 9.0 / 16.0, topSafeInset: 59))
        XCTAssertNil(PortraitFeedChromePolicy.danmakuBand(containerSize: size, aspectRatio: 1, topSafeInset: 59))
        // Too thin for a lane when bottom clearance leaves less than minimum height.
        XCTAssertNil(
            PortraitFeedChromePolicy.danmakuBand(
                containerSize: CGSize(width: 375, height: 240), aspectRatio: 16.0 / 9.0, topSafeInset: 20,
                bottomSafeInset: 34))
    }
    func testBottomToolbarMeetsMinimumTouchTargetAndRemovesRightColumnClearance() {
        XCTAssertEqual(PortraitFeedChromePolicy.uploaderTrailingClearance, 0)
        XCTAssertEqual(PortraitFeedChromePolicy.bottomToolbarMinimumHeight, 44)
        XCTAssertEqual(PortraitFeedChromePolicy.bottomToolbarHeight(controlHeight: 38), 44)
        XCTAssertEqual(PortraitFeedChromePolicy.bottomToolbarHeight(controlHeight: 44), 44)
        XCTAssertEqual(PortraitFeedChromePolicy.bottomToolbarHeight(controlHeight: 48), 48)
        XCTAssertGreaterThanOrEqual(PortraitFeedChromePolicy.bottomToolbarBackSpacing, 8)
    }
    func testPortraitStatsUseVideoTotalsAndDoNotCarryValuesBetweenVideos() throws {
        let stat = VideoStat(view: 999, reply: 73, like: 12_000, coin: 421, favorite: 340_000_000)
        XCTAssertNil(PortraitFeedInteractionCounts(enabled: false, stat: stat))
        let totals = try XCTUnwrap(PortraitFeedInteractionCounts(enabled: true, stat: stat))
        XCTAssertEqual(totals.likes, "12k")
        XCTAssertEqual(totals.replies, "73")
        XCTAssertEqual(totals.coins, "421")
        XCTAssertEqual(totals.favorites, "340m")
        XCTAssertEqual(totals.likeAccessibilityValue, "1.2万 次点赞")
        XCTAssertEqual(totals.replyAccessibilityValue, "73 条评论")
        XCTAssertEqual(totals.coinAccessibilityValue(userCoinCount: 1), "421 枚投币")
        XCTAssertEqual(totals.coinAccessibilityValue(userCoinCount: 2), "421 枚投币，已投满 2 枚")
        XCTAssertEqual(totals.favoriteAccessibilityValue, "3.4亿 次收藏")
        let changed = stat.updatingInteractionCounts(coinDelta: 2)
        XCTAssertEqual(PortraitFeedInteractionCounts(enabled: true, stat: changed)?.coins, "423")

        let pending = try XCTUnwrap(PortraitFeedInteractionCounts(enabled: true, stat: nil))
        XCTAssertEqual([pending.likes, pending.replies, pending.coins, pending.favorites], Array(repeating: nil, count: 4))
        let partial = VideoStat(view: nil, reply: 0, like: nil, coin: -1, favorite: 1)
        let next = try XCTUnwrap(PortraitFeedInteractionCounts(enabled: true, stat: partial))
        XCTAssertEqual([next.likes, next.replies, next.coins, next.favorites], [nil, "0", nil, "1"])
        XCTAssertEqual(next.replyAccessibilityValue, "0 条评论")

        let allZero = try XCTUnwrap(
            PortraitFeedInteractionCounts(enabled: true, stat: VideoStat(view: 0, reply: 0, like: 0, coin: 0, favorite: 0)))
        XCTAssertEqual([allZero.likes, allZero.replies, allZero.coins, allZero.favorites], ["0", "0", "0", "0"])
        XCTAssertEqual(allZero.likeAccessibilityValue, "0 次点赞")
        XCTAssertEqual(allZero.coinAccessibilityValue(userCoinCount: 0), "0 枚投币")
        XCTAssertEqual(allZero.favoriteAccessibilityValue, "0 次收藏")
        // Regular video detail corner badge still hides 0 by default.
        XCTAssertNil(VideoDetailActionCountFormatter.badgeText(for: 0))
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 0, includesZero: true), "0")
    }

    func testSwipeFeedBottomActionPillFitsEveryIPhoneWidthAndEnforcesStackedCountTypographyFloor() {
        XCTAssertTrue(PortraitFeedSwipeBottomActionPillLayout.usesInlineStackedCounts)
        XCTAssertEqual(PortraitFeedSwipeBottomActionPillLayout.pillHeight, 44)
        XCTAssertGreaterThanOrEqual(PortraitFeedSwipeBottomActionPillLayout.slotWidth, 44)
        XCTAssertGreaterThanOrEqual(PortraitFeedSwipeBottomActionPillLayout.stackedCountSpacing, 2.5)
        XCTAssertEqual(PortraitFeedSwipeBottomActionPillLayout.stackedIconSize, 15.0, accuracy: 0.001)
        XCTAssertEqual(PortraitFeedSwipeBottomActionPillLayout.inactiveCountOpacity, 0.68, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(PortraitFeedSwipeBottomActionPillLayout.countFontBaseSize, 11)
        XCTAssertEqual(PortraitFeedSwipeBottomActionPillLayout.clampedCountFontSize(scaledSize: 9), 11, accuracy: 0.001)
        XCTAssertEqual(PortraitFeedSwipeBottomActionPillLayout.clampedCountFontSize(scaledSize: 11.5), 11.5, accuracy: 0.001)
        XCTAssertEqual(
            PortraitFeedSwipeBottomActionPillLayout.clampedCountFontSize(scaledSize: 22),
            PortraitFeedSwipeBottomActionPillLayout.countFontMaxSize, accuracy: 0.001)

        // Adaptive capsule expands safely across screen widths using real measured Face ID UIToolbar margins
        // (28 pt outer edge + >=12 pt inter-group floor) without ever collapsing into a UIKit "..." overflow button.
        let compact = PortraitFeedSwipeBottomActionPillLayout.metrics(forScreenWidth: 375)
        let standard = PortraitFeedSwipeBottomActionPillLayout.metrics(forScreenWidth: 393)
        let pro = PortraitFeedSwipeBottomActionPillLayout.metrics(forScreenWidth: 402)
        let proMax = PortraitFeedSwipeBottomActionPillLayout.metrics(forScreenWidth: 440)
        let duoInner = PortraitFeedSwipeBottomActionPillLayout.metrics(forScreenWidth: 669)
        XCTAssertEqual(compact.totalWidth, 192)
        XCTAssertEqual(standard.totalWidth, 200)
        XCTAssertEqual(pro.totalWidth, 208)
        XCTAssertEqual(proMax.totalWidth, 232)
        XCTAssertEqual(duoInner.totalWidth, 240)
        XCTAssertLessThan(compact.slotWidth, standard.slotWidth)
        XCTAssertLessThan(standard.slotWidth, pro.slotWidth)
        XCTAssertLessThan(pro.slotWidth, proMax.slotWidth)
        XCTAssertLessThanOrEqual(proMax.totalWidth, 240, "Must stay well below real 440 pt iOS UIToolbar overflow cliff (~253 pt)")
        XCTAssertEqual(duoInner.slotWidth, PortraitFeedSwipeBottomActionPillLayout.maximumSlotWidth)
        XCTAssertGreaterThan(proMax.pressHighlightWidth, compact.pressHighlightWidth)

        for size in iPhonePortraitSizes + [CGSize(width: 440, height: 956), CGSize(width: 466, height: 678), CGSize(width: 669, height: 951), CGSize(width: 951, height: 669)] {
            XCTAssertTrue(
                PortraitFeedSwipeBottomActionPillLayout.fitsInToolbar(screenWidth: size.width),
                "Bottom toolbar with back + 4-action pill + danmaku must fit without overflow on \(size)")
        }
    }

    @MainActor
    func testSwipeFeedBottomToolbarRendersAllThreeGroupsWithoutOverflowWhenCountsAreVisible() async throws {
        final class HorizontalContainerVC: UIViewController {
            #if compiler(>=6.4)
                @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior { .disabled }
            #endif
        }
        final class HorizontalHostingVC<Content: View>: UIHostingController<Content> {
            #if compiler(>=6.4)
                @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior { .disabled }
            #endif
        }
        func findNavigationController(in vc: UIViewController) -> UINavigationController? {
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children {
                if let found = findNavigationController(in: child) { return found }
            }
            return nil
        }


        let toolbarModel = PortraitFeedTopToolbarModel()
        let counts = try XCTUnwrap(
            PortraitFeedInteractionCounts(
                enabled: true,
                stat: VideoStat(view: 20_000, reply: 55, like: 1_240, coin: 39, favorite: 558)))
        toolbarModel.update(
            isPortraitFeedActive: true, isSwipeFeedMode: true, isVisible: true, interactionCounts: counts)
        let interactionStore = VideoDetailInteractionRenderStore()
        interactionStore.update(
            interactionState: VideoInteractionState(isLiked: true, coinCount: 0, isFavorited: true, isFollowing: false),
            interactionMessage: nil, isMutatingInteraction: false, isMutatingLike: false,
            isMutatingCoin: false, isMutatingFavorite: false, isMutatingFollow: false, playbackFallbackMessage: nil)

        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        let container = HorizontalContainerVC()
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = container
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        for testWidth in [CGFloat(375), 390, 393, 402, 414, 428, 440] {
            let root = NavigationStack {
                Color.black
                    .ignoresSafeArea()
                    .modifier(PortraitFeedTopToolbarModifier(model: toolbarModel, interactionStore: interactionStore))
                    .toolbarBackground(.hidden, for: .bottomBar)
                    .toolbarColorScheme(.dark, for: .bottomBar)
            }
            .environment(\.disablesDuoVerticalBar, true)

            let host = HorizontalHostingVC(rootView: root)
            container.addChild(host)
            host.view.frame = CGRect(x: 0, y: 0, width: testWidth, height: 678)
            container.view.addSubview(host.view)
            host.didMove(toParent: container)
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(220))
            defer {
                host.willMove(toParent: nil)
                host.view.removeFromSuperview()
                host.removeFromParent()
            }

            let nav = try XCTUnwrap(findNavigationController(in: host))
            let toolbar = try XCTUnwrap(nav.toolbar)
            XCTAssertFalse(toolbar.isHidden, "Swipe-feed bottom toolbar must remain visible at \(testWidth) pt")

            let toolbarItems: [UIBarButtonItem] =
                (toolbar.items?.isEmpty == false ? toolbar.items : nav.topViewController?.toolbarItems) ?? []
            XCTAssertTrue(PortraitFeedSwipeBottomActionPillLayout.usesClearGlassToolbarChrome)
            XCTAssertFalse(PortraitFeedSwipeBottomActionPillLayout.usesNativeToolbarSharedBackground)
            XCTAssertFalse(
                toolbarItems.contains { $0.menu != nil },
                "No bottom toolbar button should overflow into a More menu at \(testWidth) pt")
            let interactiveToolbarItems = toolbarItems.filter { $0.customView != nil }
            XCTAssertEqual(
                interactiveToolbarItems.count, 3,
                "Expected 3 clear-glass bottom toolbar groups (Back, 4-action pill, Danmaku) at \(testWidth) pt")
            for item in interactiveToolbarItems {
                XCTAssertTrue(
                    item.hidesSharedBackground,
                    "Horizontal swipe-feed bottom bar must hide .regular shared background in favor of pure .clear glass at \(testWidth) pt")
            }

            let visibleCustomViews = toolbarItems.compactMap { $0.customView }.filter {
                $0.window != nil && !$0.isHidden && $0.alpha > 0.01 && $0.bounds.width >= 20 && $0.bounds.height >= 20
            }
            let visibleFrames = visibleCustomViews
                .map { $0.convert($0.bounds, to: host.view) }
                .sorted { $0.minX < $1.minX }

            XCTAssertEqual(
                visibleFrames.count, 3,
                "Bottom toolbar must render all 3 groups (Back, 4-action pill, Danmaku) without collapsing into '...' at \(testWidth) pt, got \(visibleFrames)")
            guard visibleFrames.count == 3 else { continue }
            let backFrame = visibleFrames[0]
            let pillFrame = visibleFrames[1]
            let danmakuFrame = visibleFrames[2]
            let expectedPillWidth = PortraitFeedSwipeBottomActionPillLayout.metrics(forScreenWidth: testWidth).totalWidth
            XCTAssertGreaterThanOrEqual(backFrame.minX, 0)
            XCTAssertLessThan(backFrame.maxX, pillFrame.minX, "Back button must not overlap action pill at \(testWidth) pt")
            XCTAssertEqual(
                pillFrame.width, expectedPillWidth, accuracy: 24,
                "Action pill should match adaptive width (\(expectedPillWidth) pt) at \(testWidth) pt, got \(pillFrame.width)")
            XCTAssertLessThan(pillFrame.maxX, danmakuFrame.minX, "Action pill must not overlap Danmaku at \(testWidth) pt")
            XCTAssertLessThanOrEqual(danmakuFrame.maxX, testWidth + 1, "Danmaku must stay inside \(testWidth) pt bounds")
            XCTAssertLessThanOrEqual(abs(backFrame.midY - pillFrame.midY), 2.5, "Back and pill should align vertically at \(testWidth) pt")
            XCTAssertLessThanOrEqual(abs(danmakuFrame.midY - pillFrame.midY), 2.5, "Danmaku and pill should align vertically at \(testWidth) pt")
        }
    }

    func testLiftNeverMovesThePicturePastTheTop() {
        let size = CGSize(width: 390, height: 420)
        let ratio: CGFloat = 1.06
        let lift = PortraitFeedChromePolicy.videoLift(containerSize: size, aspectRatio: ratio)
        XCTAssertEqual(lift, (size.height - size.width / ratio) / 2, accuracy: 0.001)
        XCTAssertEqual(PortraitFeedChromePolicy.videoLift(containerSize: CGSize(width: 844, height: 390), aspectRatio: 16.0 / 9.0), 0)
    }
    @MainActor func testSingleVideoPortraitSessionDisablesVerticalPagingAndContinuation() {
        let first = video("BV1singleA", dimension: VideoDimension(width: 1080, height: 1920, rotate: 0))
        let second = video("BV1singleB", dimension: VideoDimension(width: 1080, height: 1920, rotate: 0))
        let source = FakePortraitFeedSource(videos: [first, second])
        let session = PortraitFeedSession(
            startVideo: first, candidates: [first, second], source: source, allowsVerticalPaging: false)
        XCTAssertFalse(session.allowsVerticalPaging)
        XCTAssertEqual(session.items.map(\.bvid), ["BV1singleA"])
        XCTAssertNil(session.neighbor(.next))
        XCTAssertNil(session.neighbor(.previous))
        XCTAssertFalse(session.canLoadMore)
        XCTAssertFalse(session.beginPagingGesture())
    }
    @MainActor func testVerticalOnlyFilterTrimsNonVerticalUpcomingItemsAndFiltersIncomingPages() {
        let current = video("BV1curr", dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
        let nextHorizontal = video("BV1horiz", dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
        let nextVertical = video("BV1vert", dimension: VideoDimension(width: 1080, height: 1920, rotate: 0))
        let session = PortraitFeedSession(
            startVideo: current, candidates: [current, nextHorizontal, nextVertical], source: nil,
            providers: [], allowsVerticalPaging: true, verticalOnlyFilter: false)
        XCTAssertEqual(session.items.map(\.bvid), ["BV1curr", "BV1horiz", "BV1vert"])
        session.setVerticalOnlyFilter(true)
        XCTAssertTrue(session.verticalOnlyFilter)
        XCTAssertEqual(session.items.map(\.bvid), ["BV1curr", "BV1vert"])

        let incoming = PortraitFeedPagingPolicy.freshItems(
            [
                video("BV1inH", dimension: VideoDimension(width: 1920, height: 1080, rotate: 0)),
                video("BV1inV", dimension: VideoDimension(width: 720, height: 1280, rotate: 0)),
                video("BV1inUnknown", dimension: nil),
            ], knownBVIDs: Set(session.items.map(\.bvid)), watchedBVIDs: [], verticalOnly: true)
        XCTAssertEqual(incoming.map(\.bvid), ["BV1inV"])
    }
    @MainActor func testPortraitVerticalOnlyPreferenceDefaultsOffAndPersists() throws {
        let suite = "cc.bili.tests.portraitVerticalOnly.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.portraitFeedVerticalOnlyEnabled)
        store.setPortraitFeedVerticalOnlyEnabled(true)
        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(restored.portraitFeedVerticalOnlyEnabled)
    }
    func testLandscapeFullscreenButtonTopSitsBelowLandscapeFrameAndHidesForVertical() throws {
        let screen = CGSize(width: 430, height: 932)
        // Vertical 9:16 and square 1:1 videos never show the landscape fullscreen button.
        XCTAssertNil(
            PortraitFeedChromePolicy.landscapeFullscreenButtonTop(
                containerSize: screen, aspectRatio: 9.0 / 16.0, bottomOverlayReserve: 240))
        XCTAssertNil(
            PortraitFeedChromePolicy.landscapeFullscreenButtonTop(
                containerSize: screen, aspectRatio: 1.0, bottomOverlayReserve: 240))

        // 16:9 landscape video places the button 16 pt below the lifted picture frame.
        let ratio: CGFloat = 16.0 / 9.0
        let lift = PortraitFeedChromePolicy.videoLift(containerSize: screen, aspectRatio: ratio)
        let pictureBottom = (screen.height + screen.width / ratio) / 2 - lift
        let top = try XCTUnwrap(
            PortraitFeedChromePolicy.landscapeFullscreenButtonTop(
                containerSize: screen, aspectRatio: ratio, bottomOverlayReserve: 240))
        XCTAssertEqual(top, pictureBottom + PortraitFeedChromePolicy.landscapeFullscreenButtonPictureGap, accuracy: 0.5)

        // Compact screen clamps above the bottom overlay reserve.
        let clamped = try XCTUnwrap(
            PortraitFeedChromePolicy.landscapeFullscreenButtonTop(
                containerSize: CGSize(width: 375, height: 667), aspectRatio: ratio, bottomOverlayReserve: 300))
        XCTAssertLessThanOrEqual(
            clamped + PortraitFeedChromePolicy.landscapeFullscreenButtonHeight, 667 - 300 - 12 + 0.5)
    }
    func testPortraitFeedSkipsRotationChromePrewarmAndUnifiesLayoutAcrossAutomaticAndSwipeModes() {
        XCTAssertFalse(
            PortraitFeedChromePolicy.shouldPrewarmRotationChrome(isPortraitFeedActive: true),
            "Portrait feed must skip rotation chrome prewarm so pinned UI and native toolbars never flash 0.25s after first frame")
        XCTAssertTrue(PortraitFeedChromePolicy.shouldPrewarmRotationChrome(isPortraitFeedActive: false))
        XCTAssertTrue(
            PortraitFeedChromePolicy.usesUnifiedPortraitToolbarLayout(
                isPortraitFeedActive: true, allowsVerticalPaging: true),
            "Swipe-feed mode uses the unified portrait dual-toolbar layout")
        XCTAssertTrue(
            PortraitFeedChromePolicy.usesUnifiedPortraitToolbarLayout(
                isPortraitFeedActive: true, allowsVerticalPaging: false),
            "Home automatic portrait videos and portrait single-video mode must share the exact same UI layout while disabling vertical paging")
        XCTAssertFalse(
            PortraitFeedChromePolicy.usesUnifiedPortraitToolbarLayout(
                isPortraitFeedActive: false, allowsVerticalPaging: false))
    }
    @MainActor func testViewModelHolderPreseedsPortraitToolbarSynchronouslyForSingleAndSwipeModes() throws {
        let suite = "cc.bili.tests.portraitToolbarPreseed.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(LibraryStore.storedPortraitFeedControlsPinned(userDefaults: defaults))

        let store = LibraryStore(userDefaults: defaults)
        store.setShowsVideoDetailActionCounts(true)
        let deps = AppDependencies()
        let seed = VideoItem(
            bvid: "BV1seed123", aid: 42, title: "Seed Portrait Video", pic: nil, desc: nil, duration: 90,
            pubdate: nil, owner: nil, stat: VideoStat(view: 1000, reply: 12, like: 520, coin: 18, favorite: 99),
            cid: 77, pages: nil, dimension: VideoDimension(width: 1080, height: 1920, rotate: 0))

        // Automatic / single-video portrait mode: same UI layout, paging disabled.
        let singleSession = PortraitFeedSession(
            startVideo: seed, candidates: [seed], source: nil, allowsVerticalPaging: false)
        let singleHolder = VideoDetailViewModelHolder()
        singleHolder.configure(
            seedVideo: seed, api: deps.api, libraryStore: store, sessionStore: deps.sessionStore,
            sponsorBlockService: deps.sponsorBlockService, portraitFeed: singleSession)
        let singleVM = try XCTUnwrap(singleHolder.viewModel)
        XCTAssertTrue(singleVM.portraitFeedTopToolbarModel.isPortraitFeedActive)
        XCTAssertTrue(singleVM.portraitFeedTopToolbarModel.isSwipeFeedMode)
        XCTAssertFalse(singleVM.portraitFeedTopToolbarModel.showsHomePageSwitcher)
        XCTAssertTrue(singleVM.portraitFeedTopToolbarModel.isBottomBarVisible)
        XCTAssertEqual(singleVM.portraitFeedTopToolbarModel.interactionCounts?.likes, "520")
        XCTAssertFalse(singleVM.allowsPortraitFeedPaging, "Single-video portrait mode must keep vertical paging disabled")

        // Portrait playback always starts with controls visible (single tap toggles hide/show) without a pinned toggle.
        store.setPortraitFeedControlsPinned(false)
        let swipeSession = PortraitFeedSession(
            startVideo: seed, candidates: [seed], source: nil, allowsVerticalPaging: true)
        let swipeHolder = VideoDetailViewModelHolder()
        swipeHolder.configure(
            seedVideo: seed, api: deps.api, libraryStore: store, sessionStore: deps.sessionStore,
            sponsorBlockService: deps.sponsorBlockService, portraitFeed: swipeSession)
        let swipeVM = try XCTUnwrap(swipeHolder.viewModel)
        XCTAssertTrue(swipeVM.portraitFeedTopToolbarModel.isPortraitFeedActive)
        XCTAssertTrue(swipeVM.portraitFeedTopToolbarModel.isSwipeFeedMode)
        XCTAssertTrue(swipeVM.portraitFeedTopToolbarModel.showsHomePageSwitcher)
        XCTAssertTrue(swipeVM.portraitFeedTopToolbarModel.isBottomBarVisible)
        XCTAssertTrue(swipeVM.allowsPortraitFeedPaging)
    }
    @MainActor func testLightModeDarkBarAppearanceHoldOverridesAndRestoresNavigationAndToolbar() {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.setToolbarHidden(false, animated: false)
        nav.navigationBar.overrideUserInterfaceStyle = .light
        nav.toolbar.overrideUserInterfaceStyle = .light
        let holder = NSObject()

        VideoDetailEdgeEffectContainerAppearance.shared.hold(nav.navigationBar, style: .dark, for: holder)
        VideoDetailEdgeEffectContainerAppearance.shared.hold(nav.toolbar, style: .dark, for: holder)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(nav.toolbar.overrideUserInterfaceStyle, .dark)

        VideoDetailEdgeEffectContainerAppearance.shared.release(nav.navigationBar, for: holder)
        VideoDetailEdgeEffectContainerAppearance.shared.release(nav.toolbar, for: holder)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(nav.toolbar.overrideUserInterfaceStyle, .light)
    }
    func testDetailPortraitEntryShowsOnlyForClassicPortraitVideoOrCollapsedPortraitSession() {
        let portraitRatio: CGFloat = 9.0 / 16.0
        let landscapeRatio: CGFloat = 16.0 / 9.0
        let squareRatio: CGFloat = 1.0

        // Classic mode: only portrait videos show the entry button.
        XCTAssertTrue(
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: .classic, hasExistingPortraitSession: false, videoAspectRatio: portraitRatio))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: .classic, hasExistingPortraitSession: false, videoAspectRatio: landscapeRatio))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: .classic, hasExistingPortraitSession: false, videoAspectRatio: squareRatio))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: .classic, hasExistingPortraitSession: false, videoAspectRatio: 0))

        // Automatic / Portrait modes without an existing portrait session: never show.
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: .automatic, hasExistingPortraitSession: false, videoAspectRatio: landscapeRatio))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: .automatic, hasExistingPortraitSession: false, videoAspectRatio: portraitRatio))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: .portrait, hasExistingPortraitSession: false, videoAspectRatio: landscapeRatio))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsDetailPortraitEntry(
                mode: .portrait, hasExistingPortraitSession: false, videoAspectRatio: portraitRatio))

        // Returning from portrait fullscreen back to detail page: always show across modes and aspect ratios.
        for mode in HomeVideoPlaybackMode.allCases {
            XCTAssertTrue(
                PortraitFeedChromePolicy.showsDetailPortraitEntry(
                    mode: mode, hasExistingPortraitSession: true, videoAspectRatio: landscapeRatio))
            XCTAssertTrue(
                PortraitFeedChromePolicy.showsDetailPortraitEntry(
                    mode: mode, hasExistingPortraitSession: true, videoAspectRatio: portraitRatio))
        }
    }
    func testPortraitFeedHomeSwitcherPolicyShowsOnlyInSwipeFeedAndPreservesCustomMenuOrder() {
        XCTAssertTrue(
            PortraitFeedChromePolicy.showsHomePageSwitcher(isPortraitFeedActive: true, allowsVerticalPaging: true))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsHomePageSwitcher(isPortraitFeedActive: true, allowsVerticalPaging: false))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsHomePageSwitcher(isPortraitFeedActive: false, allowsVerticalPaging: true))

        XCTAssertEqual(
            PortraitFeedChromePolicy.homeSwitcherMenuOptions(for: [.live, .portraitStream, .recommend]),
            [.live, .portraitStream, .recommend])
        XCTAssertEqual(
            PortraitFeedChromePolicy.homeSwitcherMenuOptions(for: [.popular, .live]),
            [.popular, .live, .portraitStream])
        XCTAssertEqual(PortraitFeedChromePolicy.collapseToDetailSymbolName, "rectangle.topthird.inset.filled")
        XCTAssertNotNil(UIImage(systemName: PortraitFeedChromePolicy.collapseToDetailSymbolName))
        XCTAssertEqual(HomePageOption.portraitStream.systemImage, "play.square.stack")
        XCTAssertNotNil(UIImage(systemName: HomePageOption.portraitStream.systemImage))

        // Dedicated 「刷视频」 pushes a real PortraitFeedDetailRoute onto NavigationStack so iOS's official
        // interactive/content global swipe-back returns smoothly to 「刷视频」.
        XCTAssertTrue(PortraitFeedChromePolicy.opensDetailViaNavigationPush(allowsVerticalPaging: true))
        XCTAssertFalse(PortraitFeedChromePolicy.opensDetailViaNavigationPush(allowsVerticalPaging: false))
        XCTAssertTrue(PortraitFeedChromePolicy.showsPortraitSwipeFeedReturnButton(returnsToPortraitSwipeFeedOnPop: true))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsPortraitSwipeFeedReturnButton(returnsToPortraitSwipeFeedOnPop: false))

        // When Home default page is 「视频流」, dedicated 「视频流」 replaces bottom-left Back with Settings and
        // top-right Settings with Home-style Messages avatar button.
        let allOptions = HomePageOption.defaultOrder
        XCTAssertTrue(
            PortraitFeedChromePolicy.usesDefaultHomeStreamChrome(
                showsHomePageSwitcher: true, defaultHomePage: .portraitStream, visibleHomeOptions: allOptions))
        XCTAssertFalse(
            PortraitFeedChromePolicy.usesDefaultHomeStreamChrome(
                showsHomePageSwitcher: false, defaultHomePage: .portraitStream, visibleHomeOptions: allOptions))
        XCTAssertFalse(
            PortraitFeedChromePolicy.usesDefaultHomeStreamChrome(
                showsHomePageSwitcher: true, defaultHomePage: .recommend, visibleHomeOptions: allOptions))
        XCTAssertFalse(
            PortraitFeedChromePolicy.usesDefaultHomeStreamChrome(
                showsHomePageSwitcher: true, defaultHomePage: .portraitStream,
                visibleHomeOptions: [.recommend, .popular]))

        // Top-leading Home switcher pill (`视频流 ⌄`) shows ONLY when Home default page is `.portraitStream`.
        XCTAssertTrue(
            PortraitFeedChromePolicy.showsTopBarHomeSwitcherPill(
                isPortraitFeedActive: true, allowsVerticalPaging: true,
                defaultHomePage: .portraitStream, visibleHomeOptions: allOptions))
        for nonStreamDefault in [HomePageOption.recommend, .popular, .live] {
            XCTAssertFalse(
                PortraitFeedChromePolicy.showsTopBarHomeSwitcherPill(
                    isPortraitFeedActive: true, allowsVerticalPaging: true,
                    defaultHomePage: nonStreamDefault, visibleHomeOptions: allOptions),
                "Home switcher pill must stay hidden when default Home page is \(nonStreamDefault.title)")
        }
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsTopBarHomeSwitcherPill(
                isPortraitFeedActive: true, allowsVerticalPaging: false,
                defaultHomePage: .portraitStream, visibleHomeOptions: allOptions))
        XCTAssertFalse(
            PortraitFeedChromePolicy.showsTopBarHomeSwitcherPill(
                isPortraitFeedActive: true, allowsVerticalPaging: true,
                defaultHomePage: .portraitStream, visibleHomeOptions: [.recommend, .popular]))
        let seed = video("BV1routeA")
        let route1 = PortraitFeedDetailRoute(video: seed, initialResumeTime: 18.5)
        let route2 = PortraitFeedDetailRoute(video: seed, initialResumeTime: 18.5)
        XCTAssertNotEqual(route1, route2)
        XCTAssertEqual(route1.initialResumeTime, 18.5)

        // Landscape fullscreen transition center matches PortraitFeedChromePolicy.videoLift (41% screen height)
        // when returning to / entering from portrait feed, and stays at midY for regular detail pages.
        let portraitBounds = CGRect(x: 0, y: 0, width: 393, height: 852)
        let expectedLift = PortraitFeedChromePolicy.videoLift(containerSize: portraitBounds.size, aspectRatio: 16.0 / 9.0)
        XCTAssertGreaterThan(expectedLift, 70)
        let liftedCenter = VideoFullscreenTransitionGeometry.portraitInlineVideoCenter(
            in: portraitBounds, aspectRatio: 16.0 / 9.0, appliesPortraitFeedLift: true)
        XCTAssertEqual(liftedCenter.x, portraitBounds.midX, accuracy: 0.01)
        XCTAssertEqual(liftedCenter.y, portraitBounds.midY - expectedLift, accuracy: 0.01)

        let regularCenter = VideoFullscreenTransitionGeometry.portraitInlineVideoCenter(
            in: portraitBounds, aspectRatio: 16.0 / 9.0, appliesPortraitFeedLift: false)
        XCTAssertEqual(regularCenter, CGPoint(x: portraitBounds.midX, y: portraitBounds.midY))

        let verticalCenter = VideoFullscreenTransitionGeometry.portraitInlineVideoCenter(
            in: portraitBounds, aspectRatio: 9.0 / 16.0, appliesPortraitFeedLift: true)
        XCTAssertEqual(verticalCenter, CGPoint(x: portraitBounds.midX, y: portraitBounds.midY))
    }
    @MainActor func testSwipeFeedTopBarRendersLeadingHomeSwitcherPillAndCollapseButtonWithoutOverlap() async throws {
        let toolbarModel = PortraitFeedTopToolbarModel()
        toolbarModel.update(
            isPortraitFeedActive: true, isSwipeFeedMode: true, showsHomePageSwitcher: true, isVisible: true,
            interactionCounts: nil)
        let interactionStore = VideoDetailInteractionRenderStore()

        let deps = AppDependencies()
        let root = NavigationStack {
            Color.black
                .ignoresSafeArea()
                .modifier(PortraitFeedTopToolbarModifier(model: toolbarModel, interactionStore: interactionStore))
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .environmentObject(deps.sessionStore)
                .environment(\.visibleHomePageOptions, [.recommend, .popular, .live, .portraitStream])
                .environment(\.defaultHomePageOption, .portraitStream)
        }
        let host = UIHostingController(rootView: root)
        let frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = frame
        } else {
            window = UIWindow(frame: frame)
        }
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        host.view.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))

        func findNavigationController(in vc: UIViewController) -> UINavigationController? {
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children {
                if let found = findNavigationController(in: child) { return found }
            }
            return nil
        }

        let nav = try XCTUnwrap(findNavigationController(in: host))
        let topItem = try XCTUnwrap(nav.topViewController?.navigationItem)
        let leadingItems = (topItem.leadingItemGroups.flatMap(\.barButtonItems)) + (topItem.leftBarButtonItems ?? [])
        let trailingItems = (topItem.trailingItemGroups.flatMap(\.barButtonItems)) + (topItem.rightBarButtonItems ?? [])
        let nonSpacerLeadingItems = leadingItems.filter { $0.customView != nil || $0.image != nil || $0.menu != nil }
        let nonSpacerTrailingItems = trailingItems.filter { $0.customView != nil || $0.image != nil || $0.menu != nil }
        XCTAssertGreaterThanOrEqual(
            nonSpacerLeadingItems.count, 2,
            "Swipe-feed top-leading bar must mount both Home switcher pill and collapse button with clear glass; leadingGroups=\(topItem.leadingItemGroups.count), leadingItems=\(leadingItems.map { ($0.hidesSharedBackground, $0.customView != nil, $0.image != nil, $0.menu != nil) })")
        XCTAssertGreaterThanOrEqual(
            nonSpacerTrailingItems.count, 1,
            "Swipe-feed top-trailing bar must mount settings button with clear glass")
        for item in nonSpacerLeadingItems + nonSpacerTrailingItems {
            XCTAssertTrue(
                item.hidesSharedBackground,
                "Top bar items must hide .regular shared background to render pure .clear Liquid Glass")
        }

        let navBar = nav.navigationBar
        func collectInteractiveFrames(in view: UIView) -> [CGRect] {
            var result: [CGRect] = []
            if view is UIControl || view.accessibilityIdentifier?.hasPrefix("ui.player.") == true {
                let rect = view.convert(view.bounds, to: window)
                if rect.width >= 20, rect.height >= 20, !view.isHidden, view.alpha > 0.01 {
                    result.append(rect)
                }
                return result
            }
            for sub in view.subviews {
                result.append(contentsOf: collectInteractiveFrames(in: sub))
            }
            return result
        }
        var visibleFrames = collectInteractiveFrames(in: navBar)
        for item in nonSpacerLeadingItems + nonSpacerTrailingItems {
            guard let customView = item.customView, customView.window != nil else { continue }
            let rect = customView.convert(customView.bounds, to: window)
            if rect.width >= 20, rect.height >= 20, !visibleFrames.contains(where: { abs($0.minX - rect.minX) < 6 }) {
                visibleFrames.append(rect)
            }
        }
        visibleFrames.sort { $0.minX < $1.minX }

        XCTAssertGreaterThanOrEqual(
            visibleFrames.count, 3,
            "Top bar must render Home switcher pill, collapse button, and trailing settings button, got \(visibleFrames)")
        guard visibleFrames.count >= 3 else { return }
        let switcherFrame = visibleFrames[0]
        let collapseFrame = visibleFrames[1]
        let settingsFrame = visibleFrames[visibleFrames.count - 1]
        XCTAssertGreaterThan(switcherFrame.width, 55, "Home switcher pill should be wider than a circular icon button")
        XCTAssertLessThan(switcherFrame.maxX, collapseFrame.minX, "Home switcher pill must not overlap collapse button")
        XCTAssertLessThan(collapseFrame.maxX, settingsFrame.minX, "Collapse button must not overlap settings button")
    }

    @MainActor func testSwipeFeedTopBarHidesHomeSwitcherPillWhenDefaultHomePageIsNotPortraitStream() async throws {
        let toolbarModel = PortraitFeedTopToolbarModel()
        toolbarModel.update(
            isPortraitFeedActive: true, isSwipeFeedMode: true, showsHomePageSwitcher: true, isVisible: true,
            interactionCounts: nil)
        let interactionStore = VideoDetailInteractionRenderStore()

        let root = NavigationStack {
            Color.black
                .ignoresSafeArea()
                .modifier(PortraitFeedTopToolbarModifier(model: toolbarModel, interactionStore: interactionStore))
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .environment(\.visibleHomePageOptions, [.recommend, .popular, .live, .portraitStream])
                .environment(\.defaultHomePageOption, .recommend)
        }
        let host = UIHostingController(rootView: root)
        let frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = frame
        } else {
            window = UIWindow(frame: frame)
        }
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        host.view.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))

        func findNavigationController(in vc: UIViewController) -> UINavigationController? {
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children {
                if let found = findNavigationController(in: child) { return found }
            }
            return nil
        }

        let nav = try XCTUnwrap(findNavigationController(in: host))
        let topItem = try XCTUnwrap(nav.topViewController?.navigationItem)
        let leadingItems = (topItem.leadingItemGroups.flatMap(\.barButtonItems)) + (topItem.leftBarButtonItems ?? [])
        let trailingItems = (topItem.trailingItemGroups.flatMap(\.barButtonItems)) + (topItem.rightBarButtonItems ?? [])
        let nonSpacerLeadingItems = leadingItems.filter { $0.customView != nil || $0.image != nil || $0.menu != nil }
        let nonSpacerTrailingItems = trailingItems.filter { $0.customView != nil || $0.image != nil || $0.menu != nil }
        XCTAssertEqual(
            nonSpacerLeadingItems.count, 1,
            "When Home default page is not 视频流, top-leading bar must render only the collapse button without the Home switcher pill")
        XCTAssertGreaterThanOrEqual(
            nonSpacerTrailingItems.count, 1,
            "Top-trailing bar must still render the settings button")
        for item in nonSpacerLeadingItems + nonSpacerTrailingItems {
            XCTAssertTrue(
                item.hidesSharedBackground,
                "Top bar items must hide .regular shared background to render pure .clear Liquid Glass")
        }
    }

    @MainActor func testPortraitFeedLandscapePlaybackSettingsAndCommentSheetsLockToSingleDetent() async throws {
        struct SettingsItem: Identifiable { let id = "settings" }
        struct CommentItem: Identifiable { let id = "comments" }
        final class Driver: ObservableObject {
            @Published var settingsItem: SettingsItem?
            @Published var commentItem: CommentItem?
            @Published var settingsPath: [Int] = []
        }
        struct Host: View {
            @ObservedObject var driver: Driver
            let context: AppVideoSheetContext
            var body: some View {
                Color.black
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .appFullWidthVideoSheet(
                        item: $driver.settingsItem,
                        context: context,
                        kind: .mediumOrLarge,
                        anchorsToSplitPlayerColumn: true
                    ) { _ in
                        NavigationStack(path: $driver.settingsPath) {
                            List {
                                Text("播放设置内容")
                            }
                            .appNativeSheetRootChrome(title: "播放设置") {
                                driver.settingsItem = nil
                            }
                            .navigationDestination(for: Int.self) { _ in
                                Text("清晰度子页")
                                    .applyManagedStackedBelowVideoDetents()
                            }
                        }
                    }
                    .appFullWidthCommentSheet(item: $driver.commentItem) { _ in
                        CommentOwnerProfileNavigationContainer(title: "评论") {
                            ScrollView {
                                Text("评论内容")
                            }
                        }
                        .commentSheetPresentation(onDismiss: { driver.commentItem = nil }, onRefresh: {})
                    }
                    .environment(\.appVideoSheetContext, context)
            }
        }

        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        let bounds = windowScene?.screen.bounds ?? CGRect(x: 0, y: 0, width: 440, height: 956)
        let context = AppVideoSheetContext(
            adaptiveMode: .fullscreen,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: true,
            containerWidth: bounds.width,
            containerHeight: bounds.height,
            playerBottomY: bounds.height,
            playerCenterX: bounds.width / 2,
            videoAspectRatio: 16.0 / 9.0,
            isPortraitFeedPresentationActive: true
        )
        let driver = Driver()
        let hostVC = UIHostingController(rootView: Host(driver: driver, context: context))
        let window = windowScene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: bounds)
        window.frame = bounds
        window.rootViewController = hostVC
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        try await Task.sleep(for: .milliseconds(250))

        // 1) 验证视频流横屏视频的「播放设置」弹窗锁定为单一 65% 高度档位，且推入子页不退化为多档
        driver.settingsItem = SettingsItem()
        for _ in 0..<25 where hostVC.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(80))
        }
        let settingsVC = try XCTUnwrap(hostVC.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let settingsSheet = try XCTUnwrap(settingsVC.sheetPresentationController)
        let settingsHeight = settingsVC.view.bounds.height
        XCTAssertEqual(
            settingsSheet.detents.count, 1,
            "视频流横屏视频播放设置弹窗应仅保留 1 个固定高度档位，实测 \(settingsSheet.detents.map(\.identifier.rawValue))")
        XCTAssertFalse(
            settingsSheet.detents.contains { $0.identifier == .large || $0.identifier == .medium },
            "视频流横屏视频播放设置弹窗不得退化为系统 .medium/.large 档位")

        driver.settingsPath = [1]
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(
            settingsSheet.detents.count, 1,
            "视频流播放设置推入二级子页后仍应保持单一固定高度档位")

        driver.settingsPath = []
        driver.settingsItem = nil
        for _ in 0..<25 where hostVC.presentedViewController != nil {
            try await Task.sleep(for: .milliseconds(80))
        }

        // 2) 验证同一视频流横屏视频的「评论」弹窗同样锁定为单一 65% 高度档位，且高度与播放设置一致
        driver.commentItem = CommentItem()
        for _ in 0..<25 where hostVC.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(80))
        }
        let commentVC = try XCTUnwrap(hostVC.presentedViewController)
        try await Task.sleep(for: .milliseconds(450))
        let commentSheet = try XCTUnwrap(commentVC.sheetPresentationController)
        let commentHeight = commentVC.view.bounds.height
        XCTAssertEqual(
            commentSheet.detents.count, 1,
            "视频流横屏视频评论弹窗应仅保留 1 个固定高度档位，实测 \(commentSheet.detents.map(\.identifier.rawValue))")
        XCTAssertFalse(
            commentSheet.detents.contains { $0.identifier == .large || $0.identifier == .medium },
            "视频流横屏视频评论弹窗不得包含系统 .medium/.large 展开档位")
        XCTAssertEqual(
            settingsHeight, commentHeight, accuracy: 8,
            "视频流横屏视频播放设置高度(\(settingsHeight))应与评论弹窗高度(\(commentHeight))一致")
    }

    @MainActor func testPortraitFeedNativeGlassBarsResolveDarkTraitAndStayDarkInLightMode() async throws {
        final class StateDriver: ObservableObject {
            @Published var path: [Int] = []
            var observedSheetContentScheme: ColorScheme?
        }
        struct SheetSchemeProbe: View {
            @Environment(\.appContentColorScheme) private var appContentColorScheme
            let onReport: (ColorScheme?) -> Void
            var body: some View {
                Color.black.ignoresSafeArea()
                    .onAppear { onReport(appContentColorScheme) }
                    .onChange(of: appContentColorScheme) { _, next in onReport(next) }
            }
        }
        struct RootToolbarProbe: UIViewRepresentable {
            func makeUIView(context _: Context) -> UIButton {
                let button = UIButton(type: .system)
                button.setImage(UIImage(systemName: "house"), for: .normal)
                return button
            }
            func updateUIView(_ uiView: UIButton, context _: Context) {}
        }
        struct RealRootHost: View {
            @ObservedObject var driver: StateDriver
            let toolbarModel: PortraitFeedTopToolbarModel
            let interactionStore: VideoDetailInteractionRenderStore
            var body: some View {
                NavigationStack(path: $driver.path) {
                    Color.white.ignoresSafeArea()
                        .toolbar {
                            ToolbarItem(placement: .bottomBar) {
                                RootToolbarProbe().frame(width: 44, height: 44)
                            }
                        }
                        .navigationTitle("首页")
                        .toolbarTitleDisplayMode(.inline)
                        .toolbarVisibility(.visible, for: .navigationBar)
                        .toolbarVisibility(.visible, for: .bottomBar)
                        .toolbarColorScheme(.light, for: .bottomBar)
                        .toolbarColorScheme(.light, for: .navigationBar)
                        .navigationDestination(for: Int.self) { _ in
                            PlaybackDetailPageHost(
                                hidesSystemChrome: .constant(false),
                                allowsDuoVerticalBarWhileChromeHidden: true,
                                forcesDarkToolbarAppearance: true,
                                background: .black,
                                navigationBarVisibility: .visible,
                                navigationBarBackgroundVisibility: .hidden,
                                hidesBackButton: true,
                                statusBarStyle: .lightContent
                            ) {
                                SheetSchemeProbe { driver.observedSheetContentScheme = $0 }
                                    .modifier(
                                        PortraitFeedTopToolbarModifier(
                                            model: toolbarModel, interactionStore: interactionStore))
                            }
                            .toolbarBackground(.hidden, for: .bottomBar)
                            .toolbarVisibility(.visible, for: .bottomBar)
                            .toolbarColorScheme(.dark, for: .bottomBar)
                            .environment(\.colorScheme, .dark)
                        }
                }
                .environment(\.visibleHomePageOptions, [.recommend, .popular, .live, .portraitStream])
                .environment(\.defaultHomePageOption, .recommend)
                .environment(\.disablesDuoVerticalBar, true)
                .environment(\.appContentColorScheme, .light)
                .preferredColorScheme(.light)
                .adaptiveDuoFullscreenChrome(isHidden: true, statusBarHidden: false, persistentOverlaysHidden: false)
            }
        }
        func findNavigationController(in vc: UIViewController) -> UINavigationController? {
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children {
                if let found = findNavigationController(in: child) { return found }
            }
            return nil
        }

        func renderedToolbarViews(in nav: UINavigationController, window: UIWindow) -> [UIView] {
            (nav.topViewController?.toolbarItems ?? []).compactMap(\.customView).filter {
                $0.window === window && !$0.isHidden && $0.alpha > 0.01 && $0.bounds.width >= 20 && $0.bounds.height >= 20
            }
        }
        let toolbarModel = PortraitFeedTopToolbarModel()
        toolbarModel.update(
            isPortraitFeedActive: true, isSwipeFeedMode: true, showsHomePageSwitcher: false, isVisible: true,
            interactionCounts: nil)
        let driver = StateDriver()
        let host = UIHostingController(
            rootView: RealRootHost(
                driver: driver, toolbarModel: toolbarModel, interactionStore: VideoDetailInteractionRenderStore()))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }

        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        let nav = try XCTUnwrap(findNavigationController(in: host))
        XCTAssertEqual(nav.navigationBar.traitCollection.userInterfaceStyle, .light)

        driver.path = [1]
        try await Task.sleep(for: .milliseconds(450))
        let toolbarViews = renderedToolbarViews(in: nav, window: window)
        XCTAssertGreaterThanOrEqual(toolbarViews.count, 3, "Portrait feed must mount three bottom toolbar groups.")
        XCTAssertTrue(nav.navigationBar.window === window)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(nav.navigationBar.traitCollection.userInterfaceStyle, .dark)
        let toolbarRect = toolbarViews.reduce(CGRect.null) { rect, view in
            rect.union(view.convert(view.bounds, to: window))
        }
        // Sample the actual bars, which can be placed differently on Duo displays.
        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = 1
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: rendererFormat)
        var captured = false
        let image = renderer.image { _ in
            captured = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        XCTAssertTrue(captured)
        let cgImage = try XCTUnwrap(image.cgImage)
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        func assertDarkGlass(in region: CGRect, name: String) {
            let rect = region.intersection(window.bounds).integral
            XCTAssertFalse(rect.isNull || rect.isEmpty, "\(name) must have visible bounds")
            guard !rect.isNull, !rect.isEmpty else { return }
            var darkPixels = 0
            var luminances = [Double]()
            for y in stride(from: max(0, Int(rect.minY)), to: min(height, Int(rect.maxY)), by: 2) {
                for x in stride(from: max(0, Int(rect.minX)), to: min(width, Int(rect.maxX)), by: 2) {
                    let offset = (y * width + x) * 4
                    let r = Double(pixels[offset])
                    let g = Double(pixels[offset + 1])
                    let b = Double(pixels[offset + 2])
                    let luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
                    if luminance < 0.25 { darkPixels += 1 }
                    if luminance > 0.06 && luminance < 0.75 { luminances.append(luminance) }
                }
            }
            if luminances.count > 200 {
                luminances.sort()
                XCTAssertLessThan(luminances[luminances.count / 2], 0.25, "\(name) glass must remain dark")
            } else {
                // On iOS 26.5 software-rendered simulators, dark glass bars over black render below 0.06 luminance.
                XCTAssertGreaterThan(darkPixels, 200, "\(name) must remain dark without light-mode bleed")
            }
        }
        assertDarkGlass(in: nav.navigationBar.convert(nav.navigationBar.bounds, to: window), name: "Navigation bar")
        assertDarkGlass(in: toolbarRect, name: "Toolbar")
        // Sheets continue to use the app's light content appearance.
        XCTAssertEqual(driver.observedSheetContentScheme, .light)

        driver.path = []
        let deadline = ContinuousClock.now + .seconds(3)
        while (nav.viewControllers.count != 1 || nav.transitionCoordinator != nil
            || nav.navigationBar.window !== window
            || nav.navigationBar.traitCollection.userInterfaceStyle != .light
            || renderedToolbarViews(in: nav, window: window).isEmpty), ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(20))
            window.layoutIfNeeded()
            nav.navigationBar.updateTraitsIfNeeded()
        }
        XCTAssertEqual(nav.viewControllers.count, 1)
        XCTAssertNil(nav.transitionCoordinator)
        XCTAssertTrue(nav.navigationBar.window === window)
        XCTAssertEqual(nav.navigationBar.traitCollection.userInterfaceStyle, .light)
        let restoredToolbarViews = renderedToolbarViews(in: nav, window: window)
        XCTAssertFalse(restoredToolbarViews.isEmpty, "The root bottom toolbar must be mounted after pop.")
        for view in restoredToolbarViews {
            XCTAssertEqual(view.traitCollection.userInterfaceStyle, .light)
        }

    }

    func testPortraitFeedHasCompleteMetadataSkipsRedundantDetailRefetchForStoryItems() {
        let completeStoryItem = VideoItem(
            bvid: "BV1story12345",
            aid: 117760420028087,
            title: "Story 视频",
            pic: nil,
            desc: "简介",
            duration: 45,
            pubdate: 1765600000,
            owner: VideoOwner(mid: 1543008588, name: "测试UP", face: nil),
            stat: VideoStat(view: 1000, danmaku: 10, reply: 20, like: 300, coin: 40, favorite: 50),
            cid: 44327767658,
            pages: nil,
            dimension: VideoDimension(width: 1080, height: 1920, rotate: 0))
        XCTAssertTrue(VideoDetailViewModel.hasCompletePortraitFeedMetadata(completeStoryItem))

        let missingStatItem = VideoItem(
            bvid: "BV1app1234567",
            aid: 123456,
            title: "常规推荐",
            pic: nil,
            desc: nil,
            duration: 60,
            pubdate: nil,
            owner: VideoOwner(mid: 100, name: "UP", face: nil),
            stat: nil,
            cid: 654321,
            pages: nil,
            dimension: nil)
        XCTAssertFalse(VideoDetailViewModel.hasCompletePortraitFeedMetadata(missingStatItem))
    }

    func testPortraitFeedSheetsForceDarkAppearanceEvenInLightMode() {
        XCTAssertEqual(
            AppSheetAppearancePolicy.resolvedColorScheme(
                appearanceMode: .light, appContentColorScheme: .dark, inheritedColorScheme: .dark),
            .light,
            "CommentActionModalsModifier needs explicit forcedColorScheme when AppAppearanceMode is pinned to .light")
        let forcedDark: ColorScheme? = .dark
        let resolvedForPortraitFeed = forcedDark ?? AppSheetAppearancePolicy.resolvedColorScheme(
            appearanceMode: .light, appContentColorScheme: .dark, inheritedColorScheme: .light)
        XCTAssertEqual(resolvedForPortraitFeed, .dark)
        let resolvedOutsidePortraitFeed = (nil as ColorScheme?) ?? AppSheetAppearancePolicy.resolvedColorScheme(
            appearanceMode: .light, appContentColorScheme: .light, inheritedColorScheme: .light)
        XCTAssertEqual(resolvedOutsidePortraitFeed, .light)
    }

    func testRootAppearancePolicyPreventsColdLaunchStatusBarContrastOscillationWhenSystemAppearanceUnknown() {
        XCTAssertFalse(
            RootAppearancePolicy.usesVideoStatusBarContrast(
                isRequested: true,
                contentColorScheme: .light,
                isDuoInnerDisplay: false,
                isDuoFoldedCoverDisplay: false,
                hasKnownSystemAppearance: false
            )
        )
        XCTAssertTrue(
            RootAppearancePolicy.usesVideoStatusBarContrast(
                isRequested: true,
                contentColorScheme: .light,
                isDuoInnerDisplay: false,
                isDuoFoldedCoverDisplay: false,
                hasKnownSystemAppearance: true
            )
        )
        XCTAssertFalse(
            RootAppearancePolicy.usesVideoStatusBarContrast(
                isRequested: true,
                contentColorScheme: .dark,
                isDuoInnerDisplay: false,
                isDuoFoldedCoverDisplay: false,
                hasKnownSystemAppearance: true
            )
        )
    }

    func testPortraitFeedDuoVerticalBarPolicyAndClearanceAlignWithBarAxis() {
        XCTAssertTrue(
            PortraitFeedChromePolicy.allowsDuoVerticalBar(
                isPortraitFeedPresentationActive: true,
                isLayoutLandscape: false,
                isFullscreenStageActive: false,
                isBottomBarVisible: true))
        XCTAssertFalse(
            PortraitFeedChromePolicy.allowsDuoVerticalBar(
                isPortraitFeedPresentationActive: true,
                isLayoutLandscape: true,
                isFullscreenStageActive: false,
                isBottomBarVisible: true))
        XCTAssertFalse(
            PortraitFeedChromePolicy.allowsDuoVerticalBar(
                isPortraitFeedPresentationActive: true,
                isLayoutLandscape: false,
                isFullscreenStageActive: true,
                isBottomBarVisible: true))
        XCTAssertFalse(
            PortraitFeedChromePolicy.allowsDuoVerticalBar(
                isPortraitFeedPresentationActive: true,
                isLayoutLandscape: false,
                isFullscreenStageActive: false,
                isBottomBarVisible: false))
        XCTAssertFalse(
            PortraitFeedChromePolicy.allowsDuoVerticalBar(
                isPortraitFeedPresentationActive: false,
                isLayoutLandscape: false,
                isFullscreenStageActive: false,
                isBottomBarVisible: true))

        XCTAssertFalse(
            PortraitFeedChromePolicy.usesVerticalRightRail(
                disablesDuoVerticalBar: true,
                envUsesDuoVerticalBar: true,
                detectedVerticalTrailingRail: true))
        XCTAssertTrue(
            PortraitFeedChromePolicy.usesVerticalRightRail(
                disablesDuoVerticalBar: false,
                envUsesDuoVerticalBar: true,
                detectedVerticalTrailingRail: false))
        XCTAssertTrue(
            PortraitFeedChromePolicy.usesVerticalRightRail(
                disablesDuoVerticalBar: false,
                envUsesDuoVerticalBar: false,
                detectedVerticalTrailingRail: true))
        XCTAssertFalse(
            PortraitFeedChromePolicy.usesVerticalRightRail(
                disablesDuoVerticalBar: false,
                envUsesDuoVerticalBar: false,
                detectedVerticalTrailingRail: false))

        XCTAssertEqual(PortraitFeedChromePolicy.swipeFeedBottomClearance(usesVerticalRightRail: true), 10)
        XCTAssertEqual(PortraitFeedChromePolicy.swipeFeedBottomClearance(usesVerticalRightRail: false), 62)
        XCTAssertEqual(
            PortraitFeedChromePolicy.swipeFeedTrailingClearance(usesVerticalRightRail: false, detectedTrailingSafeInset: 84),
            0)
        XCTAssertEqual(
            PortraitFeedChromePolicy.swipeFeedTrailingClearance(usesVerticalRightRail: true, detectedTrailingSafeInset: 0),
            PortraitFeedChromePolicy.swipeFeedVerticalRailMinimumTrailingClearance)
        XCTAssertEqual(
            PortraitFeedChromePolicy.swipeFeedTrailingClearance(usesVerticalRightRail: true, detectedTrailingSafeInset: 84),
            84)

        // Duo unfolded inner landscape (951x669) natively supports vertical rail and honors duoBarAxis, while
        // rotating between inner portrait (669x951) and inner landscape (951x669) keeps portrait feed active.
        let duoInnerPortrait = CGSize(width: 669, height: 951)
        let duoInnerLandscape = CGSize(width: 951, height: 669)
        XCTAssertTrue(
            AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: duoInnerLandscape, userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: duoInnerPortrait, userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.disablesDuoVerticalBar(
                containerSize: duoInnerLandscape, userInterfaceIdiom: .phone, outerAxis: .vertical, innerAxis: .vertical))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.disablesDuoVerticalBar(
                containerSize: duoInnerLandscape, userInterfaceIdiom: .phone,
                outerAxis: .horizontal, innerAxis: .horizontal))
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: duoInnerPortrait, to: duoInnerLandscape,
                isCurrentlyInPlaceFullscreen: false, isCurrentlyPortraitFullscreen: true,
                targetTreatsLandscapeAsSplitDetail: true, autoFullscreenEnabled: true),
            .keepCurrent)
    }

    func testDuoInnerLandscapeFullscreenExitKeepsImmersiveChromeAndNeverFlashesCompactBottomBar() {
        // Duo unfolded inner landscape (951x669) in horizontal-bar mode (or iPad split): exiting in-place fullscreen
        // must keep immersive chrome true so the native compact bottom bar (Back + 简介/评论) never flashes over Intro.
        XCTAssertTrue(
            VideoDetailImmersiveChromePolicy.shouldUseImmersiveChrome(
                isLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                isInPlaceFullscreen: true,
                isPortraitFeedPresentationActive: false,
                ignoresTemporaryStageFullscreen: true,
                isTwoColumnSplit: true,
                usesDuoVerticalRailInTwoColumnSplit: false))
        // Duo unfolded inner landscape (951x669) in vertical-rail mode: exiting in-place fullscreen restores the
        // right vertical rail (Back + Comment + Danmaku, no 简介/评论 switcher).
        XCTAssertFalse(
            VideoDetailImmersiveChromePolicy.shouldUseImmersiveChrome(
                isLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                isInPlaceFullscreen: true,
                isPortraitFeedPresentationActive: false,
                ignoresTemporaryStageFullscreen: true,
                isTwoColumnSplit: true,
                usesDuoVerticalRailInTwoColumnSplit: true))
        // Compact phone portrait: exiting fullscreen restores the compact native bottom bar.
        XCTAssertFalse(
            VideoDetailImmersiveChromePolicy.shouldUseImmersiveChrome(
                isLandscapeFullscreen: false,
                isPortraitFullscreen: true,
                isInPlaceFullscreen: false,
                isPortraitFeedPresentationActive: false,
                ignoresTemporaryStageFullscreen: true,
                isTwoColumnSplit: false,
                usesDuoVerticalRailInTwoColumnSplit: false))
        // PortraitFeed remains immersive when exiting a temporary landscape fullscreen stage.
        XCTAssertTrue(
            VideoDetailImmersiveChromePolicy.shouldUseImmersiveChrome(
                isLandscapeFullscreen: false,
                isPortraitFullscreen: true,
                isInPlaceFullscreen: false,
                isPortraitFeedPresentationActive: true,
                ignoresTemporaryStageFullscreen: true,
                isTwoColumnSplit: false,
                usesDuoVerticalRailInTwoColumnSplit: false))

        // Defense-in-depth: VideoDetailBottomToolbarModifier must always suppress the horizontal compact bottom bar
        // on two-column split layouts whenever vertical right rail is inactive.
        XCTAssertTrue(
            VideoDetailBottomToolbarModifier.suppressesBottomToolbar(
                isHidden: false, isTwoColumnSplit: true, isVerticalRightRail: false))
        XCTAssertFalse(
            VideoDetailBottomToolbarModifier.suppressesBottomToolbar(
                isHidden: false, isTwoColumnSplit: true, isVerticalRightRail: true))
        XCTAssertTrue(
            VideoDetailBottomToolbarModifier.suppressesBottomToolbar(
                isHidden: true, isTwoColumnSplit: true, isVerticalRightRail: true))
        XCTAssertFalse(
            VideoDetailBottomToolbarModifier.suppressesBottomToolbar(
                isHidden: false, isTwoColumnSplit: false, isVerticalRightRail: false))
    }

    @MainActor
    func testDuoVerticalRailSwipeFeedToolbarKeepsVerticalLayoutAndTitlelessItemsWhenCountsAreVisible() async throws {
        func findNav(in vc: UIViewController) -> UINavigationController? {
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children {
                if let found = findNav(in: child) { return found }
            }
            return nil
        }

        let toolbarModel = PortraitFeedTopToolbarModel()
        let counts = try XCTUnwrap(
            PortraitFeedInteractionCounts(
                enabled: true,
                stat: VideoStat(view: 20_000, reply: 55, like: 12_400, coin: 39, favorite: 558)))
        toolbarModel.update(
            isPortraitFeedActive: true, isSwipeFeedMode: true, isVisible: true, interactionCounts: counts)
        let interactionStore = VideoDetailInteractionRenderStore()
        interactionStore.update(
            interactionState: VideoInteractionState(isLiked: true, coinCount: 1, isFavorited: true, isFollowing: false),
            interactionMessage: nil, isMutatingInteraction: false, isMutatingLike: false,
            isMutatingCoin: false, isMutatingFavorite: false, isMutatingFollow: false, playbackFallbackMessage: nil)

        let root = NavigationStack {
            Color.black.ignoresSafeArea()
                .modifier(PortraitFeedTopToolbarModifier(model: toolbarModel, interactionStore: interactionStore))
                .toolbarBackground(.hidden, for: .bottomBar)
                .toolbarColorScheme(.dark, for: .bottomBar)
        }
        .environment(\.isDuoVerticalBarSupported, true)
        .environment(\.disablesDuoVerticalBar, false)

        let host = UIHostingController(rootView: root)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 466, height: 678))
        }
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        host.view.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(350))

        let nav = try XCTUnwrap(findNav(in: host))
        let toolbar = try XCTUnwrap(nav.toolbar)
        let items = (toolbar.items?.isEmpty == false ? toolbar.items : nav.topViewController?.toolbarItems) ?? []
        XCTAssertEqual(items.count, 8, "Expected Back + flexible + 4 actions + flexible + Danmaku")
        for (idx, item) in items.enumerated() {
            XCTAssertNil(
                item.title,
                "Vertical-rail toolbar item [\(idx)] must keep title == nil so iOS 27.1 Duo never demotes the vertical rail to horizontal")
        }

        // Verify the rendered stacked image is non-empty and fits iOS 27.1 Duo's 42x36 vertical-rail cell 1:1.
        let rendered = PortraitFeedVerticalRailIconRenderer.image(
            symbolName: "hand.thumbsup.fill", count: "12.3k", isActive: true,
            tintColor: .pink, increasedContrast: false, countFontSize: 11, displayScale: 3)
        XCTAssertEqual(rendered.size, PortraitFeedVerticalRailIconRenderer.canvasSize)
        XCTAssertEqual(rendered.size, CGSize(width: 40, height: 34))
        XCTAssertGreaterThanOrEqual(PortraitFeedVerticalRailIconRenderer.verticalSpacing, 2.5)
        XCTAssertGreaterThanOrEqual(PortraitFeedVerticalRailIconRenderer.minimumCountFontSize, 10.0)
        XCTAssertEqual(rendered.renderingMode, .alwaysOriginal)

        // When executed on a Duo vertical-rail display (e.g., folded cover 466x678), verify actual button geometry
        // stacks vertically along the trailing rail rather than collapsing to a horizontal bottom bar.
        if AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(for: window) {
            let itemFrames = items.compactMap { item -> CGRect? in
                guard let customView = item.customView, customView.window != nil else { return nil }
                return customView.convert(customView.bounds, to: window)
            }
            print("[VERIFY_VRAIL] win=\(window.bounds.size) safe=\(window.safeAreaInsets) frames=\(itemFrames)")
            XCTAssertEqual(itemFrames.count, 6, "Expected 6 interactive vertical-rail toolbar items")
            guard let first = itemFrames.first else { return }
            for frame in itemFrames {
                XCTAssertGreaterThan(
                    frame.minX, window.bounds.width * 0.7,
                    "Vertical-rail button \(frame) fell back off the trailing rail on Duo")
                XCTAssertLessThanOrEqual(
                    abs(frame.midX - first.midX), 10,
                    "All vertical-rail buttons should share the same trailing vertical column: \(itemFrames)")
            }
            for pair in zip(itemFrames, itemFrames.dropFirst()) {
                XCTAssertLessThan(
                    pair.0.midY, pair.1.midY,
                    "Vertical-rail buttons must stack top-to-bottom rather than horizontally: \(itemFrames)")
            }
        }
    }

    @MainActor
    func testLightModePushToPortraitFeedLocksToolbarDarkBeforeLoadedContentAndRestoresOnPop() async throws {
        final class HorizontalContainerVC: UIViewController {
            #if compiler(>=6.4)
                @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior { .disabled }
            #endif
        }
        final class HorizontalHostingVC<Content: View>: UIHostingController<Content> {
            #if compiler(>=6.4)
                @available(iOS 27.1, *) override var preferredVerticalBarBehavior: UIVerticalBarBehavior { .disabled }
            #endif
        }
        final class PushDriver: ObservableObject {
            @Published var path: [Int] = []
            @Published var forcesDarkToolbar = true
        }
        struct DestinationView: View {
            @ObservedObject var driver: PushDriver
            @ObservedObject var toolbarModel: PortraitFeedTopToolbarModel
            let interactionStore: VideoDetailInteractionRenderStore
            var body: some View {
                PlaybackDetailPageHost(
                    hidesSystemChrome: .constant(true),
                    allowsDuoVerticalBarWhileChromeHidden: false,
                    forcesDarkToolbarAppearance: driver.forcesDarkToolbar,
                    background: .black,
                    navigationBarBackgroundVisibility: .hidden,
                    hidesBackButton: true,
                    statusBarStyle: .lightContent
                ) {
                    Color.black
                        .ignoresSafeArea()
                        .modifier(PortraitFeedTopToolbarModifier(model: toolbarModel, interactionStore: interactionStore))
                }
                .toolbarBackground(.hidden, for: .bottomBar)
                .toolbarVisibility(toolbarModel.isBottomBarVisible ? .visible : .hidden, for: .bottomBar)
                .toolbarColorScheme(driver.forcesDarkToolbar ? .dark : nil, for: .bottomBar)
            }
        }
        struct LightDetailDestinationView: View {
            var body: some View {
                Color.white
                    .ignoresSafeArea()
                    .toolbar {
                        ToolbarItem(placement: .bottomBar) {
                            Button {} label: { Image(systemName: "chevron.backward") }
                        }
                    }
                    .toolbarVisibility(.visible, for: .bottomBar)
            }
        }
        struct InitialPortraitHost: View {
            @ObservedObject var driver: PushDriver
            let toolbarModel: PortraitFeedTopToolbarModel
            let interactionStore: VideoDetailInteractionRenderStore
            var body: some View {
                NavigationStack(path: $driver.path) {
                    Color.white
                        .ignoresSafeArea()
                        .navigationDestination(for: Int.self) { route in
                            if route == 1 {
                                DestinationView(
                                    driver: driver,
                                    toolbarModel: toolbarModel,
                                    interactionStore: interactionStore)
                            } else {
                                LightDetailDestinationView()
                            }
                        }
                }
                .environment(\.disablesDuoVerticalBar, true)
            }
        }
        func findNav(in vc: UIViewController) -> UINavigationController? {
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children {
                if let found = findNav(in: child) { return found }
            }
            return nil
        }

        let driver = PushDriver()
        let toolbarModel = PortraitFeedTopToolbarModel()
        let interactionStore = VideoDetailInteractionRenderStore()
        let container = HorizontalContainerVC()
        let host = HorizontalHostingVC(
            rootView: InitialPortraitHost(
                driver: driver, toolbarModel: toolbarModel, interactionStore: interactionStore))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 678))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = container
        window.makeKeyAndVisible()
        container.addChild(host)
        host.view.frame = CGRect(x: 0, y: 0, width: 440, height: 678)
        container.view.addSubview(host.view)
        host.didMove(toParent: container)
        defer {
            host.willMove(toParent: nil)
            host.view.removeFromSuperview()
            host.removeFromParent()
            window.isHidden = true
            window.rootViewController = nil
        }

        host.view.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(150))
        let nav = try XCTUnwrap(findNav(in: host))
        let toolbar = try XCTUnwrap(nav.toolbar)
        XCTAssertEqual(toolbar.traitCollection.userInterfaceStyle, .light, "Root Light Mode toolbar must start light")

        // Frame 0: Push portrait route BEFORE PortraitFeedTopToolbarModel mounts bottom bar items.
        // StatusBarStyleBridge must already lock shared UIToolbar override + traitCollection to .dark.
        driver.path = [1]
        try? await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(
            toolbar.overrideUserInterfaceStyle, .dark,
            "Entering portrait feed in Light Mode must lock shared UIToolbar to .dark immediately on initial push frame")
        XCTAssertEqual(toolbar.traitCollection.userInterfaceStyle, .dark)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .dark)

        // Frame 1: Real PortraitFeedTopToolbarModifier populates .bottomBar; toolbar stays locked dark.
        toolbarModel.update(
            isPortraitFeedActive: true, isSwipeFeedMode: true, isVisible: true, interactionCounts: nil)
        try? await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(toolbar.traitCollection.userInterfaceStyle, .dark)

        // Collapsing in-place to light video detail releases dark toolbar hold immediately.
        driver.forcesDarkToolbar = false
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .unspecified)

        // Re-entering portrait feed locks dark again, and popping back to Light Mode Home releases override cleanly.
        driver.forcesDarkToolbar = true
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(toolbar.traitCollection.userInterfaceStyle, .dark)

        driver.path = []
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(
            toolbar.overrideUserInterfaceStyle, .unspecified,
            "Popping portrait feed back to Light Mode root must release dark toolbar override")

        // Verify VideoDetailEdgeEffectContainerAppearance synchronously updates traitCollection on a window-attached
        // UIToolbar in Light Mode (no stale .light frame on hold, immediate .light restoration on release).
        let liveToolbar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 440, height: 48))
        window.addSubview(liveToolbar)
        defer { liveToolbar.removeFromSuperview() }
        liveToolbar.updateTraitsIfNeeded()
        XCTAssertEqual(liveToolbar.traitCollection.userInterfaceStyle, .light)

        let holder = NSObject()
        VideoDetailEdgeEffectContainerAppearance.shared.hold(liveToolbar, style: .dark, for: holder)
        XCTAssertEqual(liveToolbar.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(liveToolbar.traitCollection.userInterfaceStyle, .dark)

        VideoDetailEdgeEffectContainerAppearance.shared.release(liveToolbar, for: holder)
        XCTAssertEqual(liveToolbar.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(liveToolbar.traitCollection.userInterfaceStyle, .light)
    }

    @MainActor
    func testRootTabBarStaysLightUnderDarkVideoWindowAndPopReveal() async throws {
        final class TabDriver: ObservableObject {
            @Published var isDetailPresented = true
            @Published var tabBarScheme: ColorScheme = .light
        }
        struct TabHost: View {
            @ObservedObject var driver: TabDriver
            var body: some View {
                TabView {
                    Tab("首页", systemImage: "house") {
                        NavigationStack {
                            Color.white
                                .ignoresSafeArea()
                        }
                        .coordinatesRootTabBarTransitions(
                            isDetailPresented: driver.isDetailPresented,
                            hidesRootTabBar: false,
                            tabBarColorScheme: driver.tabBarScheme)
                    }
                    Tab("动态", systemImage: "sparkles") {
                        Color.white.ignoresSafeArea()
                    }
                }
            }
        }
        func findTabBarController(in vc: UIViewController) -> UITabBarController? {
            if let tab = vc as? UITabBarController { return tab }
            for child in vc.children {
                if let found = findTabBarController(in: child) { return found }
            }
            return nil
        }

        let driver = TabDriver()
        let host = UIHostingController(rootView: TabHost(driver: driver))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 956))
        // Simulate RootTabView forcing window dark while a video/portrait-feed page is active in Light Mode.
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        host.view.layoutIfNeeded()
        try? await Task.sleep(for: .milliseconds(250))
        let tabBarController = try XCTUnwrap(findTabBarController(in: host))
        let tabBar = tabBarController.tabBar
        XCTAssertEqual(
            tabBar.overrideUserInterfaceStyle, .light,
            "Root UITabBar must stay pinned to .light in Light Mode even while window is temporarily .dark for video playback")
        XCTAssertEqual(tabBar.traitCollection.userInterfaceStyle, .light)

        // Popping back from portrait feed to Home reveals TabBar while window may still be transitioning from dark;
        // TabBar must already resolve .light with zero black-to-white flash.
        driver.isDetailPresented = false
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(tabBar.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(tabBar.traitCollection.userInterfaceStyle, .light)

        // Switching user appearance to Dark Mode immediately updates TabBar to .dark.
        driver.tabBarScheme = .dark
        try? await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(tabBar.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(tabBar.traitCollection.userInterfaceStyle, .dark)
    }

    @MainActor
    func testPortraitNativeSwipeBackSettingDefaultsEnabledPersistsAndIsSearchable() {
        let suiteName = "PortraitNativeSwipeBackTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(store.portraitNativeSwipeBackEnabled, "竖屏原生右滑返回默认应处于开启状态")

        store.setPortraitNativeSwipeBackEnabled(false)
        XCTAssertFalse(store.portraitNativeSwipeBackEnabled)
        XCTAssertEqual(defaults.object(forKey: LibraryStore.portraitNativeSwipeBackEnabledKey) as? Bool, false)

        let reloadedOff = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(reloadedOff.portraitNativeSwipeBackEnabled)

        reloadedOff.setPortraitNativeSwipeBackEnabled(true)
        let reloadedOn = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(reloadedOn.portraitNativeSwipeBackEnabled)

        let matchesByTitle = MineSearchCatalog.search("竖屏原生右滑返回")
        XCTAssertTrue(matchesByTitle.contains { $0.route == .playbackSettings })
        let matchesByKeyword = MineSearchCatalog.search("屏蔽左右滑调进度")
        XCTAssertTrue(matchesByKeyword.contains { $0.route == .playbackSettings })
    }

    func testPortraitNativeSwipeBackPolicyMatrix() {
        // Horizontal surface seek matrix:
        // Only upright portrait stream / portrait playback disables horizontal surface seek when enabled.
        XCTAssertFalse(
            PlayerPortraitNativeSwipeBackPolicy.allowsHorizontalSurfaceSeek(
                isPortraitFeedActive: true, isLandscapeFullscreen: false, nativeSwipeBackEnabled: true))
        XCTAssertTrue(
            PlayerPortraitNativeSwipeBackPolicy.allowsHorizontalSurfaceSeek(
                isPortraitFeedActive: true, isLandscapeFullscreen: false, nativeSwipeBackEnabled: false))
        XCTAssertTrue(
            PlayerPortraitNativeSwipeBackPolicy.allowsHorizontalSurfaceSeek(
                isPortraitFeedActive: true, isLandscapeFullscreen: true, nativeSwipeBackEnabled: true))
        XCTAssertTrue(
            PlayerPortraitNativeSwipeBackPolicy.allowsHorizontalSurfaceSeek(
                isPortraitFeedActive: false, isLandscapeFullscreen: false, nativeSwipeBackEnabled: true))

        // Portrait system back gesture matrix:
        XCTAssertTrue(
            PlayerPortraitNativeSwipeBackPolicy.allowsPortraitSystemBackGesture(
                isEdgeBackGesture: true, isContentBackGesture: false, nativeSwipeBackEnabled: false))
        XCTAssertFalse(
            PlayerPortraitNativeSwipeBackPolicy.allowsPortraitSystemBackGesture(
                isEdgeBackGesture: false, isContentBackGesture: true, nativeSwipeBackEnabled: false))
        XCTAssertTrue(
            PlayerPortraitNativeSwipeBackPolicy.allowsPortraitSystemBackGesture(
                isEdgeBackGesture: false, isContentBackGesture: true, nativeSwipeBackEnabled: true))

        // Full-width content pop direction validation: right-swipe allowed, left/vertical rejected.
        XCTAssertTrue(
            PlayerPortraitNativeSwipeBackPolicy.shouldBeginPortraitSystemBackGesture(
                isEdgeBackGesture: false, isContentBackGesture: true, nativeSwipeBackEnabled: true,
                velocity: CGPoint(x: 340, y: 20), translation: CGPoint(x: 24, y: 2)))
        XCTAssertFalse(
            PlayerPortraitNativeSwipeBackPolicy.shouldBeginPortraitSystemBackGesture(
                isEdgeBackGesture: false, isContentBackGesture: true, nativeSwipeBackEnabled: true,
                velocity: CGPoint(x: -340, y: 20), translation: CGPoint(x: -24, y: 2)))
        XCTAssertFalse(
            PlayerPortraitNativeSwipeBackPolicy.shouldBeginPortraitSystemBackGesture(
                isEdgeBackGesture: false, isContentBackGesture: true, nativeSwipeBackEnabled: true,
                velocity: CGPoint(x: 20, y: -360), translation: CGPoint(x: 2, y: -28)))

        // Surface pan recognizer yields horizontal drags when horizontal seek is disabled, keeping vertical drags active.
        XCTAssertFalse(
            PlayerPortraitNativeSwipeBackPolicy.shouldBeginSurfacePan(
                velocity: CGPoint(x: 260, y: 15), translation: CGPoint(x: 20, y: 1), allowsHorizontalSeek: false))
        XCTAssertFalse(
            PlayerPortraitNativeSwipeBackPolicy.shouldBeginSurfacePan(
                velocity: CGPoint(x: -260, y: 15), translation: CGPoint(x: -20, y: 1), allowsHorizontalSeek: false))
        XCTAssertTrue(
            PlayerPortraitNativeSwipeBackPolicy.shouldBeginSurfacePan(
                velocity: CGPoint(x: 15, y: -260), translation: CGPoint(x: 1, y: -20), allowsHorizontalSeek: false))
        XCTAssertTrue(
            PlayerPortraitNativeSwipeBackPolicy.shouldBeginSurfacePan(
                velocity: CGPoint(x: 260, y: 15), translation: CGPoint(x: 20, y: 1), allowsHorizontalSeek: true))
    }

    @MainActor
    func testSurfaceGestureCoordinatorBlocksHorizontalSeekWhenPortraitNativeSwipeBackEnabled() {
        let clock = PlayerPlaybackClock()
        var seekStartCount = 0

        let disabledSeekOverlay = BiliPlayerUIKitSurfaceGestureOverlay(
            clock: clock, durationHint: 120, canSeek: true, allowsDoubleTapPlaybackToggle: true,
            onSingleTap: {}, onDoubleTap: {}, onBeginSpeedBoost: { false }, onUpdateSpeedBoost: { _, _ in },
            onEndSpeedBoost: { _ in },
            onHorizontalSeekStart: { _ in seekStartCount += 1 },
            onHorizontalSeekChanged: { _, _ in },
            onHorizontalSeekEnded: { _ in },
            onHorizontalSeekCancelled: {},
            onHorizontalSeekCancelPendingChanged: { _ in },
            threeZoneVerticalGestureEnabled: false, pinchFullscreenGestureEnabled: false, isFullscreenActive: true,
            onRequestFullscreen: nil, onExitFullscreen: nil,
            systemValueProvider: { _ in 0.5 },
            onVerticalAdjustmentBegan: { _, _ in }, onVerticalAdjustmentChanged: { _, _ in },
            onVerticalAdjustmentEnded: {},
            portraitFeedPaging: nil,
            allowsHorizontalSurfaceSeek: false,
            isPortraitFeedActive: true)

        let view = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = disabledSeekOverlay.makeCoordinator()
        coordinator.install(on: view)
        coordinator.debugRecordPanTouchBegan(at: CGPoint(x: 195, y: 420))

        XCTAssertFalse(
            coordinator.debugShouldBeginPan(
                fallbackLocation: CGPoint(x: 195, y: 420),
                velocity: CGPoint(x: 320, y: 12),
                translation: CGPoint(x: 24, y: 1),
                in: view),
            "开启竖屏原生右滑返回后，画面 panGesture 应拒绝横向滑动以让渡给系统右滑返回")
        XCTAssertTrue(
            coordinator.debugShouldBeginPan(
                fallbackLocation: CGPoint(x: 195, y: 420),
                velocity: CGPoint(x: 12, y: -320),
                translation: CGPoint(x: 1, y: -24),
                in: view),
            "开启竖屏原生右滑返回后，画面纵向滑动仍应正常生效")

        coordinator.debugSimulatePan(
            state: .began, location: CGPoint(x: 195, y: 420), translation: .zero, in: view)
        coordinator.debugSimulatePan(
            state: .changed, location: CGPoint(x: 275, y: 420), translation: CGPoint(x: 80, y: 0),
            velocity: CGPoint(x: 240, y: 0), in: view)
        coordinator.debugSimulatePan(
            state: .ended, location: CGPoint(x: 275, y: 420), translation: CGPoint(x: 80, y: 0), in: view)
        XCTAssertEqual(seekStartCount, 0, "屏蔽画面左右滑调进度后不应触发任何横向 seek")

        let enabledSeekOverlay = BiliPlayerUIKitSurfaceGestureOverlay(
            clock: clock, durationHint: 120, canSeek: true, allowsDoubleTapPlaybackToggle: true,
            onSingleTap: {}, onDoubleTap: {}, onBeginSpeedBoost: { false }, onUpdateSpeedBoost: { _, _ in },
            onEndSpeedBoost: { _ in },
            onHorizontalSeekStart: { _ in seekStartCount += 1 },
            onHorizontalSeekChanged: { _, _ in },
            onHorizontalSeekEnded: { _ in },
            onHorizontalSeekCancelled: {},
            onHorizontalSeekCancelPendingChanged: { _ in },
            threeZoneVerticalGestureEnabled: false, pinchFullscreenGestureEnabled: false, isFullscreenActive: true,
            onRequestFullscreen: nil, onExitFullscreen: nil,
            systemValueProvider: { _ in 0.5 },
            onVerticalAdjustmentBegan: { _, _ in }, onVerticalAdjustmentChanged: { _, _ in },
            onVerticalAdjustmentEnded: {},
            portraitFeedPaging: nil,
            allowsHorizontalSurfaceSeek: true,
            isPortraitFeedActive: true)
        coordinator.update(parent: enabledSeekOverlay, on: view)
        coordinator.debugSimulatePan(
            state: .began, location: CGPoint(x: 195, y: 420), translation: .zero, in: view)
        coordinator.debugSimulatePan(
            state: .changed, location: CGPoint(x: 275, y: 420), translation: CGPoint(x: 80, y: 0),
            velocity: CGPoint(x: 240, y: 0), in: view)
        coordinator.debugSimulatePan(
            state: .ended, location: CGPoint(x: 275, y: 420), translation: CGPoint(x: 80, y: 0), in: view)
        XCTAssertEqual(seekStartCount, 1, "关闭竖屏原生右滑返回后，画面左右滑调进度应恢复生效")
    }

    @MainActor
    func testPortraitRotationBridgeTogglesContentPopGestureWithSetting() throws {
        let dependencies = AppDependencies()
        let previousSetting = dependencies.libraryStore.portraitNativeSwipeBackEnabled
        dependencies.libraryStore.setPortraitNativeSwipeBackEnabled(true)
        defer { dependencies.libraryStore.setPortraitNativeSwipeBackEnabled(previousSetting) }

        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"BV1portraitPop","title":"竖屏原生右滑返回测试","dimension":{"width":1080,"height":1920}}"#.utf8))
        let session = PortraitFeedSession(startVideo: video, candidates: [video], source: nil, allowsVerticalPaging: true)
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        VideoDetailViewModelHolder.applyPortraitFeedIfNeeded(
            viewModel, portraitFeed: session, seedVideo: video, libraryStore: dependencies.libraryStore)
        XCTAssertTrue(viewModel.isPortraitFeedPresentationActive)

        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        runtimeSettings.bind(dependencies.libraryStore)
        var selectedTab: VideoDetailContentTab = .detail
        let tabBinding = Binding<VideoDetailContentTab>(get: { selectedTab }, set: { selectedTab = $0 })
        let bridge = VideoDetailRotationBridgeViewController(
            initialVideo: video, viewModel: viewModel, runtimeSettings: runtimeSettings, dependencies: dependencies,
            openVideoOwnerRoute: nil, selectedContentTab: tabBinding, onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onShowDanmakuSettings: {},
            onPresentPlayerMoreControls: { _, _ in }, onDismissPlayerMoreControls: {}, onReply: { _ in },
            onSystemChromeVisibilityChange: { _ in }, onNavigateBack: {})
        defer {
            bridge.prepareForDismantle()
            viewModel.stopPlaybackForNavigation()
        }
        let root = UIViewController()
        let navigationController = UINavigationController(rootViewController: root)
        navigationController.pushViewController(bridge, animated: false)
        bridge.loadViewIfNeeded()

        let edgePop = try XCTUnwrap(navigationController.interactivePopGestureRecognizer)
        let contentPop = try XCTUnwrap(navigationController.interactiveContentPopGestureRecognizer)

        // Default ON: both edge pop and full-width content pop are allowed in portrait feed.
        XCTAssertTrue(dependencies.libraryStore.portraitNativeSwipeBackEnabled)
        XCTAssertTrue(bridge.gestureRecognizerShouldBegin(edgePop))
        XCTAssertTrue(bridge.gestureRecognizerShouldBegin(contentPop))

        // Disabled: edge pop remains allowed while full-width content pop is rejected so horizontal seek can own it.
        dependencies.libraryStore.setPortraitNativeSwipeBackEnabled(false)
        XCTAssertTrue(bridge.gestureRecognizerShouldBegin(edgePop))
        XCTAssertFalse(bridge.gestureRecognizerShouldBegin(contentPop))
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
