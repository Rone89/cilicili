import Combine
import Foundation
import XCTest

@testable import bili

@MainActor final class PhaseTwelveHLSStreamingAndViewFanOutOptimizationTests: XCTestCase {
    func testFMP4TimelineNormalizerZeroCopyAndInPlacePatchesV0V1AndMalformedBoxes() {
        func appendBE32(_ value: UInt32, to data: inout Data) {
            var be = value.bigEndian
            withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
        }
        func appendBE64(_ value: UInt64, to data: inout Data) {
            var be = value.bigEndian
            withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
        }
        func makeBox(type: String, payload: Data) -> Data {
            var out = Data()
            appendBE32(UInt32(8 + payload.count), to: &out)
            out.append(contentsOf: type.utf8)
            out.append(payload)
            return out
        }
        func makeTFDTV0(baseTime: UInt32) -> Data {
            var payload = Data([0, 0, 0, 0])
            appendBE32(baseTime, to: &payload)
            return makeBox(type: "tfdt", payload: payload)
        }
        func makeTFDTV1(baseTime: UInt64) -> Data {
            var payload = Data([1, 0, 0, 0])
            appendBE64(baseTime, to: &payload)
            return makeBox(type: "tfdt", payload: payload)
        }
        func readBE32(_ data: Data, at offset: Int) -> UInt32 {
            (UInt32(data[offset]) << 24) | (UInt32(data[offset + 1]) << 16)
                | (UInt32(data[offset + 2]) << 8) | UInt32(data[offset + 3])
        }
        func readBE64(_ data: Data, at offset: Int) -> UInt64 {
            (UInt64(readBE32(data, at: offset)) << 32) | UInt64(readBE32(data, at: offset + 4))
        }

        // 1. Version 0 tfdt inside moof -> traf -> tfdt + mdat untouched
        let mdatPayload = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x11, 0x22, 0x33, 0x44])
        let mdat = makeBox(type: "mdat", payload: mdatPayload)
        let moofV0 = makeBox(type: "moof", payload: makeBox(type: "traf", payload: makeTFDTV0(baseTime: 90_000)))
        var segmentV0 = moofV0
        segmentV0.append(mdat)

        let resV0 = FMP4TimelineNormalizer.normalizedResult(segmentV0, subtractingBaseMediaDecodeTime: 30_000)
        XCTAssertTrue(resV0.didNormalizeTiming)
        XCTAssertEqual(resV0.data.count, segmentV0.count)
        // moof(8) + traf(8) + tfdt(8) + version/flags(4) = offset 28
        XCTAssertEqual(readBE32(resV0.data, at: 28), 60_000)
        XCTAssertEqual(resV0.data.suffix(mdat.count), mdat)

        // Underflow clamps to 0
        let resUnderflow = FMP4TimelineNormalizer.normalizedResult(segmentV0, subtractingBaseMediaDecodeTime: 120_000)
        XCTAssertTrue(resUnderflow.didNormalizeTiming)
        XCTAssertEqual(readBE32(resUnderflow.data, at: 28), 0)

        // Already-zero tfdt takes zero-copy fast path without mutation
        let zeroSegment = makeBox(type: "moof", payload: makeBox(type: "traf", payload: makeTFDTV0(baseTime: 0)))
        let resAlreadyZero = FMP4TimelineNormalizer.normalizedResult(zeroSegment, subtractingBaseMediaDecodeTime: 500)
        XCTAssertTrue(resAlreadyZero.didNormalizeTiming)
        XCTAssertEqual(resAlreadyZero.data, zeroSegment)

        // 2. Version 1 64-bit tfdt
        let largeBase: UInt64 = 0x0000_0002_0000_1234
        let segmentV1 = makeBox(type: "moof", payload: makeBox(type: "traf", payload: makeTFDTV1(baseTime: largeBase)))
        let resV1 = FMP4TimelineNormalizer.normalizedResult(segmentV1, subtractingBaseMediaDecodeTime: 0x1000)
        XCTAssertTrue(resV1.didNormalizeTiming)
        XCTAssertEqual(readBE64(resV1.data, at: 28), largeBase - 0x1000)

        // 3. No tfdt returns exact data and didNormalizeTiming == false
        let noTFDT = makeBox(type: "ftyp", payload: Data(repeating: 0x01, count: 16)) + mdat
        let resNoTFDT = FMP4TimelineNormalizer.normalizedResult(noTFDT, subtractingBaseMediaDecodeTime: 1_000)
        XCTAssertFalse(resNoTFDT.didNormalizeTiming)
        XCTAssertEqual(resNoTFDT.data, noTFDT)

        // 4. Malformed 64-bit extended box with UInt64.max size does not overflow or crash
        var malformed = makeBox(type: "free", payload: Data(repeating: 0, count: 8))
        appendBE32(1, to: &malformed)  // declaredSize == 1 -> 64-bit extended
        malformed.append(contentsOf: "moof".utf8)
        appendBE64(UInt64.max, to: &malformed)
        let resMalformed = FMP4TimelineNormalizer.normalizedResult(malformed, subtractingBaseMediaDecodeTime: 100)
        XCTAssertFalse(resMalformed.didNormalizeTiming)
        XCTAssertEqual(resMalformed.data, malformed)
    }

    func testHLSProxyRequestFastPathFallbackAndSingleBufferResponseHeaders() throws {
        // 1. Standard HTTP/1.1 GET with Range and zero-URLComponents fast path
        let rawGet = Data(
            "GET /media/v0/segment-12.m4s HTTP/1.1\r\nHost: 127.0.0.1:42424\r\nrAnGe:   bytes=1024-4095 \r\n\r\n".utf8)
        let getReq = try XCTUnwrap(HLSProxyRequest(data: rawGet))
        XCTAssertEqual(getReq.method, "GET")
        XCTAssertEqual(getReq.path, "/media/v0/segment-12.m4s")
        XCTAssertEqual(getReq.range, HTTPByteRange(start: 1024, endInclusive: 4095))
        XCTAssertFalse(getReq.shouldCloseConnection)

        // 2. Percent-encoded + query string path falls back cleanly to URLComponents and Connection: Close closes
        let rawHead = Data(
            "HEAD /media/v0/seg%201.m4s?token=abc#frag HTTP/1.1\r\nCONNECTION: Close\r\n\r\n".utf8)
        let headReq = try XCTUnwrap(HLSProxyRequest(data: rawHead))
        XCTAssertEqual(headReq.method, "HEAD")
        XCTAssertEqual(headReq.path, "/media/v0/seg 1.m4s")
        XCTAssertNil(headReq.range)
        XCTAssertTrue(headReq.shouldCloseConnection)

        // 3. HTTP/1.0 defaults to closing unless Connection: keep-alive is set
        let raw10Close = Data("GET /master.m3u8 HTTP/1.0\r\n\r\n".utf8)
        XCTAssertEqual(HLSProxyRequest(data: raw10Close)?.shouldCloseConnection, true)
        let raw10KeepAlive = Data("GET /master.m3u8 HTTP/1.0\r\nConnection: Keep-Alive\r\n\r\n".utf8)
        XCTAssertEqual(HLSProxyRequest(data: raw10KeepAlive)?.shouldCloseConnection, false)

        // 4. Single-buffer HLSProxyHTTPResponse.headerData exact format
        let response = HLSProxyHTTPResponse(
            statusLine: "HTTP/1.1 206 Partial Content",
            headers: [
                "Content-Type": "video/mp4",
                "Content-Length": "3072",
            ])
        let headerString = try XCTUnwrap(String(data: response.headerData, encoding: .utf8))
        XCTAssertTrue(headerString.hasPrefix("HTTP/1.1 206 Partial Content\r\n"))
        XCTAssertTrue(headerString.contains("Content-Type: video/mp4\r\n"))
        XCTAssertTrue(headerString.contains("Content-Length: 3072\r\n"))
        XCTAssertTrue(headerString.hasSuffix("\r\n\r\n"))
    }

    func testVideoRecommendationFilterPreNormalizedKeywordsMatchesCaseWidthDiacriticInsensitively() {
        func makeVideo(_ bvid: String, title: String) -> VideoItem {
            VideoItem(
                bvid: bvid, aid: nil, title: title, pic: nil, desc: nil, duration: 180, pubdate: nil, owner: nil,
                stat: VideoStat(view: 10_000, reply: nil, like: 500, coin: nil, favorite: nil), cid: nil, pages: nil,
                dimension: nil, isChargingExclusive: false)
        }
        let config = VideoRecommendationFilterConfiguration(
            minimumDurationSeconds: 0, minimumViewCount: 0, minimumLikeRatioPercent: 0,
            blockedKeywords: ["ＡＤ", "Spoiler", "Café"], appliesToRelatedVideos: true)
        XCTAssertEqual(config.normalizedBlockedKeywords.count, 3)

        let videos = [
            makeVideo("BV1", title: "最新 ad 推广实测"),
            makeVideo("BV2", title: "剧情 SPOILER 预警"),
            makeVideo("BV3", title: "周末探店 cafe 推荐"),
            makeVideo("BV4", title: "纯净科技评测视频"),
        ]
        let kept = VideoRecommendationFilter.filtered(videos, configuration: config, context: .feed)
        XCTAssertEqual(kept.map(\.bvid), ["BV4"])
    }

    func testSearchHotSearchesObserverIsolatesUnrelatedLibraryStoreChanges() {
        let suiteName = "PhaseTwelveSearchHotSearches.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LibraryStore(userDefaults: defaults)
        let observer = SearchHotSearchesObserver()
        XCTAssertEqual(observer.currentValue(in: store), true)

        var notifications = 0
        let cancellable = observer.objectWillChange.sink { notifications += 1 }
        defer { cancellable.cancel() }

        observer.bind(store)
        XCTAssertEqual(notifications, 0, "Binding should not trigger redundant initial SwiftUI invalidation")

        // Unrelated LibraryStore mutations must produce zero notifications
        store.setPreferredVideoQuality(80)
        store.setDanmakuEnabled(false)
        store.setCommentBodyCollapseLineLimit(4)
        XCTAssertEqual(notifications, 0)

        // Target property mutation updates cleanly
        store.setShowsHotSearches(false)
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(observer.currentValue(in: store), false)

        // Duplicate write produces zero extra notifications
        store.setShowsHotSearches(false)
        XCTAssertEqual(notifications, 1)

        // Toggling back notifies once
        store.setShowsHotSearches(true)
        XCTAssertEqual(notifications, 2)
        XCTAssertEqual(observer.currentValue(in: store), true)
    }

    func testDynamicCommentsRuntimeSettingsStoreTracksHitAreaFromInitAndIsolatesUnrelatedChanges() async {
        let suiteName = "PhaseTwelveDynamicCommentsSettings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LibraryStore(userDefaults: defaults)
        store.setDynamicCommentHitAreaVisualizationExperimentEnabled(true)

        let runtimeSettings = DynamicCommentsRuntimeSettingsStore(libraryStore: store)
        XCTAssertTrue(runtimeSettings.dynamicCommentHitAreaVisualizationExperimentEnabled)

        var notifications = 0
        let cancellable = runtimeSettings.objectWillChange.sink { notifications += 1 }
        defer { cancellable.cancel() }

        // Unrelated mutation should not change snapshot
        store.setShowsHotSearches(false)
        store.setPreferredVideoQuality(64)
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(notifications, 0)
        XCTAssertTrue(runtimeSettings.dynamicCommentHitAreaVisualizationExperimentEnabled)

        // Target mutation should update snapshot
        store.setDynamicCommentHitAreaVisualizationExperimentEnabled(false)
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(notifications, 1)
        XCTAssertFalse(runtimeSettings.dynamicCommentHitAreaVisualizationExperimentEnabled)
    }

    func testDynamicWaterfallHeadlineTextLazyPrecedenceMatchesContract() throws {
        // Video title takes precedence over top-level text and forwarded text
        let videoDynamicJSON = """
            {
              "id_str": "dyn-video-1",
              "type": "DYNAMIC_TYPE_AV",
              "modules": {
                "module_author": {"mid": 1, "name": "UP"},
                "module_dynamic": {
                  "desc": {"text": "动态正文次级文案"},
                  "major": {
                    "type": "MAJOR_TYPE_ARCHIVE",
                    "archive": {"bvid": "BV1test", "title": "  视频标题优先  "}
                  }
                }
              }
            }
            """
        let videoItem = try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(videoDynamicJSON.utf8))
        let videoDisplay = DynamicFeedCardDisplayModel(item: videoItem)
        XCTAssertEqual(
            DynamicWaterfallLayoutPlanner.headlineText(for: videoItem, display: videoDisplay), "视频标题优先")

        // Forwarded item with blank top-level text falls back to original text segments
        let forwardDynamicJSON = """
            {
              "id_str": "dyn-forward-1",
              "type": "DYNAMIC_TYPE_FORWARD",
              "modules": {
                "module_author": {"mid": 2, "name": "转发者"},
                "module_dynamic": {
                  "desc": {"text": "   "}
                }
              },
              "orig": {
                "id_str": "dyn-orig-1",
                "type": "DYNAMIC_TYPE_WORD",
                "modules": {
                  "module_author": {"mid": 3, "name": "原作者"},
                  "module_dynamic": {
                    "desc": {"text": "  原动态回退标题  "}
                  }
                }
              }
            }
            """
        let forwardItem = try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(forwardDynamicJSON.utf8))
        let forwardDisplay = DynamicFeedCardDisplayModel(item: forwardItem)
        XCTAssertEqual(
            DynamicWaterfallLayoutPlanner.headlineText(for: forwardItem, display: forwardDisplay), "原动态回退标题")
    }
}
