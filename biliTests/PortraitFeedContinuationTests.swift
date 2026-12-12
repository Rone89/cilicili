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
        XCTAssertFalse(restored.showsPortraitInteractionCounts)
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
}

// MARK: - Fakes

@MainActor private final class FakeSessionHost: PortraitFeedSessionHost {
    var allowsPortraitFeedPaging = true
    private(set) var switched: [(bvid: String, startsPlayback: Bool)] = []
    private(set) var notices: [String] = []
    var watched: Set<String> = []
    var canFinishAutoAdvance = true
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
