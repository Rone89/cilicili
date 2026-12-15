import SwiftUI
import XCTest

@testable import bili

@MainActor final class LiveDanmakuRenderStoreTests: XCTestCase {
    func testChatFollowsLatestOnlyAfterUserReturnsToTop() {
        var state = LiveRoomChatFollowState()
        XCTAssertTrue(state.shouldScrollToLatest)
        state.update(phase: .interacting, distanceFromLatest: 140)
        state.update(phase: .decelerating, distanceFromLatest: 90)
        XCTAssertFalse(state.shouldScrollToLatest)
        state.update(phase: .idle, distanceFromLatest: 90)
        XCTAssertFalse(state.followsLatest)
        state.update(phase: .animating, distanceFromLatest: 0)
        state.update(phase: .idle, distanceFromLatest: 0)
        XCTAssertFalse(state.followsLatest)
        state.update(phase: .interacting, distanceFromLatest: 40)
        state.update(phase: .idle, distanceFromLatest: 8)
        XCTAssertTrue(state.shouldScrollToLatest)
    }
    func testChatDisplayOrderPlacesNewestDanmakuAtTopAndOlderBelow() {
        let chronological = [makeItem(id: "old-1"), makeItem(id: "mid-2"), makeItem(id: "new-3")]
        let displayed = LiveRoomChatDisplayOrder.newestFirst(ArraySlice(chronological))
        XCTAssertEqual(displayed.map(\.id), ["new-3", "mid-2", "old-1"])
    }
    func testChatFollowStateTracksUnreadCountWhileScrolledAwayAndResetsOnJumpOrReturn() {
        var state = LiveRoomChatFollowState()
        let initial = [makeItem(id: "m1"), makeItem(id: "m2")]
        state.recordVisibleItems(ArraySlice(initial))
        XCTAssertEqual(state.unreadCount, 0)
        XCTAssertEqual(state.jumpToLatestTitle, "最新弹幕")

        state.update(phase: .interacting, distanceFromLatest: 120)
        state.update(phase: .idle, distanceFromLatest: 120)
        XCTAssertFalse(state.followsLatest)

        let burst = initial + [makeItem(id: "m3"), makeItem(id: "m4"), makeItem(id: "m5")]
        state.recordVisibleItems(ArraySlice(burst))
        XCTAssertEqual(state.unreadCount, 3)
        XCTAssertEqual(state.jumpToLatestTitle, "3 条新弹幕")

        let burst2 = burst + [makeItem(id: "m6")]
        state.recordVisibleItems(ArraySlice(burst2))
        XCTAssertEqual(state.unreadCount, 4)
        XCTAssertEqual(state.jumpToLatestTitle, "4 条新弹幕")

        state.jumpToLatest()
        XCTAssertTrue(state.followsLatest)
        XCTAssertEqual(state.unreadCount, 0)
        XCTAssertEqual(state.jumpToLatestTitle, "最新弹幕")

        state.update(phase: .interacting, distanceFromLatest: 100)
        state.update(phase: .idle, distanceFromLatest: 100)
        let overflow = (1...105).map { makeItem(id: "o-\($0)") }
        state.recordVisibleItems(ArraySlice(overflow))
        XCTAssertGreaterThan(state.unreadCount, 99)
        XCTAssertEqual(state.jumpToLatestTitle, "99+ 条新弹幕")

        state.update(phase: .interacting, distanceFromLatest: 10)
        state.update(phase: .idle, distanceFromLatest: 10)
        XCTAssertTrue(state.followsLatest)
        XCTAssertEqual(state.unreadCount, 0)
    }
    func testConnectionStatePublishesWaitingWithoutRenderedItems() {
        let store = makeStore()
        store.updateConnectionState(phase: .waitingForPackets, error: nil)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(store.connectionPhase, .waitingForPackets)
        XCTAssertNil(store.connectionError)
    }
    func testConnectionStatePublishesReconnectError() {
        let store = makeStore()
        store.updateConnectionState(phase: .reconnecting, error: "network unavailable")
        XCTAssertEqual(store.connectionPhase, .reconnecting)
        XCTAssertEqual(store.connectionError, "network unavailable")
    }
    func testHistoryItemsPopulateChatWithoutEnteringVideoOverlay() {
        let store = makeStore()
        let item = makeItem(id: "history")
        store.prependHistoryItems([item], retainingLimit: 20)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(store.chatItems, [item])
        XCTAssertEqual(store.chatItemsRevision, 1)
    }
    func testLiveItemsPopulateChatAndVideoOverlayAfterBatchFlush() {
        let store = makeStore()
        let item = makeItem(id: "live")
        store.appendItems([item], retainingLimit: 20)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.chatItems.isEmpty)
        store.flushPendingLiveItems()
        XCTAssertEqual(store.items, [item])
        XCTAssertEqual(store.chatItems, [item])
        XCTAssertEqual(store.itemsRevision, 1)
        XCTAssertEqual(store.chatItemsRevision, 1)
    }
    func testRenderBatchingCoalescesLiveItemsUntilFlushed() {
        let store = LiveDanmakuRenderStore(
            isEnabled: true, settings: .default, diagnostics: LiveDanmakuDiagnosticSnapshot(roomID: 1))
        store.appendItems([makeItem(id: "first")], retainingLimit: 20)
        store.appendItems([makeItem(id: "second")], retainingLimit: 20)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.chatItems.isEmpty)
        store.flushPendingLiveItems()
        XCTAssertEqual(store.items.map(\.id), ["first", "second"])
        XCTAssertEqual(store.chatItems.map(\.id), ["first", "second"])
        XCTAssertEqual(store.itemsRevision, 1)
        XCTAssertEqual(store.chatItemsRevision, 1)
    }
    func testRenderedUpdatesStayQueuedUntilRotationFinishes() {
        let store = makeStore()
        let liveItem = makeItem(id: "live-during-rotation")
        let historyItem = makeItem(id: "history-during-rotation")
        store.setRenderedUpdatesDeferred(true)
        store.appendItems([liveItem], retainingLimit: 20)
        store.flushPendingLiveItems()
        store.prependHistoryItems([historyItem], retainingLimit: 20)
        store.updatePlaybackTime(4.2)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.chatItems.isEmpty)
        XCTAssertEqual(store.playbackTime, 0)
        store.setRenderedUpdatesDeferred(false)
        XCTAssertEqual(store.items, [liveItem])
        XCTAssertEqual(store.chatItems, [historyItem, liveItem])
        XCTAssertEqual(store.playbackTime, 4.2, accuracy: 0.001)
    }
    func testLiveItemsFlushAutomaticallyAfterTheBatchWindow() async {
        let store = makeStore()
        store.appendItems([makeItem(id: "automatic")], retainingLimit: 20)
        XCTAssertTrue(store.items.isEmpty)
        try? await Task.sleep(nanoseconds: LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds + 200_000_000)
        XCTAssertEqual(store.items.map(\.id), ["automatic"])
        XCTAssertEqual(store.chatItems.map(\.id), ["automatic"])
    }
    func testHistoryFailureIsExposedWithoutChangingTheLiveConnectionState() {
        let store = makeStore()
        store.updateConnectionState(phase: .receiving, error: nil)
        store.recordHistoryFailure("Empty response")
        XCTAssertFalse(store.isLoadingHistory)
        XCTAssertEqual(store.historyError, "Empty response")
        XCTAssertEqual(store.connectionPhase, .receiving)
    }
    func testOverlayStateDefersRenderedItemsUntilRotationFinishes() async {
        let store = makeStore()
        let rotationState = LiveRotationSurfaceAlignmentState()
        let overlayState = LiveDanmakuOverlayState(store: store, rotationState: rotationState)
        overlayState.setUpdatesDeferred(true)
        store.appendItems([makeItem(id: "deferred-overlay")], retainingLimit: 20)
        store.flushPendingLiveItems()
        await Task.yield()
        await Task.yield()
        XCTAssertTrue(overlayState.snapshot.items.isEmpty)
        XCTAssertEqual(rotationState.snapshot.overlayDeferredCount, 1)
        overlayState.setUpdatesDeferred(false)
        XCTAssertEqual(overlayState.snapshot.items.map(\.id), ["deferred-overlay"])
        XCTAssertEqual(rotationState.snapshot.overlayFlushCount, 1)
    }
    func testChatStateDefersListMutationUntilRotationFinishes() async {
        let store = makeStore()
        let rotationState = LiveRotationSurfaceAlignmentState()
        let chatState = LiveRoomChatTimelineState(store: store, rotationState: rotationState)
        chatState.setUpdatesDeferred(true)
        store.appendItems([makeItem(id: "deferred-chat")], retainingLimit: 20)
        store.flushPendingLiveItems()
        await Task.yield()
        await Task.yield()
        XCTAssertTrue(chatState.snapshot.items.isEmpty)
        XCTAssertEqual(rotationState.snapshot.chatDeferredCount, 1)
        chatState.setUpdatesDeferred(false)
        XCTAssertEqual(chatState.snapshot.items.map(\.id), ["deferred-chat"])
        XCTAssertEqual(rotationState.snapshot.chatFlushCount, 1)
    }
    func testRotationGateHoldsAutomaticBatchesForBothArrivalOrders() async {
        for queuesBeforeRotation in [false, true] {
            let store = makeStore()
            let item = makeItem(id: "held")
            if queuesBeforeRotation { store.appendItems([item], retainingLimit: 20) }
            store.setRenderedUpdatesDeferred(true)
            if !queuesBeforeRotation { store.appendItems([item], retainingLimit: 20) }
            try? await Task.sleep(nanoseconds: LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds + 200_000_000)
            XCTAssertTrue(store.items.isEmpty)
            XCTAssertTrue(store.chatItems.isEmpty)
            XCTAssertEqual(store.itemsRevision, 0)
            XCTAssertEqual(store.chatItemsRevision, 0)
            XCTAssertEqual(store.queuedLiveItemCount, 1)
            store.setRenderedUpdatesDeferred(false)
            XCTAssertEqual(store.items, [item])
            XCTAssertEqual(store.itemsRevision, 1)
            try? await Task.sleep(nanoseconds: LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds + 200_000_000)
            XCTAssertEqual(store.itemsRevision, 1, "Resuming must not leave a second scheduled flush")
        }
    }
    func testDeferredQueuesStayBoundedAndResumeWithRetainedItems() {
        let store = makeStore()
        store.setRenderedUpdatesDeferred(true)
        for index in 0..<100 {
            store.appendItems([makeItem(id: "live-\(index)")], retainingLimit: 3)
            store.prependHistoryItems([makeItem(id: "history-\(index)")], retainingLimit: 3)
            XCTAssertLessThanOrEqual(store.queuedLiveItemCount, 3)
            XCTAssertLessThanOrEqual(store.queuedHistoryItemCount, 3)
        }
        store.setRenderedUpdatesDeferred(false)
        XCTAssertEqual(store.items.map(\.id), ["live-97", "live-98", "live-99"])
        XCTAssertEqual(store.chatItems.map(\.id), ["history-0", "history-1", "history-2"])
        XCTAssertEqual(store.queuedLiveItemCount, 0)
        XCTAssertEqual(store.queuedHistoryItemCount, 0)
    }
    func testAutomaticBatchUsesLatestRetentionBudget() async {
        let store = makeStore()
        store.appendItems([makeItem(id: "already-rendered")], retainingLimit: 20)
        store.flushPendingLiveItems()
        store.appendItems([makeItem(id: "old")], retainingLimit: 20)
        store.appendItems([makeItem(id: "latest")], retainingLimit: 1)
        try? await Task.sleep(nanoseconds: LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds + 200_000_000)
        XCTAssertEqual(store.items.map(\.id), ["latest"])
        XCTAssertEqual(store.chatItems.map(\.id), ["latest"])
    }
    func testClearDuringRotationDiscardsAllDeferredPublications() async {
        let store = makeStore()
        store.appendItems([makeItem(id: "pending")], retainingLimit: 20)
        store.setRenderedUpdatesDeferred(true)
        store.prependHistoryItems([makeItem(id: "history")], retainingLimit: 20)
        store.updatePlaybackTime(12)
        store.clearItems()
        store.setRenderedUpdatesDeferred(false)
        try? await Task.sleep(nanoseconds: LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds + 200_000_000)
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(store.chatItems.isEmpty)
        XCTAssertEqual(store.playbackTime, 0)
        XCTAssertEqual(store.itemsRevision, 0)
        XCTAssertEqual(store.chatItemsRevision, 0)
    }
    func testClearOverlayItemsPreservesChatHistoryWhileClearingVideoOverlay() {
        let store = makeStore()
        store.prependHistoryItems([makeItem(id: "history")], retainingLimit: 20)
        store.appendItems([makeItem(id: "live")], retainingLimit: 20)
        store.flushPendingLiveItems()
        XCTAssertEqual(store.items.map(\.id), ["live"])
        XCTAssertEqual(store.chatItems.map(\.id), ["history", "live"])
        store.clearOverlayItems()
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertEqual(store.chatItems.map(\.id), ["history", "live"])
    }
    func testLiveDanmakuCanvasUsesFullPlayerAreaWithoutLetterboxCropping() {
        let landscapePadding = LiveDanmakuCanvasPolicy.outerPadding(
            in: CGSize(width: 852, height: 393), videoAspectRatio: 16.0 / 9.0)
        XCTAssertEqual(landscapePadding, EdgeInsets())

        let duoPadding = LiveDanmakuCanvasPolicy.outerPadding(
            in: CGSize(width: 951, height: 669), videoAspectRatio: 16.0 / 9.0)
        XCTAssertEqual(duoPadding, EdgeInsets())

        let portraitStreamPadding = LiveDanmakuCanvasPolicy.outerPadding(
            in: CGSize(width: 852, height: 393), videoAspectRatio: 9.0 / 16.0)
        XCTAssertEqual(portraitStreamPadding, EdgeInsets())

        let landscapeInsets = LiveDanmakuCanvasPolicy.insets(usesLandscapeChrome: true)
        XCTAssertEqual(landscapeInsets.top, 0)
        XCTAssertEqual(landscapeInsets.bottom, 84)

        let portraitInsets = LiveDanmakuCanvasPolicy.insets(usesLandscapeChrome: false)
        XCTAssertEqual(portraitInsets.top, 8)
        XCTAssertEqual(portraitInsets.bottom, 54)
    }
    private func makeStore() -> LiveDanmakuRenderStore {
        LiveDanmakuRenderStore(
            isEnabled: true, settings: .default, diagnostics: LiveDanmakuDiagnosticSnapshot(roomID: 1))
    }
    private func makeItem(id: String) -> DanmakuItem {
        DanmakuItem(id: id, time: 0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "test")
    }
}
