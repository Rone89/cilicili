import Combine
import CryptoKit
import Foundation
import XCTest

@testable import bili

@MainActor final class PhaseThirteenProtobufLiveWebSocketAndSubtitleOptimizationTests: XCTestCase {
    func testBiliProtoReaderZeroCopySubmessageAndUnframeDecodeNestedCommentsEndToEnd() throws {
        var nestedReply = BiliProtoWriter()
        nestedReply.appendVarint(field: 2, value: 9002)
        nestedReply.appendVarint(field: 6, value: 9001)
        nestedReply.appendMessage(field: 12) { content in
            content.appendString(field: 1, value: "子回复零拷贝验证")
        }
        nestedReply.appendMessage(field: 13) { member in
            member.appendVarint(field: 1, value: 88)
            member.appendString(field: 2, value: "子评论作者")
        }

        var rootReply = BiliProtoWriter()
        rootReply.appendMessage(field: 1, data: nestedReply.data)
        rootReply.appendVarint(field: 2, value: 9001)
        rootReply.appendVarint(field: 9, value: 42)
        rootReply.appendVarint(field: 11, value: 1)
        rootReply.appendMessage(field: 12) { content in
            content.appendString(field: 1, value: "主评论 [doge] @测试用户")
            content.appendMessage(field: 3) { entry in
                entry.appendString(field: 1, value: "[doge]")
                entry.appendMessage(field: 2) { emote in
                    emote.appendVarint(field: 1, value: 1)
                    emote.appendString(field: 2, value: "https://i0.hdslb.com/bfs/emote/doge.png")
                    emote.appendString(field: 8, value: "[doge]")
                }
            }
            content.appendMessage(field: 7) { entry in
                entry.appendString(field: 1, value: "测试用户")
                entry.appendVarint(field: 2, value: 666)
            }
            content.appendMessage(field: 9) { pic in
                pic.appendString(field: 1, value: "https://i0.hdslb.com/bfs/new_dyn/pic.jpg")
                pic.appendVarint(field: 2, value: 1200)
                pic.appendVarint(field: 3, value: 800)
            }
        }
        rootReply.appendMessage(field: 13) { member in
            member.appendVarint(field: 1, value: 77)
            member.appendString(field: 2, value: "主评论作者")
            member.appendVarint(field: 5, value: 6)
        }
        rootReply.appendMessage(field: 14) { control in
            control.appendVarint(field: 2, value: 1)  // upLike
            control.appendVarint(field: 12, value: 1)  // upTop
        }

        var mainList = BiliProtoWriter()
        mainList.appendMessage(field: 1) { cursor in
            cursor.appendString(field: 1, value: "cursor-next-1")
            cursor.appendVarint(field: 4, value: 0)
        }
        mainList.appendMessage(field: 2, data: rootReply.data)
        mainList.appendMessage(field: 3) { subject in
            subject.appendVarint(field: 1, value: 77)
            subject.appendVarint(field: 16, value: 123)
        }
        mainList.appendMessage(field: 20) { pagination in
            pagination.appendString(field: 1, value: "offset-token-abc")
        }

        let framed = BiliListenerPlaylistCodec.frame(mainList.data)
        let unframedSlice = try BiliListenerPlaylistCodec.unframe(framed)
        XCTAssertEqual(unframedSlice, mainList.data)

        // Decode directly from the zero-copy Data slice (non-zero startIndex == 5!)
        XCTAssertEqual(unframedSlice.startIndex, 5)
        let page = try BiliReplyMainListCodec.decodePage(unframedSlice)
        XCTAssertEqual(page.cursor?.next, "cursor-next-1")
        XCTAssertEqual(page.cursor?.nextOffset, "offset-token-abc")
        XCTAssertEqual(page.page?.count, 123)
        XCTAssertEqual(page.replies?.count, 1)

        let root = try XCTUnwrap(page.replies?.first)
        XCTAssertEqual(root.rpid, 9001)
        XCTAssertEqual(root.like, 42)
        XCTAssertTrue(root.isUpLiked)
        XCTAssertTrue(root.isPinned)
        XCTAssertEqual(root.member?.uname, "主评论作者")
        XCTAssertEqual(root.member?.levelInfo?.currentLevel, 6)
        XCTAssertEqual(root.content?.message, "主评论 [doge] @测试用户")
        XCTAssertEqual(root.content?.emotes["[doge]"]?.url, "https://i0.hdslb.com/bfs/emote/doge.png")
        XCTAssertEqual(root.content?.mentions.first?.mid, 666)
        XCTAssertEqual(root.content?.pictures.first?.width, 1200)
        XCTAssertEqual(root.replies?.count, 1)
        XCTAssertEqual(root.replies?.first?.rpid, 9002)
        XCTAssertEqual(root.replies?.first?.content?.message, "子回复零拷贝验证")

        // Truncated/overflow length-delimited field fails safely without crashing
        let malformed = Data([0x0A, 0xFF, 0xFF, 0xFF, 0xFF, 0x07])  // field 1 len=Int32.max
        var badReader = BiliProtoReader(data: malformed)
        _ = try badReader.readKey()
        XCTAssertThrowsError(try badReader.readSubmessage())
    }

