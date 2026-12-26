import AVFoundation
import Combine
import CoreGraphics
import Foundation
import XCTest

@testable import bili

/// Issue #78 follow-up: the portrait player keeps loading videos from every entry, 播完自动切到下一条 and the
/// expandable title.
final class PortraitFeedContinuationTests: XCTestCase {
    // MARK: - Fixtures

    /// The session holds its host and paging presenter weakly, as the detail page does; the test keeps them alive.
    private var retainedFakes: [AnyObject] = []
    override func tearDown() {
        retainedFakes.removeAll()
        super.tearDown()
    }

    private func video(_ bvid: String, pgcEpisodeID: Int? = nil) -> VideoItem {
        VideoItem(
            bvid: bvid, aid: 1, title: "title-\(bvid)", pic: nil, desc: nil, duration: 60, pubdate: nil, owner: nil,
            stat: nil, cid: 7, pages: nil, dimension: nil, pgcEpisodeID: pgcEpisodeID)
    }
    private func videos(_ ids: [String]) -> [VideoItem] { ids.map { video($0) } }

    @MainActor private func makeSession(
        start: String, candidates: [String], source: (any PortraitFeedSource)? = nil,
        providers: [any PortraitFeedPageProvider]
    ) -> (PortraitFeedSession, FakeSessionHost, FakePagingPresenter) {
        let session = PortraitFeedSession(
            startVideo: video(start), candidates: videos(candidates), source: source, providers: providers)
        let host = FakeSessionHost()
        let presenter = FakePagingPresenter()
        session.host = host
        session.pagingPresenter = presenter
        retainedFakes += [host, presenter]
        return (session, host, presenter)
    }
    @MainActor private func waitUntil(
        _ condition: @MainActor () -> Bool, file: StaticString = #filePath, line: UInt = #line
    ) async {
        for _ in 0..<2_000 {
            if condition() { return }
            await Task.yield()
        }
        XCTFail("condition not met", file: file, line: line)
    }
    @MainActor private func waitForLoad(_ session: PortraitFeedSession) async {
        await waitUntil { !session.isLoadingMore }
    }
    /// Swipes up `limit` times, waiting for each load the swipe starts.
    @MainActor private func swipeForward(_ session: PortraitFeedSession, pages limit: Int) async {
        for _ in 0..<limit {
            await waitForLoad(session)
            guard session.neighbor(.next) != nil else { return }
            session.page(.next)
        }
        await waitForLoad(session)
    }

    // MARK: - Detail page entry

