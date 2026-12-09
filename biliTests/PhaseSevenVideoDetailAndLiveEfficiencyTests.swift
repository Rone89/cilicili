import Combine
import Foundation
import XCTest

@testable import bili

final class PhaseSevenVideoDetailAndLiveEfficiencyTests: XCTestCase {
    func testVideoDetailSubtitleLayerSkipsPlaybackClockWhenNoSubtitleTrackSelected() {
        XCTAssertFalse(VideoDetailPlayerSurfaceSubtitleLayer.shouldObservePlaybackClock(selectedLan: nil))
        XCTAssertFalse(VideoDetailPlayerSurfaceSubtitleLayer.shouldObservePlaybackClock(selectedLan: ""))
        XCTAssertTrue(VideoDetailPlayerSurfaceSubtitleLayer.shouldObservePlaybackClock(selectedLan: "zh-CN"))
    }

    @MainActor
    func testLiveDanmakuRenderStoreCoalescesObjectWillChangeEmissionsAndChatSnapshotComparesByRevision() {
        let store = LiveDanmakuRenderStore(
            isEnabled: true, settings: .default, diagnostics: LiveDanmakuDiagnosticSnapshot(roomID: 42))
        var emissionCount = 0
        let cancellable = store.objectWillChange.sink { _ in emissionCount += 1 }
        defer { cancellable.cancel() }

        let item1 = DanmakuItem(id: "live-p7-1", time: 1.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "第一条")
        let item2 = DanmakuItem(id: "live-p7-2", time: 1.1, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "第二条")
        store.appendItems([item1, item2], retainingLimit: 20)
        XCTAssertEqual(emissionCount, 0, "合批窗口内入队不应提前触发 objectWillChange")

        store.flushPendingLiveItems()
        XCTAssertEqual(store.items, [item1, item2])
        XCTAssertEqual(store.chatItems, [item1, item2])
        XCTAssertEqual(store.itemsRevision, 1)
        XCTAssertEqual(store.chatItemsRevision, 1)
        XCTAssertEqual(emissionCount, 2, "应仅由 itemsRevision 与 chatItemsRevision 触发 2 次通知而非 4 次")

        let snapA = LiveRoomChatTimelineSnapshot(store: store)
        var snapSameRevision = snapA
        snapSameRevision.items = []
        XCTAssertEqual(snapA, snapSameRevision, "相同 itemsRevision 与状态时应按 O(1) 判定相等")

        store.appendItems(
            [DanmakuItem(id: "live-p7-3", time: 2.0, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "第三条")],
            retainingLimit: 20)
        store.flushPendingLiveItems()
        let snapB = LiveRoomChatTimelineSnapshot(store: store)
        XCTAssertNotEqual(snapA, snapB, "revision 递增后快照应判定变化")
    }

    func testLiveDanmakuServiceZeroCopyMultiPacketParsingAndBatchedDiagnostics() throws {
        let authReplyBody = Data(#"{"code":0}"#.utf8)
        let authPacket = LiveDanmakuService.encodePacketForTesting(operation: 8, version: 1, body: authReplyBody)

        func makeDanmuPacket(text: String, user: String) throws -> Data {
            let json: [String: Any] = [
                "cmd": "DANMU_MSG",
                "info": [[0, 1, 25, 0xFFFFFF] as [Any], text, [1001, user] as [Any]] as [Any],
            ]
            let body = try JSONSerialization.data(withJSONObject: json)
            return LiveDanmakuService.encodePacketForTesting(operation: 5, version: 0, body: body)
        }

        var combined = Data([0xAA, 0xBB])
        combined.append(authPacket)
        combined.append(try makeDanmuPacket(text: "弹幕A", user: "用户1"))
        combined.append(try makeDanmuPacket(text: "弹幕B", user: "用户2"))
        combined.append(try makeDanmuPacket(text: "弹幕C", user: "用户3"))
        // Slice with non-zero startIndex to verify zero-copy Data slicing handles baseIndex safely.
        let slicedFrame = combined.dropFirst(2)
        XCTAssertEqual(slicedFrame.startIndex, 2)

        let parsed = LiveDanmakuService.parseWebSocketFrame(slicedFrame, roomID: 777, startDate: .distantPast)
        XCTAssertTrue(parsed.sawAuthReply)
        XCTAssertEqual(parsed.danmakuParsedCount, 3)
        XCTAssertEqual(parsed.items.map(\.text), ["弹幕A", "弹幕B", "弹幕C"])
        XCTAssertEqual(parsed.items.map(\.senderName), ["用户1", "用户2", "用户3"])

        var diag = LiveDanmakuDiagnosticSnapshot(roomID: 777)
        diag.apply(.messageReceived)
        diag.apply(.danmakuParsedBatch(count: parsed.danmakuParsedCount))
        diag.apply(.itemsDelivered(count: parsed.items.count))
        XCTAssertEqual(diag.danmakuCommandCount, 3)
        XCTAssertEqual(diag.deliveredItemCount, 3)
        XCTAssertEqual(diag.phase, .rendering)
    }

    func testLivePlaybackPolicyAdaptsBatchWindowAndClockCadenceUnderPowerConstraint() {
        XCTAssertEqual(LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds(isPowerConstrained: false), 150_000_000)
        XCTAssertEqual(LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds(isPowerConstrained: true), 320_000_000)

        XCTAssertEqual(
            LivePlaybackPolicy.liveDanmakuClockIntervalNanoseconds(isPlaying: true, isPowerConstrained: false),
            6_000_000_000)
        XCTAssertEqual(
            LivePlaybackPolicy.liveDanmakuClockIntervalNanoseconds(isPlaying: true, isPowerConstrained: true),
            12_000_000_000)
        XCTAssertEqual(
            LivePlaybackPolicy.liveDanmakuClockIntervalNanoseconds(isPlaying: false, isPowerConstrained: false),
            12_000_000_000)
    }
}