    func testLiveDanmakuRawWebSocketReceiveBufferZeroCopyUnmaskAndCursorCompaction() async throws {
        func encodeWSFrame(opcode: UInt8, payload: Data, maskKey: (UInt8, UInt8, UInt8, UInt8)? = nil) -> Data {
            var frame = Data()
            frame.append(0x80 | (opcode & 0x0F))
            let maskBit: UInt8 = maskKey != nil ? 0x80 : 0x00
            if payload.count <= 125 {
                frame.append(maskBit | UInt8(payload.count))
            } else {
                frame.append(maskBit | 126)
                frame.append(UInt8((payload.count >> 8) & 0xFF))
                frame.append(UInt8(payload.count & 0xFF))
            }
            if let mask = maskKey {
                let key = [mask.0, mask.1, mask.2, mask.3]
                frame.append(contentsOf: key)
                for (idx, byte) in payload.enumerated() {
                    frame.append(byte ^ key[idx & 3])
                }
            } else {
                frame.append(payload)
            }
            return frame
        }

        let buffer = LiveDanmakuRawWebSocketReceiveBuffer()
        let handshake = Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n\r\n".utf8)
        let smallPayload = Data("hello-live".utf8)
        // Non-multiple-of-4 length (11 bytes) tests both 4-byte unrolled loop & tail bytes
        let maskedPayload = Data("masked-11b!".utf8)
        let extendedPayload = Data(repeating: 0x5A, count: 300)
        // Large batch (> 8192 bytes) to exercise readOffset cursor compaction
        let largePayload = Data(repeating: 0x33, count: 9_000)
        let trailingPayload = Data("after-compact".utf8)

        var stream = Data()
        stream.append(handshake)
        stream.append(encodeWSFrame(opcode: 0x2, payload: smallPayload))
        stream.append(encodeWSFrame(opcode: 0x2, payload: maskedPayload, maskKey: (0x12, 0x34, 0x56, 0x78)))
        stream.append(encodeWSFrame(opcode: 0x2, payload: extendedPayload, maskKey: (0xAB, 0xCD, 0xEF, 0x01)))
        stream.append(encodeWSFrame(opcode: 0x2, payload: largePayload))
        stream.append(encodeWSFrame(opcode: 0x1, payload: trailingPayload))
        await buffer.append(stream)

        let parsedHandshake = await buffer.takeHandshakeResponse()
        XCTAssertEqual(parsedHandshake, handshake)

        let rawF1 = await buffer.takeFrame()
        let f1 = try XCTUnwrap(rawF1)
        XCTAssertEqual(f1.opcode, 0x2)
        XCTAssertEqual(f1.payload, smallPayload)

        let rawF2 = await buffer.takeFrame()
        let f2 = try XCTUnwrap(rawF2)
        XCTAssertEqual(f2.opcode, 0x2)
        XCTAssertEqual(f2.payload, maskedPayload)

        let rawF3 = await buffer.takeFrame()
        let f3 = try XCTUnwrap(rawF3)
        XCTAssertEqual(f3.opcode, 0x2)
        XCTAssertEqual(f3.payload, extendedPayload)

        let rawF4 = await buffer.takeFrame()
        let f4 = try XCTUnwrap(rawF4)
        XCTAssertEqual(f4.payload, largePayload)

        let rawF5 = await buffer.takeFrame()
        let f5 = try XCTUnwrap(rawF5)
        XCTAssertEqual(f5.opcode, 0x1)
        XCTAssertEqual(f5.payload, trailingPayload)

        let empty = await buffer.takeFrame()
        XCTAssertNil(empty)

        // Verify DANMU_MSG with empty "{}" emote metadata parses cleanly under fast guard
        let danmuJSON = """
            {"cmd":"DANMU_MSG","info":[[0,1,25,16777215,0,0,0,"",0,0,0,"",0,"{}",{},{}],"实时弹幕测试",[101,"观众A"]]}
            """
        let packet = LiveDanmakuService.encodePacketForTesting(operation: 5, version: 0, body: Data(danmuJSON.utf8))
        let parsed = LiveDanmakuService.parseWebSocketFrame(packet, roomID: 12345, startDate: Date())
        XCTAssertEqual(parsed.items.count, 1)
        XCTAssertEqual(parsed.items.first?.text, "实时弹幕测试")
        XCTAssertEqual(parsed.items.first?.senderName, "观众A")
        XCTAssertTrue(parsed.items.first?.inlineEmotes.isEmpty == true)
    }