    @MainActor func testDetailPageWithSixRelatedKeepsLoadingRelatedThenRecommendations() async {
        let related = ScriptedPortraitFeedProvider(responses: [
            .videos(["R1", "R2", "R3", "R4", "R5", "R6", "R7", "R8", "R9"]), .exhausted,
        ])
        let recommend = ScriptedPortraitFeedProvider(responses: [
            .videos(["F1", "F2", "F3", "F4"]), .videos(["F5", "F6", "F7", "F8"]), .videos(["F9", "F10", "F11"]),
            .videos(["F12", "F13", "F14"]),
        ])
        let (session, host, _) = makeSession(
            start: "D", candidates: ["R1", "R2", "R3", "R4", "R5", "R6"], providers: [related, recommend])
        XCTAssertEqual(session.items.map(\.bvid), ["D", "R1", "R2", "R3", "R4", "R5", "R6"])
        await swipeForward(session, pages: 21)
        XCTAssertEqual(session.currentVideo?.bvid, "F12")
        XCTAssertEqual(
            Array(session.items.map(\.bvid).prefix(11)),
            ["D", "R1", "R2", "R3", "R4", "R5", "R6", "R7", "R8", "R9", "F1"])
        XCTAssertEqual(Set(session.items.map(\.bvid)).count, session.items.count, "BV ids repeat")
        XCTAssertEqual(related.requestCount, 2)
        XCTAssertGreaterThanOrEqual(recommend.requestCount, 4)
        XCTAssertFalse(host.notices.contains("已经是最后一个视频了"))
        // The way back still works: every video stays in the list.
        session.page(.previous)
        XCTAssertEqual(session.currentVideo?.bvid, "F11")
    }
    @MainActor func testRelatedFailureGivesWayToRecommendations() async {
        let related = ScriptedPortraitFeedProvider(responses: [.failure])
        let recommend = ScriptedPortraitFeedProvider(responses: [.videos(["F1", "F2"]), .videos(["F3", "F4", "F5"])])
        let (session, _, _) = makeSession(start: "D", candidates: [], providers: [related, recommend])
        session.loadMoreIfNeeded()
        await waitForLoad(session)
        // The first load fills in after the failed related list; a second keeps three videos ahead.
        XCTAssertEqual(session.items.map(\.bvid), ["D", "F1", "F2", "F3", "F4", "F5"])
        XCTAssertNil(session.loadMoreErrorMessage)
        XCTAssertEqual(related.requestCount, 1)
        XCTAssertEqual(recommend.requestCount, 2)
    }
    @MainActor func testRelatedListIsOfferedAgainAfterAnAbandonedLoad() async throws {
        let anchor = "BVportraitRelated\(UUID().uuidString.prefix(8))"
        await VideoPreloadCenter.shared.storeRelatedVideos(videos(["RA", "RB", "RC"]), for: anchor)
        let suite = "PortraitFeedContinuationTests.related.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let provider = PortraitFeedRelatedProvider(
            anchorBVID: anchor, api: AppDependencies().api, libraryStore: LibraryStore(userDefaults: defaults))
        // Collapsing to the detail page abandons the load that was asking for the related list.
        let abandoned = Task { @MainActor in try await provider.nextPortraitFeedPage(excluding: []) }
        abandoned.cancel()
        switch await abandoned.result {
        case .success(let page): XCTFail("an abandoned load must not use up the related list: \(page)")
        case .failure(let error): XCTAssertTrue(error is CancellationError, "\(error)")
        }
        // Coming back to the portrait player still continues with the whole related list, then hands over.
        let page = try await provider.nextPortraitFeedPage(excluding: [])
        guard case .videos(let related) = page else { return XCTFail("expected the related list, got \(page)") }
        XCTAssertEqual(related.map(\.bvid), ["RA", "RB", "RC"])
        let after = try await provider.nextPortraitFeedPage(excluding: [])
        XCTAssertEqual(after, .exhausted)
    }

    // MARK: - Home entry

    @MainActor func testHomeEntryContinuesWithItsOwnStreamAcrossManyPagesWithoutPagingHome() async {
        let home = FakeHomeSource(videos: videos(["H1", "H2", "H3", "H4"]))
        let recommend = ScriptedPortraitFeedProvider(
            responses: (1...6).map { page in .videos((1...3).map { "P\(page)-\($0)" }) })
        let (session, _, _) = makeSession(
            start: "H2", candidates: ["H1", "H2", "H3", "H4"], source: home, providers: [recommend])
        await swipeForward(session, pages: 14)
        XCTAssertGreaterThanOrEqual(recommend.requestCount, 5)
        XCTAssertEqual(Array(session.items.map(\.bvid).prefix(5)), ["H1", "H2", "H3", "H4", "P1-1"])
        XCTAssertEqual(session.currentVideo?.bvid, "P4-3")
        XCTAssertEqual(Set(session.items.map(\.bvid)).count, session.items.count, "BV ids repeat")
        // The home feed's list is only read, never paged or reordered.
        XCTAssertEqual(home.portraitFeedVideos.map(\.bvid), ["H1", "H2", "H3", "H4"])
        // Every request excluded the videos already in the portrait list.
        XCTAssertTrue(recommend.excludedSnapshots.last?.isSuperset(of: ["H1", "H2", "P1-1"]) == true)
    }

    // MARK: - Empty, repeated and failed pages

    @MainActor func testRepeatedAndEmptyPagesAreRetriedWithinABoundThenWaitForASwipe() async {
        let recommend = ScriptedPortraitFeedProvider(responses: Array(repeating: .videos(["A", "B"]), count: 20))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let (session, host, _) = makeSession(start: "A", candidates: ["B"], providers: [recommend])
        session.clock = { now }
        session.loadMoreIfNeeded()
        await waitForLoad(session)
        XCTAssertEqual(recommend.requestCount, PortraitFeedLoadPolicy.maximumRequestsPerLoad)
        XCTAssertEqual(session.items.map(\.bvid), ["A", "B"])
        for _ in 0..<5 {
            session.loadMoreIfNeeded()
            await waitForLoad(session)
        }
        let automaticLimit =
            PortraitFeedLoadPolicy.maximumRequestsPerLoad * PortraitFeedLoadPolicy.maximumAutomaticEmptyLoads
        XCTAssertEqual(recommend.requestCount, automaticLimit, "automatic loading must stop after empty loads")
        session.page(.next)
        XCTAssertEqual(session.currentVideo?.bvid, "B")
        await waitForLoad(session)
        XCTAssertEqual(recommend.requestCount, automaticLimit, "paging alone does not restart empty loading")
        // A swipe past the end asks again, at most once a second.
        session.page(.next)
        await waitForLoad(session)
        XCTAssertEqual(recommend.requestCount, automaticLimit + PortraitFeedLoadPolicy.maximumRequestsPerLoad)
        session.page(.next)
        await waitForLoad(session)
        XCTAssertEqual(recommend.requestCount, automaticLimit + PortraitFeedLoadPolicy.maximumRequestsPerLoad)
        XCTAssertTrue(host.notices.contains("暂时没有更多推荐，稍后上滑重试"))
        XCTAssertEqual(session.currentVideo?.bvid, "B")
    }
    @MainActor func testWatchedAndBangumiVideosAreLeftOutAndAPageOfThemAsksForTheNext() async {
        let recommend = ScriptedPortraitFeedProvider(responses: [
            .videos(["W1", "W2"]), .videos(["W1", "N1", "N1", "PGC", "N2"]), .videos(["N3", "W2", "N4"]),
        ])
        recommend.pgcIDs = ["PGC"]
        let (session, host, _) = makeSession(start: "A", candidates: [], providers: [recommend])
        host.watched = ["W1", "W2"]
        session.loadMoreIfNeeded()
        await waitForLoad(session)
        XCTAssertEqual(session.items.map(\.bvid), ["A", "N1", "N2", "N3", "N4"])
        XCTAssertEqual(recommend.requestCount, 3)
    }
    @MainActor func testNetworkFailureKeepsTheCurrentVideoAndRetriesOnSwipe() async {
        let recommend = ScriptedPortraitFeedProvider(responses: [.failure, .failure, .videos(["N1", "N2"])])
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let (session, host, _) = makeSession(start: "A", candidates: [], providers: [recommend])
        session.clock = { now }
        session.loadMoreIfNeeded()
        await waitForLoad(session)
        XCTAssertEqual(session.items.map(\.bvid), ["A"])
        XCTAssertEqual(session.currentVideo?.bvid, "A")
        XCTAssertNotNil(session.loadMoreErrorMessage)
        XCTAssertEqual(host.notices.last, "加载失败，上滑重试")
        XCTAssertEqual(recommend.requestCount, 1, "a failed request is not repeated in a loop")
        // Automatic loading backs off after a failure.
        session.loadMoreIfNeeded()
        XCTAssertFalse(session.isLoadingMore)
        // A swipe past the end retries at once and says so.
        session.page(.next)
        XCTAssertEqual(host.notices.last, "正在重试加载推荐")
        await waitForLoad(session)
        XCTAssertEqual(recommend.requestCount, 2)
        now += PortraitFeedLoadPolicy.manualRetryInterval + 0.1
        session.page(.next)
        await waitForLoad(session)
        XCTAssertEqual(session.items.map(\.bvid), ["A", "N1", "N2"])
        XCTAssertNil(session.loadMoreErrorMessage)
        XCTAssertEqual(session.currentVideo?.bvid, "A")
        session.page(.next)
        XCTAssertEqual(session.currentVideo?.bvid, "N1")
        await waitForLoad(session)
    }
    @MainActor func testARequestCancelledElsewhereIsAFailureNotASilentStop() async {
        let recommend = ScriptedPortraitFeedProvider(responses: [.cancelledElsewhere, .videos(["N1"])])
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let (session, host, _) = makeSession(start: "A", candidates: [], providers: [recommend])
        session.clock = { now }
        session.advanceAfterPlaybackEnded(bvid: "A")
        await waitForLoad(session)
        // The load itself was not abandoned: the user waiting at the end hears about it and can swipe to retry.
        XCTAssertNotNil(session.loadMoreErrorMessage)
        XCTAssertEqual(host.notices.last, "加载失败，上滑重试")
        XCTAssertNil(session.pendingAutoAdvanceBVID)
        XCTAssertEqual(session.currentVideo?.bvid, "A")
        now += PortraitFeedLoadPolicy.manualRetryInterval + 0.1
        session.page(.next)
        await waitForLoad(session)
        XCTAssertEqual(session.items.map(\.bvid), ["A", "N1"])
        XCTAssertEqual(session.currentVideo?.bvid, "A")
    }
    @MainActor func testOnlyOneLoadRunsAtATime() async {
        let recommend = ScriptedPortraitFeedProvider(responses: [.videos(["N1"]), .videos(["N2"])])
        recommend.holdsResponses = true
        let (session, _, _) = makeSession(start: "A", candidates: [], providers: [recommend])
        for _ in 0..<10 { session.loadMoreIfNeeded() }
        session.loadMoreIfNeeded(force: true)
        await waitUntil { recommend.requestCount == 1 }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(recommend.requestCount, 1)
        XCTAssertTrue(session.isLoadingMore)
        recommend.release()
        // Still within three videos of the end: one more load follows, never two at once.
        await waitUntil { recommend.requestCount == 2 }
        XCTAssertTrue(session.isLoadingMore)
        recommend.holdsResponses = false
        recommend.release()
        await waitForLoad(session)
        XCTAssertEqual(session.items.map(\.bvid), ["A", "N1", "N2"])
    }
    @MainActor func testLeavingThePortraitPlayerDropsALateLoad() async {
        let recommend = ScriptedPortraitFeedProvider(responses: [.videos(["N1"])])
        recommend.holdsResponses = true
        let (session, _, _) = makeSession(start: "A", candidates: [], providers: [recommend])
        session.loadMoreIfNeeded()
        await waitUntil { recommend.requestCount == 1 }
        session.endPresentation()
        recommend.release()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(session.items.map(\.bvid), ["A"])
        XCTAssertFalse(session.isLoadingMore)
    }

    // MARK: - Fast swipes

    @MainActor func testFastSwipesNeverSkipOrDoubleSwitch() async {
        let (session, host, presenter) = makeSession(
            start: "A", candidates: ["B", "C", "D", "E", "F"],
            providers: [ScriptedPortraitFeedProvider(responses: [])])
        presenter.completesImmediately = false
        session.page(.next)
        session.page(.next)
        session.page(.previous)
        XCTAssertFalse(session.beginPagingGesture(), "a swipe cannot start while a page animates")
        presenter.finishPending()
        XCTAssertEqual(session.currentVideo?.bvid, "B")
        XCTAssertEqual(host.switched.map(\.bvid), ["B"])
        presenter.completesImmediately = true
        for _ in 0..<3 { session.page(.next) }
        session.page(.previous)
        XCTAssertEqual(session.currentVideo?.bvid, "D")
        XCTAssertEqual(host.switched.map(\.bvid), ["B", "C", "D", "E", "D"])
        XCTAssertEqual(session.neighbor(.previous)?.bvid, "C")
        XCTAssertEqual(session.neighbor(.next)?.bvid, "E")
        await waitForLoad(session)
    }

    // MARK: - 播完自动切到下一条

    @MainActor func testAutoAdvanceSettingDefaultsOffAndPersists() throws {
        let suite = "PortraitFeedContinuationTests.autoAdvance.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.portraitFeedAutoAdvanceEnabled)
        store.setPortraitFeedAutoAdvanceEnabled(true)
        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(restored.portraitFeedAutoAdvanceEnabled)
        XCTAssertTrue(restored.portraitFeedControlsPinned)
        XCTAssertTrue(restored.showsVideoDetailActionCounts)
        let archive = SettingsBackupService.exportArchive(from: defaults)
        XCTAssertEqual(archive.entries["cc.bili.videoDetail.portraitFeedAutoAdvanceEnabled.v1"], .bool(true))
        restored.setPortraitFeedAutoAdvanceEnabled(false)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).portraitFeedAutoAdvanceEnabled)
    }
    func testAutoAdvanceOnlyReplacesTheOrderForANaturalEndInThePortraitPlayer() {
        func decide(
            enabled: Bool = true, active: Bool = true, foreground: Bool = true, upright: Bool = true,
            seeking: Bool = false, sinceSeek: TimeInterval? = nil
        ) -> PortraitFeedAutoAdvancePolicy.Decision {
            PortraitFeedAutoAdvancePolicy.decision(
                isEnabled: enabled, isPresentationActive: active, isApplicationActive: foreground,
                isPortraitPlayerOnScreen: upright, isUserSeeking: seeking, secondsSinceUserSeek: sinceSeek)
        }
        XCTAssertEqual(decide(), .advance)
        XCTAssertEqual(decide(sinceSeek: 120), .advance)
        // Off, or out of the portrait player: the user's playback order (loop, pause, autoplay) applies.
        XCTAssertEqual(decide(enabled: false), .keepPlaybackOrder)
        XCTAssertEqual(decide(active: false), .keepPlaybackOrder)
        XCTAssertEqual(decide(upright: false), .keepPlaybackOrder)
        XCTAssertEqual(decide(enabled: false, foreground: false), .keepPlaybackOrder)
        // In the background or right after dragging to the end, nothing switches.
        XCTAssertEqual(decide(foreground: false), .stayAtEnd)
        XCTAssertEqual(decide(seeking: true), .stayAtEnd)
        XCTAssertEqual(decide(sinceSeek: 0.4), .stayAtEnd)
    }
    @MainActor func testAutoAdvancePagesToTheNextVideoAndStartsIt() async {
        let (session, host, _) = makeSession(
            start: "A", candidates: ["B", "C", "D", "E"], providers: [ScriptedPortraitFeedProvider(responses: [])])
        session.advanceAfterPlaybackEnded(bvid: "A")
        XCTAssertEqual(session.currentVideo?.bvid, "B")
        XCTAssertEqual(host.switched.last?.bvid, "B")
        XCTAssertEqual(host.switched.last?.startsPlayback, true)
        // A stale end of a video no longer on screen does nothing.
        session.advanceAfterPlaybackEnded(bvid: "A")
        XCTAssertEqual(session.currentVideo?.bvid, "B")
        // A manual swipe afterwards follows the regular autoplay setting.
        session.page(.next)
        XCTAssertEqual(host.switched.last?.bvid, "C")
        XCTAssertEqual(host.switched.last?.startsPlayback, false)
        await waitForLoad(session)
    }
    @MainActor func testAutoAdvanceWaitsForTheNextPageThenContinues() async {
        let recommend = ScriptedPortraitFeedProvider(responses: [.videos(["N1", "N2"])])
        recommend.holdsResponses = true
        let (session, host, _) = makeSession(start: "A", candidates: [], providers: [recommend])
        session.advanceAfterPlaybackEnded(bvid: "A")
        XCTAssertEqual(session.pendingAutoAdvanceBVID, "A")
        XCTAssertEqual(host.notices.last, "正在加载下一个视频")
        await waitUntil { recommend.requestCount == 1 }
        recommend.release()
        await waitUntil { session.currentVideo?.bvid == "N1" }
        XCTAssertEqual(host.switched.map(\.bvid), ["N1"])
        XCTAssertEqual(host.switched.last?.startsPlayback, true)
        XCTAssertNil(session.pendingAutoAdvanceBVID)
        recommend.holdsResponses = false
        recommend.release()
        await waitForLoad(session)
        XCTAssertEqual(session.currentVideo?.bvid, "N1")
    }
    @MainActor func testWaitingAutoAdvanceIsCancelledByLeavingSwipingOrReplaying() async {
        // Leaving the portrait player while the next page loads.
        do {
            let provider = ScriptedPortraitFeedProvider(responses: [.videos(["N1"])])
            provider.holdsResponses = true
            let (session, host, _) = makeSession(start: "A", candidates: [], providers: [provider])
            session.advanceAfterPlaybackEnded(bvid: "A")
            await waitUntil { provider.requestCount == 1 }
            session.endPresentation()
            provider.release()
            for _ in 0..<50 { await Task.yield() }
            XCTAssertTrue(host.switched.isEmpty)
            XCTAssertEqual(session.currentVideo?.bvid, "A")
            XCTAssertNil(session.pendingAutoAdvanceBVID)
        }
        // Swiping back by hand while the next page loads.
        do {
            let provider = ScriptedPortraitFeedProvider(responses: [.videos(["N1"])])
            provider.holdsResponses = true
            let (session, host, _) = makeSession(start: "A", candidates: ["Z", "A"], providers: [provider])
            XCTAssertEqual(session.currentVideo?.bvid, "A")
            session.advanceAfterPlaybackEnded(bvid: "A")
            await waitUntil { provider.requestCount == 1 }
            session.page(.previous)
            XCTAssertEqual(session.currentVideo?.bvid, "Z")
            XCTAssertNil(session.pendingAutoAdvanceBVID)
            provider.holdsResponses = false
            provider.release()
            await waitForLoad(session)
            XCTAssertEqual(session.currentVideo?.bvid, "Z")
            XCTAssertEqual(host.switched.map(\.bvid), ["Z"])
            XCTAssertEqual(host.switched.last?.startsPlayback, false)
        }
        // Replaying (or turning the setting off) before the page arrives.
        do {
            let provider = ScriptedPortraitFeedProvider(responses: [.videos(["N1"])])
            provider.holdsResponses = true
            let (session, host, _) = makeSession(start: "A", candidates: [], providers: [provider])
            host.canFinishAutoAdvance = false
            session.advanceAfterPlaybackEnded(bvid: "A")
            await waitUntil { provider.requestCount == 1 }
            provider.holdsResponses = false
            provider.release()
            await waitForLoad(session)
            XCTAssertEqual(session.items.map(\.bvid), ["A", "N1"])
            XCTAssertEqual(session.currentVideo?.bvid, "A")
            XCTAssertTrue(host.switched.isEmpty)
            XCTAssertNil(session.pendingAutoAdvanceBVID)
        }
        // A failed page ends the wait with a notice and keeps the current video.
        do {
            let provider = ScriptedPortraitFeedProvider(responses: [.failure])
            let (session, host, _) = makeSession(start: "A", candidates: [], providers: [provider])
            session.advanceAfterPlaybackEnded(bvid: "A")
            await waitForLoad(session)
            XCTAssertNil(session.pendingAutoAdvanceBVID)
            XCTAssertEqual(host.notices.last, "加载失败，上滑重试")
            XCTAssertEqual(session.currentVideo?.bvid, "A")
            XCTAssertTrue(host.switched.isEmpty)
        }
    }
    @MainActor func testAutoAdvanceDoesNothingDuringASwipe() {
        let (session, host, _) = makeSession(
            start: "A", candidates: ["B"], providers: [ScriptedPortraitFeedProvider(responses: [])])
        XCTAssertTrue(session.beginPagingGesture())
        session.advanceAfterPlaybackEnded(bvid: "A")
        XCTAssertTrue(host.switched.isEmpty)
        session.endPagingGesture(translationY: 0, velocityY: 0, cancelled: true)
        XCTAssertEqual(session.currentVideo?.bvid, "A")
        XCTAssertTrue(host.switched.isEmpty)
    }

    // MARK: - Separate recommendation cursor

    @MainActor func testPortraitRecommendCursorNeverMovesTheHomeCursor() async {
        let api = AppDependencies().api
        await api.resetHomeRecommendState()
        await api.setHomeRecommendAppFeedIndex(42)
        await api.setHomeRecommendAppFeedIndex(nil, scope: .portraitFeed)
        let homeIndex = await api.homeRecommendAppFeedIndex(defaulting: 1)
        XCTAssertEqual(homeIndex, 42, "starting the portrait stream must not reset the home cursor")
        await api.setHomeRecommendAppFeedIndex(900, scope: .portraitFeed)
        let homeAfter = await api.homeRecommendAppFeedIndex(defaulting: 1)
        let portrait = await api.homeRecommendAppFeedIndex(defaulting: 1, scope: .portraitFeed)
        XCTAssertEqual(homeAfter, 42)
        XCTAssertEqual(portrait, 900)
        await api.resetHomeRecommendState()
        let homeCleared = await api.homeRecommendAppFeedIndex(defaulting: 3)
        let portraitCleared = await api.homeRecommendAppFeedIndex(defaulting: 4, scope: .portraitFeed)
        XCTAssertEqual(homeCleared, 3)
        XCTAssertEqual(portraitCleared, 4)
    }
    @MainActor func testDefaultProvidersFollowTheEntry() {
        let dependencies = AppDependencies()
        let detail = PortraitFeedSession.defaultProviders(
            startBVID: "D", opensFromSourceList: false, api: dependencies.api, libraryStore: dependencies.libraryStore)
        XCTAssertEqual(detail.count, 2)
        XCTAssertTrue(detail.first is PortraitFeedRelatedProvider)
        XCTAssertTrue(detail.last is PortraitFeedRecommendProvider)
        let home = PortraitFeedSession.defaultProviders(
            startBVID: "H", opensFromSourceList: true, api: dependencies.api, libraryStore: dependencies.libraryStore)
        XCTAssertEqual(home.count, 1)
        XCTAssertTrue(home.first is PortraitFeedRecommendProvider)
        let story = PortraitFeedSession.defaultProviders(
            startBVID: "S", opensFromSourceList: false, streamKind: .story(initialDisplayID: 2, seedAID: nil),
            api: dependencies.api, libraryStore: dependencies.libraryStore)
        XCTAssertEqual(story.count, 1)
        XCTAssertTrue(story.first is PortraitFeedStoryProvider)
    }

    func testStoryFeedDataDecodesOrganicVerticalVideoAndFiltersAdsAndNonVideoItems() throws {
        let json = """
        {
          "items": [
            {
              "bvid": "BV16KCLziEEq",
              "param": "117760420028087",
              "goto": "vertical_av",
              "card_goto": "vertical_av",
              "title": "竖屏有机视频",
              "cover": "http://i0.hdslb.com/bfs/archive/organic.jpg",
              "desc": "视频简介内容",
              "duration": 42,
              "pubdate": 1765600000,
              "display_id": 1,
              "dimension": {"width": 1080, "height": 1920, "rotate": 0},
              "player_args": {"aid": 117760420028087, "cid": 44327767658, "type": "av"},
              "owner": {"mid": 1543008588, "name": "测试UP主", "face": "http://i0.hdslb.com/bfs/face/up.jpg"},
              "stat": {"aid": 117760420028087, "view": 1588508, "danmaku": 600, "reply": 3671, "favorite": 18307, "coin": 11728, "like": 92413}
            },
            {
              "bvid": "BV1cfCdzpE6H",
              "param": "999999",
              "goto": "vertical_ad_av",
              "card_goto": "vertical_ad_av",
              "title": "商业推广视频",
              "player_args": {"aid": 999999, "cid": 888888, "type": "av"}
            },
            {
              "bvid": "BV1adinfo0001",
              "param": "777777",
              "goto": "vertical_av",
              "card_goto": "vertical_av",
              "title": "携带广告信息的条目",
              "ad_info": {"creative_id": 12345},
              "player_args": {"aid": 777777, "cid": 666666, "type": "av"}
            },
            {
              "bvid": "BV1live000001",
              "goto": "vertical_live",
              "card_goto": "vertical_live",
              "title": "竖屏直播推广",
              "player_args": {"aid": 555555, "cid": 444444, "type": "live"}
            }
          ]
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(StoryFeedData.self, from: json)
        let items = decoded.items ?? []
        XCTAssertEqual(items.count, 4)
        let videos = items.compactMap { $0.asVideoItem() }
        XCTAssertEqual(videos.count, 1)
        let first = try XCTUnwrap(videos.first)
        XCTAssertEqual(first.bvid, "BV16KCLziEEq")
        XCTAssertEqual(first.aid, 117760420028087)
        XCTAssertEqual(first.cid, 44327767658)
        XCTAssertEqual(first.title, "竖屏有机视频")
        XCTAssertEqual(first.pic, "https://i0.hdslb.com/bfs/archive/organic.jpg")
        XCTAssertEqual(first.desc, "视频简介内容")
        XCTAssertEqual(first.duration, 42)
        XCTAssertEqual(first.pubdate, 1765600000)
        XCTAssertEqual(first.dimension?.width, 1080)
        XCTAssertEqual(first.dimension?.height, 1920)
        XCTAssertEqual(first.owner?.mid, 1543008588)
        XCTAssertEqual(first.owner?.name, "测试UP主")
        XCTAssertEqual(first.stat?.like, 92413)
        XCTAssertEqual(first.stat?.coin, 11728)
        XCTAssertEqual(first.stat?.favorite, 18307)
        XCTAssertEqual(first.stat?.reply, 3671)
        XCTAssertEqual(first.stat?.view, 1588508)
        XCTAssertEqual(first.stat?.danmaku, 600)
    }

    @MainActor func testStoryProviderAdvancesDisplayIDFiltersBlockedUploadersAndFallsBackOnError() async throws {
        let suiteName = "PortraitFeedStoryProviderTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        libraryStore.blockHomeRecommendationUP(mid: 202, name: "BlockedUP")

        let fallback = ScriptedPortraitFeedProvider(responses: [.videos(["BV_FALLBACK_1"])])
        var recordedDisplayIDs: [Int] = []
        var shouldFail = false
        let provider = PortraitFeedStoryProvider(
            libraryStore: libraryStore,
            initialDisplayID: 2,
            seedAID: nil,
            fallbackProvider: fallback,
            fetchPage: { displayID, _ in
                recordedDisplayIDs.append(displayID)
                if shouldFail { throw URLError(.timedOut) }
                return [
                    VideoItem(
                        bvid: "BV_BLOCKED", aid: 1, title: "blocked", pic: nil, desc: nil, duration: 20,
                        pubdate: nil, owner: VideoOwner(mid: 202, name: "BlockedUP", face: nil),
                        stat: nil, cid: 1, pages: nil, dimension: nil),
                    VideoItem(
                        bvid: "BV_STORY_2", aid: 2, title: "organic", pic: nil, desc: nil, duration: 20,
                        pubdate: nil, owner: VideoOwner(mid: 303, name: "GoodUP", face: nil),
                        stat: nil, cid: 2, pages: nil, dimension: nil),
                ]
            })

        let page1 = try await provider.nextPortraitFeedPage(excluding: [])
        XCTAssertEqual(recordedDisplayIDs, [2])
        XCTAssertEqual(provider.nextDisplayID, 3)
        if case .videos(let videos) = page1 {
            XCTAssertEqual(videos.map(\.bvid), ["BV_STORY_2"])
        } else {
            XCTFail("Expected .videos")
        }

        shouldFail = true
        let page2 = try await provider.nextPortraitFeedPage(excluding: ["BV_STORY_2"])
        XCTAssertEqual(recordedDisplayIDs, [2, 3])
        XCTAssertEqual(provider.nextDisplayID, 3, "Failed Story fetch must not advance display_id")
        XCTAssertEqual(fallback.requestCount, 1)
        if case .videos(let fallbackVideos) = page2 {
            XCTAssertEqual(fallbackVideos.map(\.bvid), ["BV_FALLBACK_1"])
        } else {
            XCTFail("Expected fallback .videos")
        }
    }
    func testFreshItemsDropRepeatsWatchedAndBangumi() {
        let page = [video("A"), video("N1"), video("N1"), video("W"), video("EP", pgcEpisodeID: 3), video("N2")]
        XCTAssertEqual(
            PortraitFeedPagingPolicy.freshItems(page, knownBVIDs: ["A"], watchedBVIDs: ["W"]).map(\.bvid),
            ["N1", "N2"])
        XCTAssertTrue(PortraitFeedPagingPolicy.freshItems([], knownBVIDs: [], watchedBVIDs: []).isEmpty)
    }

    // MARK: - Long title

    func testOnlyALongTitleExpandsAndItCollapsesOnTheNextVideo() {
        var expansion = PortraitFeedTitleExpansion()
        expansion.sync(videoIdentity: "A")
        expansion.updateMeasurement(fullHeight: 44, collapsedHeight: 44)
        XCTAssertFalse(expansion.isInteractive, "a title that fits leaves every touch to the player")
        let shortToggle = expansion.toggle()
        XCTAssertFalse(shortToggle)
        XCTAssertFalse(expansion.isExpanded)
        expansion.updateMeasurement(fullHeight: 110, collapsedHeight: 44)
        XCTAssertTrue(expansion.isInteractive)
        let expand = expansion.toggle()
        XCTAssertTrue(expand)
        XCTAssertTrue(expansion.isExpanded)
        let collapse = expansion.toggle()
        XCTAssertTrue(collapse)
        XCTAssertFalse(expansion.isExpanded)
        expansion.toggle()
        let sameVideo = expansion.sync(videoIdentity: "A")
        XCTAssertFalse(sameVideo, "the same video keeps its state")
        XCTAssertTrue(expansion.isExpanded)
        let nextVideo = expansion.sync(videoIdentity: "B")
        XCTAssertTrue(nextVideo)
        XCTAssertFalse(expansion.isExpanded)
        XCTAssertFalse(expansion.isTruncated)
        let collapsedVideo = expansion.sync(videoIdentity: "C")
        XCTAssertFalse(collapsedVideo)
    }
    func testTitleTruncationIgnoresRoundingAndMissingMeasurements() {
        XCTAssertFalse(PortraitFeedTitleExpansion.isTruncated(fullHeight: 44.6, collapsedHeight: 44))
        XCTAssertFalse(PortraitFeedTitleExpansion.isTruncated(fullHeight: 66, collapsedHeight: 0))
        XCTAssertFalse(PortraitFeedTitleExpansion.isTruncated(fullHeight: .infinity, collapsedHeight: 44))
        XCTAssertTrue(PortraitFeedTitleExpansion.isTruncated(fullHeight: 66, collapsedHeight: 44))
    }
    func testExpandedTitleHeightFitsEveryIPhone() {
        for height in [568.0, 667, 736, 812, 844, 852, 874, 932, 956] as [CGFloat] {
            let maximum = PortraitFeedTitleExpansion.maximumExpandedHeight(containerHeight: height)
            XCTAssertGreaterThanOrEqual(maximum, 120, "height \(height)")
            XCTAssertLessThanOrEqual(maximum, 260, "height \(height)")
            // Room stays for the uploader row, the progress bar and the bottom controls below the column.
            XCTAssertLessThanOrEqual(maximum, height * 0.28, "height \(height)")
        }
        XCTAssertEqual(PortraitFeedTitleExpansion.maximumExpandedHeight(containerHeight: 0), 120)
    }
    @MainActor func testReadingAnExpandedTitleHoldsTheControls() async throws {
        let model = PlayerPlaybackControlsVisibilityModel()
        model.setMode(.tapToReveal)
        model.toggle(showsPlaybackControls: true, isLayoutTransitioning: false)
        XCTAssertTrue(model.isVisible)
        model.setReadingHold(true, showsPlaybackControls: true)
        XCTAssertTrue(model.isReadingHeld)
        model.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
        try await Task.sleep(for: .milliseconds(3500))
        XCTAssertTrue(model.isVisible)
        XCTAssertEqual(model.opacity, 1)
        model.setReadingHold(false, showsPlaybackControls: true)
        XCTAssertFalse(model.isReadingHeld)
        let deadline = ContinuousClock.now + .seconds(6)
        while model.isVisible, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(model.isVisible)
    }

    // MARK: - Overlay Fade Policy & Story Stream Confirmation

    func testPagingOverlayFadePolicyTracksDragAndInitialAlpha() {
        XCTAssertEqual(PortraitFeedPagingOverlayFadePolicy.interactiveOverlayAlpha(forOffset: 0), 1, accuracy: 0.001)
        XCTAssertEqual(
            PortraitFeedPagingOverlayFadePolicy.interactiveOverlayAlpha(
                forOffset: -PortraitFeedPagingOverlayFadePolicy.fadeOutDistance / 2),
            0.5, accuracy: 0.001)
        XCTAssertEqual(
            PortraitFeedPagingOverlayFadePolicy.interactiveOverlayAlpha(
                forOffset: PortraitFeedPagingOverlayFadePolicy.fadeOutDistance),
            0, accuracy: 0.001)
        XCTAssertEqual(
            PortraitFeedPagingOverlayFadePolicy.interactiveOverlayAlpha(
                forOffset: PortraitFeedPagingOverlayFadePolicy.fadeOutDistance * 3),
            0, accuracy: 0.001)
        // Rapid swipe interrupting an in-flight fade preserves the captured initial alpha.
        XCTAssertEqual(
            PortraitFeedPagingOverlayFadePolicy.interactiveOverlayAlpha(forOffset: 0, initialAlpha: 0.4),
            0.4, accuracy: 0.001)
        XCTAssertEqual(
            PortraitFeedPagingOverlayFadePolicy.interactiveOverlayAlpha(
                forOffset: -PortraitFeedPagingOverlayFadePolicy.fadeOutDistance / 2, initialAlpha: 0.4),
            0.2, accuracy: 0.001)
        XCTAssertEqual(
            PortraitFeedPagingOverlayFadePolicy.effectiveOverlayAlpha(
                isTransitionChromeHidden: true, pagingOverlayAlpha: 0.9),
            0, accuracy: 0.001)
        XCTAssertEqual(
            PortraitFeedPagingOverlayFadePolicy.effectiveOverlayAlpha(
                isTransitionChromeHidden: false, pagingOverlayAlpha: 0.75),
            0.75, accuracy: 0.001)
        XCTAssertLessThan(
            PortraitFeedPagingOverlayFadePolicy.fadeInDuration(reducesMotion: true),
            PortraitFeedPagingOverlayFadePolicy.fadeInDuration(reducesMotion: false))
    }

    @MainActor func testPortraitFeedSessionTracksStoryAndFallbackStreamSource() async throws {
        let start = video("BV1STORYSTART")
        let storySession = PortraitFeedSession(
            startVideo: start, candidates: [start], source: nil,
            allowsVerticalPaging: true, streamKind: .story(initialDisplayID: 2, seedAID: nil))
        XCTAssertEqual(storySession.activeStreamSource, PortraitFeedActiveStreamSource.story)
        XCTAssertEqual(storySession.activeStreamSource.displayTitle, "官方 Story 推荐流")

        let fallbackSession = PortraitFeedSession(
            startVideo: start, candidates: [start], source: nil,
            allowsVerticalPaging: true, streamKind: .recommend, didFallbackFromStory: true)
        XCTAssertEqual(fallbackSession.activeStreamSource, PortraitFeedActiveStreamSource.storyFallbackToRecommend)
        XCTAssertEqual(fallbackSession.activeStreamSource.displayTitle, "普通推荐流（Story 回退）")

        let libraryStore = LibraryStore()
        var reportedSources: [PortraitFeedActiveStreamSource] = []
        var shouldFailFetch = true
        let provider = PortraitFeedStoryProvider(
            libraryStore: libraryStore,
            initialDisplayID: 1,
            onSourceStateChange: { reportedSources.append($0) },
            fallbackProvider: ScriptedPortraitFeedProvider(responses: [.videos(["BV1FALLBACK1"])]),
            fetchPage: { _, _ in
                if shouldFailFetch { throw URLError(.timedOut) }
                return [self.video("BV1STORYOK")]
            })
        let firstPage = try await provider.nextPortraitFeedPage(excluding: [])
        guard case .videos(let fallbackVideos) = firstPage else {
            return XCTFail("Expected fallback videos when Story fetch fails")
        }
        XCTAssertEqual(fallbackVideos.map(\.bvid), ["BV1FALLBACK1"])
        XCTAssertEqual(reportedSources, [.storyFallbackToRecommend])

        shouldFailFetch = false
        let secondPage = try await provider.nextPortraitFeedPage(excluding: [])
        guard case .videos(let storyVideos) = secondPage else {
            return XCTFail("Expected Story videos after recovery")
        }
        XCTAssertEqual(storyVideos.map(\.bvid), ["BV1STORYOK"])
        XCTAssertEqual(reportedSources, [.storyFallbackToRecommend, .story])
    }

    @MainActor func testHomeRecommendDiagnosticsStoreRecordsStoryMetricsAndFallback() {
        let store = HomeRecommendDiagnosticsStore.shared
        let previousSnapshot = store.storySnapshot
        defer {
            store.reset()
            _ = previousSnapshot
        }
        store.reset()
        let requestID = UUID()
        store.recordStoryRequest(
            endpoint: "/x/v2/feed/index/story", profile: "android-phone", authMode: "app-access-key",
            isLoggedIn: true, guestModeEnabled: false, hasAccessKey: true, hasBuvid: true,
            displayID: 3, requestID: requestID)
        XCTAssertEqual(store.storySnapshot.status, .requesting)
        XCTAssertEqual(store.storySnapshot.displayID, 3)
        XCTAssertEqual(store.storySnapshot.requestCount, 1)

        store.recordStoryResponse(
            status: .succeeded, profile: "android-phone", displayID: 3,
            rawCount: 12, organicCount: 10, requestID: requestID)
        XCTAssertEqual(store.storySnapshot.status, .succeeded)
        XCTAssertEqual(store.storySnapshot.rawCount, 12)
        XCTAssertEqual(store.storySnapshot.organicCount, 10)
        XCTAssertEqual(store.storySnapshot.filteredAdCount, 2)
        XCTAssertEqual(store.storySnapshot.successCount, 1)
        XCTAssertFalse(store.storySnapshot.fallbackTriggered)

        store.recordStoryFallback(reason: "Story 接口异常")
        XCTAssertTrue(store.storySnapshot.fallbackTriggered)
        XCTAssertEqual(store.storySnapshot.fallbackReason, "Story 接口异常")
        XCTAssertNotNil(store.storySnapshot.fallbackAt)
    }

    func testStoryRecommendQueryUsesIntegerPullFlagAndClampsDisplayID() {
        let firstPage = BiliAPIClient.storyRecommendQuery(
            displayID: 0, seedAID: 12345, accessKey: "token_abc", profile: .androidPhone)
        XCTAssertEqual(firstPage["display_id"], "1")
        XCTAssertEqual(firstPage["pull"], "1")
        XCTAssertNotEqual(firstPage["pull"], "true")
        XCTAssertEqual(firstPage["aid"], "12345")
        XCTAssertEqual(firstPage["access_key"], "token_abc")

        let secondPage = BiliAPIClient.storyRecommendQuery(
            displayID: 2, seedAID: nil, accessKey: "", profile: .androidHD)
        XCTAssertEqual(secondPage["display_id"], "2")
        XCTAssertEqual(secondPage["pull"], "0")
        XCTAssertNotEqual(secondPage["pull"], "false")
        XCTAssertNil(secondPage["aid"])
        XCTAssertNil(secondPage["access_key"])
    }

    func testResolvedCoverAspectRatioPrefersVideoDimensionOverMismatchedCoverImage() {
        let portraitVideo = VideoItem(
            bvid: "BV1PORTRAIT", aid: 1, title: "Portrait", pic: nil, desc: nil, duration: 30, pubdate: nil,
            owner: nil, stat: nil, cid: 1, pages: nil,
            dimension: VideoDimension(width: 1080, height: 1920, rotate: 0))
        let landscapeCover = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 90)).image { _ in }
        let resolvedPortraitRatio = PortraitFeedChromePolicy.resolvedCoverAspectRatio(
            for: portraitVideo, image: landscapeCover)
        XCTAssertEqual(resolvedPortraitRatio, 1080.0 / 1920.0, accuracy: 0.001)

        let container = CGSize(width: 440, height: 956)
        let portraitFrame = PortraitFeedChromePolicy.coverFrame(in: container, aspectRatio: resolvedPortraitRatio)
        // The preview layer uses .resizeAspect. A 9:16 video is shorter than this tall viewport.
        let expectedFrame = AVMakeRect(
            aspectRatio: CGSize(width: 1080, height: 1920), insideRect: CGRect(origin: .zero, size: container))
        XCTAssertEqual(portraitFrame.width, expectedFrame.width, accuracy: 0.5)
        XCTAssertEqual(portraitFrame.height, expectedFrame.height, accuracy: 0.5)
        XCTAssertEqual(portraitFrame.minX, expectedFrame.minX, accuracy: 0.5)
        XCTAssertEqual(portraitFrame.minY, expectedFrame.minY, accuracy: 0.5)

        let landscapeVideo = VideoItem(
            bvid: "BV1LANDSCAPE", aid: 2, title: "Landscape", pic: nil, desc: nil, duration: 30, pubdate: nil,
            owner: nil, stat: nil, cid: 2, pages: nil,
            dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
        let resolvedLandscapeRatio = PortraitFeedChromePolicy.resolvedCoverAspectRatio(
            for: landscapeVideo, image: landscapeCover)
        let landscapeFrame = PortraitFeedChromePolicy.coverFrame(in: container, aspectRatio: resolvedLandscapeRatio)
        let expectedLift = PortraitFeedChromePolicy.videoLift(containerSize: container, aspectRatio: 16.0 / 9.0)
        XCTAssertEqual(landscapeFrame.width, container.width, accuracy: 0.5)
        XCTAssertEqual(
            landscapeFrame.midY, container.height / 2 - expectedLift, accuracy: 0.5,
            "Landscape cover rect must align identically with lifted player layer")
    }

    func testPortraitFeedStandbyPolicyGuardsLowPowerConservativeAudioAndSelf() {
        XCTAssertTrue(
            PortraitFeedStandbyPolicy.shouldPrewarmStandby(
                allowsVerticalPaging: true, isPresentationActive: true, isAudioOnly: false,
                isConservativeNetwork: false, isLowPowerModeEnabled: false,
                currentBVID: "BV1A", nextBVID: "BV1B", nextCID: 99))
        XCTAssertFalse(
            PortraitFeedStandbyPolicy.shouldPrewarmStandby(
                allowsVerticalPaging: true, isPresentationActive: true, isAudioOnly: false,
                isConservativeNetwork: false, isLowPowerModeEnabled: true,
                currentBVID: "BV1A", nextBVID: "BV1B", nextCID: 99))
        XCTAssertFalse(
            PortraitFeedStandbyPolicy.shouldPrewarmStandby(
                allowsVerticalPaging: true, isPresentationActive: true, isAudioOnly: false,
                isConservativeNetwork: true, isLowPowerModeEnabled: false,
                currentBVID: "BV1A", nextBVID: "BV1B", nextCID: 99))
        XCTAssertFalse(
            PortraitFeedStandbyPolicy.shouldPrewarmStandby(
                allowsVerticalPaging: true, isPresentationActive: true, isAudioOnly: true,
                isConservativeNetwork: false, isLowPowerModeEnabled: false,
                currentBVID: "BV1A", nextBVID: "BV1B", nextCID: 99))
        XCTAssertFalse(
            PortraitFeedStandbyPolicy.shouldPrewarmStandby(
                allowsVerticalPaging: true, isPresentationActive: true, isAudioOnly: false,
                isConservativeNetwork: false, isLowPowerModeEnabled: false,
                currentBVID: "BV1A", nextBVID: "BV1A", nextCID: 99))
        XCTAssertFalse(
            PortraitFeedStandbyPolicy.shouldPrewarmStandby(
                allowsVerticalPaging: true, isPresentationActive: true, isAudioOnly: false,
                isConservativeNetwork: false, isLowPowerModeEnabled: false,
                currentBVID: "BV1A", nextBVID: "BV1B", nextCID: nil))
    }

    @MainActor func testPortraitFeedPagingCommitFiresHeadStartBeforeAnimationCompletion() {
        let (session, host, presenter) = makeSession(start: "BV1A", candidates: ["BV1A", "BV1B"], providers: [])
        presenter.completesImmediately = false
        XCTAssertTrue(session.beginPagingGesture())
        session.updatePagingGesture(translationY: -300)
        session.endPagingGesture(translationY: -300, velocityY: -1200, cancelled: false)
        XCTAssertEqual(host.preparedCommits, ["BV1B"], "Commit head-start must fire before spring animation finishes")
        XCTAssertTrue(host.switched.isEmpty)
        presenter.finishPending()
        XCTAssertEqual(host.switched.map(\.bvid), ["BV1B"])
    }

    @MainActor func testPortraitFeedPagingSurfaceHidesCoverImagesAndUsesPureBlackCanvas() {
        XCTAssertFalse(PortraitFeedChromePolicy.showsCoverPlaceholderDuringPaging)
        let views = PortraitFeedSurfacePagingViews()
        let nextVideo = VideoItem(
            bvid: "BV1NOCOVER", aid: 1, title: "NoCover", pic: "https://example.com/cover.jpg", desc: nil,
            duration: 30, pubdate: nil, owner: nil, stat: nil, cid: 1, pages: nil,
            dimension: VideoDimension(width: 1080, height: 1920, rotate: 0))
        views.showNeighbor(nextVideo, direction: .next)
        XCTAssertEqual(views.neighborImageView.backgroundColor, .black)
        XCTAssertNil(views.neighborImageView.image)
        views.showPlaceholder(for: nextVideo)
        XCTAssertEqual(views.placeholderImageView.backgroundColor, .black)
        XCTAssertNil(views.placeholderImageView.image)
    }

    @MainActor func testPortraitFeedPlaceholderRunsBeforeRevealSyncHookOnFirstFrame() async {
        let views = PortraitFeedSurfacePagingViews()
        let video = VideoItem(
            bvid: "BV1LANDFLASH", aid: 1, title: "Land", pic: nil, desc: nil, duration: 30, pubdate: nil,
            owner: nil, stat: nil, cid: 1, pages: nil,
            dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
        views.showPlaceholder(for: video)
        XCTAssertFalse(views.placeholderImageView.isHidden)

        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Land",
            referer: "https://www.bilibili.com/video/BV1LANDFLASH", metricsID: "BV1LANDFLASH")
        var didRunBeforeReveal = false
        let subject = PassthroughSubject<PlayerStateViewModel, Never>()
        views.hidePlaceholderOnFirstFrameSignal(subject.eraseToAnyPublisher()) { revealedPlayer in
            XCTAssertTrue(revealedPlayer === player)
            didRunBeforeReveal = true
        }
        subject.send(player)
        let deadline = ContinuousClock.now + .seconds(2)
        while !didRunBeforeReveal, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(didRunBeforeReveal)
    }

    func testAVPlayerHLSBridgeEngineKeepsVideoOutputAttachedDuringActivePlayback() {
        XCTAssertFalse(AVPlayerHLSBridgeEngine.shouldDetachVideoOutputDuringActivePlayback)
    }

    @MainActor func testStandbyPreviewBindsToNeighborAndClearsOnPreviousOrTeardown() {
        let views = PortraitFeedSurfacePagingViews()
        let nextVideo = VideoItem(
            bvid: "BV1STANDBY", aid: 1, title: "Next", pic: nil, desc: nil, duration: 30, pubdate: nil,
            owner: nil, stat: nil, cid: 1, pages: nil,
            dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
        let prevVideo = VideoItem(
            bvid: "BV1PREV", aid: 2, title: "Prev", pic: nil, desc: nil, duration: 30, pubdate: nil,
            owner: nil, stat: nil, cid: 2, pages: nil,
            dimension: VideoDimension(width: 1080, height: 1920, rotate: 0))
        let avPlayer = AVPlayer()

        views.bindStandbyPreview(for: nextVideo, player: avPlayer)
        XCTAssertTrue(views.hasStandbyPreview)
        XCTAssertTrue(views.neighborImageView.previewPlayer === avPlayer)
        XCTAssertFalse(views.neighborImageView.isHidden)

        // Swiping down to previous must never flash the standby next video's layer.
        views.showNeighbor(prevVideo, direction: .previous)
        XCTAssertNil(views.neighborImageView.previewPlayer)

        // Cancelling swipe restores the standby preview parked for the next upward drag.
        views.hideNeighbor(keepsStandbyPreview: true)
        XCTAssertTrue(views.neighborImageView.previewPlayer === avPlayer)
        XCTAssertFalse(views.neighborImageView.isHidden)

        views.clearStandbyPreview()
        XCTAssertFalse(views.hasStandbyPreview)
        XCTAssertNil(views.neighborImageView.previewPlayer)
        XCTAssertNil(views.placeholderImageView.previewPlayer)
    }

    func testAVPlayerHLSBridgeEngineStandbyForwardBufferDurationIsBounded() {
        XCTAssertGreaterThan(AVPlayerHLSBridgeEngine.standbyForwardBufferDuration, 0)
        XCTAssertLessThanOrEqual(AVPlayerHLSBridgeEngine.standbyForwardBufferDuration, 2.5)
        XCTAssertGreaterThanOrEqual(PortraitFeedChromePolicy.liveStandbyHandoffSettleDelay, 0.25)
        XCTAssertGreaterThanOrEqual(PortraitFeedChromePolicy.blackMaskRevealSettleDelay, 0.16)
    }

    @MainActor func testHidePlaceholderOnFirstFrameIgnoresMismatchedOutgoingPlayerBVID() async {
        let views = PortraitFeedSurfacePagingViews()
        let nextVideo = VideoItem(
            bvid: "BV1NEWVIDEO", aid: 2, title: "New", pic: nil, desc: nil, duration: 30, pubdate: nil,
            owner: nil, stat: nil, cid: 2, pages: nil,
            dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
        views.showPlaceholder(for: nextVideo)

        let outgoingPlayer = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Old",
            referer: "https://www.bilibili.com/video/BV1OLDVIDEO", metricsID: "BV1OLDVIDEO")
        let incomingPlayer = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "New",
            referer: "https://www.bilibili.com/video/BV1NEWVIDEO", metricsID: "BV1NEWVIDEO")

        var revealedBVIDs: [String] = []
        let subject = PassthroughSubject<PlayerStateViewModel, Never>()
        views.hidePlaceholderOnFirstFrameSignal(
            subject.eraseToAnyPublisher(), expectedBVID: nextVideo.bvid
        ) { revealedPlayer in
            revealedBVIDs.append(revealedPlayer.metricsID)
        }

        subject.send(outgoingPlayer)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(revealedBVIDs.isEmpty, "Outgoing player must never reveal the incoming video's placeholder")
        XCTAssertFalse(views.placeholderImageView.isHidden)

        subject.send(incomingPlayer)
        let deadline = ContinuousClock.now + .seconds(2)
        while revealedBVIDs.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(revealedBVIDs, ["BV1NEWVIDEO"])
    }

    @MainActor func testLiveStandbyHandoffPreservesSameNeighborLayerAndDefersQueuedNextStandby() {
        let views = PortraitFeedSurfacePagingViews()
        let videoB = VideoItem(
            bvid: "BV1B", aid: 2, title: "B", pic: nil, desc: nil, duration: 30, pubdate: nil,
            owner: nil, stat: nil, cid: 2, pages: nil,
            dimension: VideoDimension(width: 1920, height: 1080, rotate: 0))
        let videoC = VideoItem(
            bvid: "BV1C", aid: 3, title: "C", pic: nil, desc: nil, duration: 30, pubdate: nil,
            owner: nil, stat: nil, cid: 3, pages: nil,
            dimension: VideoDimension(width: 1080, height: 1920, rotate: 0))
        let playerB = AVPlayer()
        let playerC = AVPlayer()

        var restoreCount = 0
        views.onRestoreNeighborContainer = { restoreCount += 1 }

        views.bindStandbyPreview(for: videoB, player: playerB)
        views.beginLiveStandbyHandoff(for: videoB)
        XCTAssertTrue(views.isLiveStandbyHandoffActive)
        XCTAssertTrue(views.neighborImageView.previewPlayer === playerB)
        XCTAssertFalse(views.neighborImageView.isHidden)
        XCTAssertNil(views.placeholderImageView.previewPlayer)
        XCTAssertTrue(views.placeholderImageView.isHidden)

        // Clearing or binding the *next* standby during the 280ms handoff must not disturb the live layer.
        views.bindStandbyPreview(for: nil, player: nil)
        XCTAssertTrue(views.neighborImageView.previewPlayer === playerB)
        XCTAssertFalse(views.neighborImageView.isHidden)

        views.bindStandbyPreview(for: videoC, player: playerC)
        XCTAssertTrue(views.neighborImageView.previewPlayer === playerB)
        XCTAssertTrue(views.hasStandbyPreview)

        // Ending the live handoff restores the container and immediately promotes queued Video C standby.
        views.hidePlaceholder(animated: true)
        XCTAssertFalse(views.isLiveStandbyHandoffActive)
        XCTAssertEqual(restoreCount, 1)
        XCTAssertTrue(views.neighborImageView.previewPlayer === playerC)
        XCTAssertFalse(views.neighborImageView.isHidden)

        // When no next standby is queued, ending live handoff detaches and hides neighborImageView.
        views.beginLiveStandbyHandoff(for: videoC)
        views.hidePlaceholder(animated: true)
        XCTAssertEqual(restoreCount, 2)
        XCTAssertNil(views.neighborImageView.previewPlayer)
        XCTAssertTrue(views.neighborImageView.isHidden)
    }

    @MainActor func testPortraitFeedTopToolbarModelRebindsAllBottomBarActionsAfterReset() {
        let model = PortraitFeedTopToolbarModel()
        var fired: [String] = []
        func bindActions() {
            model.onBack = { fired.append("back") }
            model.onShowMoreControls = { fired.append("more") }
            model.onLike = { fired.append("like") }
            model.onComment = { fired.append("comment") }
            model.onCoin = { fired.append("coin") }
            model.onFavorite = { fired.append("favorite") }
            model.onOpenDanmakuComposer = { fired.append("danmaku") }
        }

        bindActions()
        model.update(isPortraitFeedActive: true, isSwipeFeedMode: true, isVisible: true)
        XCTAssertTrue(model.isBottomBarVisible)
        XCTAssertTrue(model.hasBoundBottomBarActions)

        model.reset()
        XCTAssertFalse(model.isBottomBarVisible)
        XCTAssertFalse(model.hasBoundBottomBarActions)

        // After a disappear/reappear cycle, rebinding + updating restores every bottom bar callback.
        bindActions()
        model.update(isPortraitFeedActive: true, isSwipeFeedMode: true, isVisible: true)
        XCTAssertTrue(model.isBottomBarVisible)
        XCTAssertTrue(model.hasBoundBottomBarActions)
        model.onBack?()
        model.onShowMoreControls?()
        model.onLike?()
        model.onComment?()
        model.onCoin?()
        model.onFavorite?()
        model.onOpenDanmakuComposer?()
        XCTAssertEqual(fired, ["back", "more", "like", "comment", "coin", "favorite", "danmaku"])
    }

    @MainActor func testPortraitFeedStreamSourcePreferenceDefaultsToRecommendWhenLoggedOutAndPersistsChoice() throws {
        // Logged-out and guest-mode sessions always default to regular recommendation content.
        XCTAssertFalse(
            PortraitFeedStreamSourcePreference.usesStoryStream(
                preference: .story, isLoggedIn: false, guestModeEnabled: false))
        XCTAssertFalse(
            PortraitFeedStreamSourcePreference.usesStoryStream(
                preference: .recommend, isLoggedIn: false, guestModeEnabled: false))
        XCTAssertFalse(
            PortraitFeedStreamSourcePreference.usesStoryStream(
                preference: .story, isLoggedIn: true, guestModeEnabled: true))

        // Logged-in non-guest sessions follow the user's selected preference.
        XCTAssertTrue(
            PortraitFeedStreamSourcePreference.usesStoryStream(
                preference: .story, isLoggedIn: true, guestModeEnabled: false))
        XCTAssertFalse(
            PortraitFeedStreamSourcePreference.usesStoryStream(
                preference: .recommend, isLoggedIn: true, guestModeEnabled: false))

        let suiteName = "PortraitFeedStreamSourceTests.\(UUID().uuidString)"
        let restoreSuite = "PortraitFeedStreamSourceTests.Restore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let restoreDefaults = try XCTUnwrap(UserDefaults(suiteName: restoreSuite))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            restoreDefaults.removePersistentDomain(forName: restoreSuite)
        }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.portraitFeedStreamSourcePreference, .story)
        store.setPortraitFeedStreamSourcePreference(.recommend)
        XCTAssertEqual(store.portraitFeedStreamSourcePreference, .recommend)

        let reloaded = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(reloaded.portraitFeedStreamSourcePreference, .recommend)

        let archive = SettingsBackupService.exportArchive(from: defaults, appVersion: "2.1.1", buildNumber: "938")
        _ = try SettingsBackupService.importArchive(archive, into: restoreDefaults)
        let restored = LibraryStore(userDefaults: restoreDefaults)
        XCTAssertEqual(restored.portraitFeedStreamSourcePreference, .recommend)
    }
}

// MARK: - Fakes

@MainActor private final class FakeSessionHost: PortraitFeedSessionHost {
    var allowsPortraitFeedPaging = true
    private(set) var switched: [(bvid: String, startsPlayback: Bool)] = []
    private(set) var preparedCommits: [String] = []
    private(set) var notices: [String] = []
    var watched: Set<String> = []
    var canFinishAutoAdvance = true
    func preparePortraitFeedCommit(to video: VideoItem) {
        preparedCommits.append(video.bvid)
    }
    func switchToPortraitFeedVideo(_ video: VideoItem, startsPlayback: Bool) {
        switched.append((bvid: video.bvid, startsPlayback: startsPlayback))
    }
    func showPortraitFeedNotice(_ message: String) { notices.append(message) }
    func portraitFeedWatchedBVIDs() -> Set<String> { watched }
    func canFinishPortraitFeedAutoAdvance(from bvid: String) -> Bool { canFinishAutoAdvance }
}

@MainActor private final class FakePagingPresenter: PortraitFeedPagingPresenting {
    var portraitFeedPagingContainerHeight: CGFloat = 800
    var completesImmediately = true
    private var pendingCompletion: (@MainActor () -> Void)?
    func portraitFeedPagingDidBegin(previous: VideoItem?, next: VideoItem?) {}
    func portraitFeedPagingUpdate(offset: CGFloat, direction: PortraitFeedDirection?, neighbor: VideoItem?) {}
    func portraitFeedPagingFinish(
        direction: PortraitFeedDirection?, neighbor: VideoItem?, velocity: CGFloat,
        completion: @escaping @MainActor () -> Void
    ) {
        if completesImmediately { completion() } else { pendingCompletion = completion }
    }
    func portraitFeedPagingDidSettle(switchedTo video: VideoItem?) {}
    func finishPending() {
        let completion = pendingCompletion
        pendingCompletion = nil
        completion?()
    }
}

@MainActor private final class FakeHomeSource: PortraitFeedSource {
    private(set) var portraitFeedVideos: [VideoItem]
    init(videos: [VideoItem]) { portraitFeedVideos = videos }
}

@MainActor private final class ScriptedPortraitFeedProvider: PortraitFeedPageProvider {
    enum Response { case videos([String]), failure, cancelledElsewhere, exhausted }
    private var responses: [Response]
    var holdsResponses = false
    var pgcIDs: Set<String> = []
    private var releasedRequestCount = 0
    private(set) var requestCount = 0
    private(set) var excludedSnapshots: [Set<String>] = []
    init(responses: [Response]) { self.responses = responses }
    func nextPortraitFeedPage(excluding knownBVIDs: Set<String>) async throws -> PortraitFeedPage {
        requestCount += 1
        let ticket = requestCount
        excludedSnapshots.append(knownBVIDs)
        // Held requests wait until the test releases them (or stops holding), like a slow network.
        while holdsResponses, releasedRequestCount < ticket { await Task.yield() }
        guard !responses.isEmpty else { return .videos([]) }
        switch responses.removeFirst() {
        case .videos(let ids):
            return .videos(
                ids.map { id in
                    VideoItem(
                        bvid: id, aid: 1, title: "title-\(id)", pic: nil, desc: nil, duration: 60, pubdate: nil,
                        owner: nil, stat: nil, cid: 7, pages: nil, dimension: nil,
                        pgcEpisodeID: pgcIDs.contains(id) ? 9 : nil)
                })
        case .failure: throw URLError(.notConnectedToInternet)
        case .cancelledElsewhere: throw CancellationError()
        case .exhausted: return .exhausted
        }
    }
    func release() { releasedRequestCount = requestCount }
}
