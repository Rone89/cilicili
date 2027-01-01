import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartFourDynamicArticleLiveTests: XCTestCase {
    @MainActor func testDynamicWaterfallEstimatedHeightScalesWithDynamicTypeSize() throws {
        let item = try JSONDecoder.bili.decode(
            DynamicFeedItem.self,
            from: Data(
                """
                {
                  "id_str": "dyn-ax-1",
                  "type": "DYNAMIC_TYPE_WORD",
                  "modules": {
                    "module_author": {"mid": 100, "name": "极客工坊"},
                    "module_dynamic": {
                      "desc": {"text": "测试大字号模式下的动态瀑布流卡片高度估算与列高平衡"}
                    }
                  }
                }
                """.utf8))
        let largeHeight = DynamicWaterfallLayoutPlanner.estimatedCardHeight(
            for: item, cardWidth: 180, dynamicTypeSize: .large)
        let ax2Height = DynamicWaterfallLayoutPlanner.estimatedCardHeight(
            for: item, cardWidth: 180, dynamicTypeSize: .accessibility2)
        let ax5Height = DynamicWaterfallLayoutPlanner.estimatedCardHeight(
            for: item, cardWidth: 180, dynamicTypeSize: .accessibility5)
        XCTAssertLessThan(largeHeight, ax2Height)
        XCTAssertLessThan(ax2Height, ax5Height)
    }

    func testLiveFeedCategoryPresentationFormatsActiveFilterAndCollapsesAXColumns() throws {
        let groups = try JSONDecoder.bili.decode(
            [LiveAreaGroup].self,
            from: Data(
                """
                [
                  {
                    "id": 2,
                    "name": "网游",
                    "list": [
                      {"id": 86, "parent_id": 2, "name": "英雄联盟", "parent_name": "网游"}
                    ]
                  }
                ]
                """.utf8))
        XCTAssertNil(LiveFeedCategoryPresentation.activeCategoryLabel(selected: nil, categories: groups))
        XCTAssertEqual(
            LiveFeedCategoryPresentation.activeCategoryLabel(
                selected: LiveFeedCategory(parentID: 2), categories: groups),
            "网游")
        XCTAssertEqual(
            LiveFeedCategoryPresentation.activeCategoryLabel(
                selected: LiveFeedCategory(parentID: 2, areaID: 86), categories: groups),
            "网游 · 英雄联盟")
        XCTAssertEqual(LiveFeedCategoryPresentation.effectiveColumnCount(baseColumnCount: 2, isAccessibilitySize: false), 2)
        XCTAssertEqual(LiveFeedCategoryPresentation.effectiveColumnCount(baseColumnCount: 4, isAccessibilitySize: true), 1)
    }

    func testLiveRoomLayoutPolicyAdaptsQuickGridAndDuoAnchorStripClearance() {
        XCTAssertEqual(LiveRoomLayoutPolicy.quickActionColumns(isAccessibilitySize: false), 3)
        XCTAssertEqual(LiveRoomLayoutPolicy.quickActionColumns(isAccessibilitySize: true), 2)
        XCTAssertEqual(LiveRoomLayoutPolicy.anchorStripTrailingPadding(trailingChromeClearance: 0), 16)
        XCTAssertEqual(LiveRoomLayoutPolicy.anchorStripTrailingPadding(trailingChromeClearance: 68), 84)
        XCTAssertEqual(LiveRoomLayoutPolicy.anchorStripTrailingPadding(trailingChromeClearance: -10), 16)
    }

    func testLiveRoomAdaptiveModeUsesTwoColumnSplitOnDuoAndIPadLandscapeUntilFullscreenRequested() {
        let duoLandscape = CGSize(width: 951, height: 669)
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: duoLandscape,
                horizontalSizeClass: .regular,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            ),
            .twoColumnSplit
        )
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: duoLandscape,
                horizontalSizeClass: .regular,
                isUserLandscapeFullscreen: true,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            ),
            .fullscreen
        )

        let ipadLandscape = CGSize(width: 1194, height: 834)
        XCTAssertTrue(
            LiveRoomVideoDetailLayoutPolicy.usesTwoColumnSplit(
                containerSize: ipadLandscape,
                horizontalSizeClass: .regular,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            )
        )

        let compactPhoneLandscape = CGSize(width: 852, height: 393)
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: compactPhoneLandscape,
                horizontalSizeClass: .compact,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            ),
            .fullscreen
        )

        let compactPhonePortrait = CGSize(width: 393, height: 852)
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: compactPhonePortrait,
                horizontalSizeClass: .compact,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: false,
                videoAspectRatio: 16.0 / 9.0
            ),
            .compactStacked
        )
        XCTAssertEqual(
            LiveRoomVideoDetailLayoutPolicy.adaptiveMode(
                containerSize: compactPhonePortrait,
                horizontalSizeClass: .compact,
                isUserLandscapeFullscreen: false,
                isPortraitFullscreen: true,
                videoAspectRatio: 9.0 / 16.0
            ),
            .fullscreen
        )

        let split = AdaptiveLayoutPolicy.videoDetailSplitColumnWidths(totalWidth: duoLandscape.width)
        let playerHeight = LiveRoomVideoDetailLayoutPolicy.splitPlayerHeight(
            playerColumnWidth: split.playerColumnWidth,
            containerHeight: duoLandscape.height,
            safeAreaTop: 0
        )
        XCTAssertGreaterThanOrEqual(playerHeight, 220)
        XCTAssertLessThanOrEqual(playerHeight, duoLandscape.height - 170)
    }

    @MainActor func testLivePortraitDefaultStandardAspectToggleAndExclusivePanResizePolicy() {
        let defaultsName = "LivePortraitDefaultStandardAspectTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(store.liveRoomPortraitDefaultStandardAspectEnabled)
        store.setLiveRoomPortraitDefaultStandardAspectEnabled(false)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).liveRoomPortraitDefaultStandardAspectEnabled)
        XCTAssertTrue(
            MineSearchCatalog.search("竖屏直播默认 16:9 窗口").contains(where: { $0.route == .detailAndCommentSettings })
        )

        XCTAssertEqual(
            LiveRoomPortraitCollapsePolicy.initialCollapseDelta(
                adaptiveMode: .compactStacked, videoAspectRatio: 9.0 / 16.0, maxCollapse: 310,
                defaultStandardAspectEnabled: true),
            310)
        XCTAssertEqual(
            LiveRoomPortraitCollapsePolicy.initialCollapseDelta(
                adaptiveMode: .compactStacked, videoAspectRatio: 9.0 / 16.0, maxCollapse: 310,
                defaultStandardAspectEnabled: false),
            0)
        XCTAssertEqual(
            LiveRoomPortraitCollapsePolicy.initialCollapseDelta(
                adaptiveMode: .twoColumnSplit, videoAspectRatio: 9.0 / 16.0, maxCollapse: 310,
                defaultStandardAspectEnabled: true),
            0)
        XCTAssertEqual(
            LiveRoomPortraitCollapsePolicy.initialCollapseDelta(
                adaptiveMode: .compactStacked, videoAspectRatio: 16.0 / 9.0, maxCollapse: 0,
                defaultStandardAspectEnabled: true),
            0)

        // Touch inside video player area must never resize the portrait live window (neither expand nor shrink).
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: 180), isTouchInsidePlayerArea: true, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: -220), isTouchInsidePlayerArea: true, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))

        // Touch outside player area on anchor strip (non-scroll area): drag down expands from 16:9; drag up shrinks from expanded.
        XCTAssertTrue(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: 180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: -180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
        XCTAssertTrue(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: -220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: 220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))

        // Collapsed at 16:9 + chat at top: drag down expands player exclusively; drag up scrolls older danmaku.
        XCTAssertTrue(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: 180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: -180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))

        // Chat scrolled down in history: drag down should scroll chat back up first, not expand player.
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 0, y: 180), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: false))

        // Expanded portrait player: drag up on chat shrinks player back to 16:9 exclusively; drag down does not capture.
        XCTAssertTrue(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: -220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: 220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))

        // Horizontal swipe yields to interactive pop; split layout never captures collapse pan.
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .compactStacked, maxCollapse: 310, currentCollapseDelta: 310,
                velocity: CGPoint(x: 260, y: 40), isTouchInsidePlayerArea: false, isTouchInsideScrollView: true,
                isScrollViewAtTop: true))
        XCTAssertFalse(
            LiveRoomPortraitCollapsePolicy.shouldCaptureVerticalPan(
                adaptiveMode: .twoColumnSplit, maxCollapse: 310, currentCollapseDelta: 0,
                velocity: CGPoint(x: 0, y: -220), isTouchInsidePlayerArea: false, isTouchInsideScrollView: false,
                isScrollViewAtTop: true))
    }

    @MainActor func testDanmakuSharedTextGlyphCachePrewarmMatchesViewportSingleStrokeAndSkipsWhenPowerConstrained() async {
        DanmakuSharedTextGlyphCache.removeAll()
        let settings = DanmakuSettings.default.normalized
        let item = DanmakuItem(
            id: "p1-2-prewarm-1", time: 1.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "横屏单描边预热一致性")
        let landscapeKey = DanmakuSynchronizedLayerView.cacheKey(
            for: item, viewportWidth: 852, settings: settings, scale: 3, usesSingleStroke: true)
        let mismatchedPortraitKey = DanmakuSynchronizedLayerView.cacheKey(
            for: item, viewportWidth: 393, settings: settings, scale: 3, usesSingleStroke: false)

        // Power-constrained mode must skip prewarming completely.
        DanmakuSharedTextGlyphCache.prewarmPlainLiveItems(
            [item], settings: settings, viewportWidth: 852, scale: 3, usesSingleStroke: true,
            isPowerConstrained: true)
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertNil(DanmakuSharedTextGlyphCache.cachedGlyphDimensionsForTesting(forKey: landscapeKey))

        // Normal mode must populate the exact viewport + single-stroke key.
        DanmakuSharedTextGlyphCache.prewarmPlainLiveItems(
            [item], settings: settings, viewportWidth: 852, scale: 3, usesSingleStroke: true,
            isPowerConstrained: false)
        for _ in 0..<200 where DanmakuSharedTextGlyphCache.cachedGlyphDimensionsForTesting(forKey: landscapeKey) == nil {
            try? await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertNotNil(DanmakuSharedTextGlyphCache.cachedGlyphDimensionsForTesting(forKey: landscapeKey))
        XCTAssertNil(DanmakuSharedTextGlyphCache.cachedGlyphDimensionsForTesting(forKey: mismatchedPortraitKey))
        DanmakuSharedTextGlyphCache.removeAll()
    }

    func testLiveDanmakuFrameDiagnosticGatingSuppressesSteadyStateMainActorHops() {
        // Initial transition from waitingForPackets -> receiving must emit even when verbose is off.
        let firstReceive = LiveDanmakuService.shouldEmitFrameDiagnostics(
            currentPhase: .waitingForPackets, sawAuthReply: false, hasItems: false,
            isVerboseDiagnosticsEnabled: false)
        XCTAssertTrue(firstReceive.shouldEmit)
        XCTAssertEqual(firstReceive.nextPhase, .receiving)

        // Steady-state empty frame while already receiving must not emit when diagnostics UI is closed.
        let steadyEmpty = LiveDanmakuService.shouldEmitFrameDiagnostics(
            currentPhase: .receiving, sawAuthReply: false, hasItems: false,
            isVerboseDiagnosticsEnabled: false)
        XCTAssertFalse(steadyEmpty.shouldEmit)
        XCTAssertEqual(steadyEmpty.nextPhase, .receiving)

        // First delivered danmaku transitions receiving -> rendering and must emit.
        let firstRender = LiveDanmakuService.shouldEmitFrameDiagnostics(
            currentPhase: .receiving, sawAuthReply: false, hasItems: true,
            isVerboseDiagnosticsEnabled: false)
        XCTAssertTrue(firstRender.shouldEmit)
        XCTAssertEqual(firstRender.nextPhase, .rendering)

        // Subsequent frames in rendering state skip diagnostics when UI is closed, and emit when UI is open.
        let steadyRenderQuiet = LiveDanmakuService.shouldEmitFrameDiagnostics(
            currentPhase: .rendering, sawAuthReply: false, hasItems: true,
            isVerboseDiagnosticsEnabled: false)
        XCTAssertFalse(steadyRenderQuiet.shouldEmit)
        XCTAssertEqual(steadyRenderQuiet.nextPhase, .rendering)

        let steadyRenderVerbose = LiveDanmakuService.shouldEmitFrameDiagnostics(
            currentPhase: .rendering, sawAuthReply: false, hasItems: false,
            isVerboseDiagnosticsEnabled: true)
        XCTAssertTrue(steadyRenderVerbose.shouldEmit)
        XCTAssertEqual(steadyRenderVerbose.nextPhase, .rendering)
    }

    @MainActor func testLiveDanmakuRenderStoreCachesDisplayedChatItemsAndFollowStateGatesScrollTo() {
        let store = LiveDanmakuRenderStore(isEnabled: true, settings: .default)
        let batch = (1...5).map { idx in
            DanmakuItem(id: "chat-\(idx)", time: Double(idx), mode: 1, fontSize: 25, color: 0xFFFFFF, text: "msg \(idx)")
        }
        store.appendItems(batch, retainingLimit: 240)
        store.flushPendingLiveItems()
        XCTAssertEqual(store.displayedChatItems.map(\.id), ["chat-5", "chat-4", "chat-3", "chat-2", "chat-1"])

        let snapshot = LiveRoomChatTimelineSnapshot(store: store)
        XCTAssertEqual(snapshot.displayedItems.map(\.id), ["chat-5", "chat-4", "chat-3", "chat-2", "chat-1"])

        var followState = LiveRoomChatFollowState()
        XCTAssertFalse(followState.needsScrollToLatest)
        followState.update(phase: .interacting, distanceFromLatest: 4)
        followState.update(phase: .idle, distanceFromLatest: 4)
        XCTAssertFalse(followState.needsScrollToLatest)
        followState.update(phase: .interacting, distanceFromLatest: 20)
        followState.update(phase: .idle, distanceFromLatest: 20)
        XCTAssertTrue(followState.needsScrollToLatest)
        followState.markScrolledToLatest()
        XCTAssertFalse(followState.needsScrollToLatest)
    }

    func testLiveHLSLocalPrefetchProxyReleasesAfterStopAndResolvesCancelledStartContinuation() async throws {
        struct StubFetcher: LiveHLSUpstreamFetcher {
            func fetch(url: URL, headers: [String: String], timeout: TimeInterval) async throws -> LiveHLSUpstreamResponse {
                LiveHLSUpstreamResponse(
                    data: Data("#EXTM3U\n".utf8), finalURL: url, statusCode: 200,
                    contentType: "application/vnd.apple.mpegurl")
            }
        }

        let primaryURL = try XCTUnwrap(URL(string: "https://live-test.example.com/room/live.m3u8"))
        weak var weakProxy: LiveHLSLocalPrefetchProxy?
        do {
            let proxy = try LiveHLSLocalPrefetchProxy(
                primaryURL: primaryURL, headers: [:], metricsID: "live-leak-test", fetcher: StubFetcher())
            weakProxy = proxy
            _ = try await proxy.start()
            proxy.stop()
        }
        for _ in 0..<40 where weakProxy != nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(weakProxy, "LiveHLSLocalPrefetchProxy must not leak via listener handlers after stop()")

        // Stopping immediately while start() is racing must resume the continuation cleanly without leaking.
        weak var weakCancelledProxy: LiveHLSLocalPrefetchProxy?
        do {
            let proxy = try LiveHLSLocalPrefetchProxy(
                primaryURL: primaryURL, headers: [:], metricsID: "live-cancel-start-test", fetcher: StubFetcher())
            weakCancelledProxy = proxy
            let startTask = Task { try await proxy.start() }
            proxy.stop()
            _ = try? await startTask.value
        }
        for _ in 0..<40 where weakCancelledProxy != nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(weakCancelledProxy, "LiveHLSLocalPrefetchProxy must release cleanly after cancelled start()")
    }
}