    func testVideoDetailSubtitleStoreO1CursorHandlesSequentialGapsAndSeeks() {
        let store = VideoDetailSubtitleStore()
        // 200 cues: [2.0, 3.5), [4.0, 5.5), [6.0, 7.5), ... (0.5s gap between every cue)
        let cues: [VideoSubtitleCue] = (0..<200).map { i in
            let from = Double(i) * 2.0 + 2.0
            return VideoSubtitleCue(from: from, to: from + 1.5, content: "字幕-\(i)")
        }
        store.setSelectedLan("zh")
        store.storeCues(cues, for: "zh")

        // Before first cue
        store.updateCurrentCue(at: 0.5)
        XCTAssertNil(store.currentCue)

        // Steady-state forward ticks + gap + sequential advance
        store.updateCurrentCue(at: 2.0)
        XCTAssertEqual(store.currentCue?.content, "字幕-0")
        store.updateCurrentCue(at: 2.75)
        XCTAssertEqual(store.currentCue?.content, "字幕-0")
        store.updateCurrentCue(at: 3.7)  // inter-cue gap
        XCTAssertNil(store.currentCue)
        store.updateCurrentCue(at: 4.1)  // O(1) sequential advance to cue 1
        XCTAssertEqual(store.currentCue?.content, "字幕-1")

        // Large forward seek to cue 150
        store.updateCurrentCue(at: 302.5)
        XCTAssertEqual(store.currentCue?.content, "字幕-150")
        // Sequential advance to 151
        store.updateCurrentCue(at: 304.2)
        XCTAssertEqual(store.currentCue?.content, "字幕-151")

        // Backward seek to cue 20, then to gap before cue 20, then before cue 0
        store.updateCurrentCue(at: 42.3)
        XCTAssertEqual(store.currentCue?.content, "字幕-20")
        store.updateCurrentCue(at: 41.8)  // gap between cue 19 (40.0..41.5) and cue 20 (42.0..43.5)
        XCTAssertNil(store.currentCue)
        store.updateCurrentCue(at: 42.1)  // O(1) advance back into cue 20
        XCTAssertEqual(store.currentCue?.content, "字幕-20")
        store.updateCurrentCue(at: 0.1)
        XCTAssertNil(store.currentCue)

        // Past last cue
        store.updateCurrentCue(at: 999.0)
        XCTAssertNil(store.currentCue)

        // Switching language resets active cache cleanly
        store.storeCues([VideoSubtitleCue(from: 0, to: 10, content: "EN-0")], for: "en")
        store.setSelectedLan("en")
        store.updateCurrentCue(at: 5.0)
        XCTAssertEqual(store.currentCue?.content, "EN-0")
    }

    func testWatchLaterRevisionObserverIsolatesUnrelatedLibraryStoreChanges() {
        let suiteName = "PhaseThirteenWatchLaterObserver.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LibraryStore(userDefaults: defaults)
        let observer = WatchLaterRevisionObserver()
        let initial = observer.currentRevision(in: store)

        var notifications = 0
        let cancellable = observer.objectWillChange.sink { notifications += 1 }
        defer { cancellable.cancel() }

        observer.bind(store)
        XCTAssertEqual(notifications, 0)

        // Unrelated settings AND favorite-only revisions must NOT notify WatchLaterRevisionObserver
        store.setPreferredVideoQuality(80)
        store.setShowsHotSearches(false)
        store.recordAccountLibraryChange(purpose: .interaction)
        XCTAssertEqual(notifications, 0)
        XCTAssertEqual(observer.currentRevision(in: store), initial)

        // Watch-later revision increments cleanly and triggers exactly 1 notification
        store.recordAccountLibraryChange(purpose: .historyRead)
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(observer.currentRevision(in: store), initial + 1)
    }

    func testBiliFormattersLowercaseHexAndStableHexTokenMatchReference() {
        XCTAssertEqual(BiliFormatters.lowercaseHex([UInt8]()), "")
        XCTAssertEqual(BiliFormatters.lowercaseHex([UInt8]([0x00, 0x0A, 0x7F, 0xFF])), "000a7fff")

        let input = Data("ccswift-phase13".utf8)
        let sha = SHA256.hash(data: input)
        let referenceSHA = sha.map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(BiliFormatters.lowercaseHex(sha), referenceSHA)

        XCTAssertEqual(BiliAPIClient.stableHexToken(seed: "", length: 16), "0123456789abcdef")
        XCTAssertEqual(BiliAPIClient.stableHexToken(seed: "AB", length: 8), "41424142")
        XCTAssertEqual(BiliAPIClient.stableHexToken(seed: "0123456789abcdef", length: 10), "3031323334")
    }
}
