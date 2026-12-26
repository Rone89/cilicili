import Foundation
import XCTest

@testable import bili

final class PhaseFivePlaybackAndCommentAccelerationTests: XCTestCase {
    func testHLSBridgeTrackCanonicalIdentityUnifiesBilibiliCDNsAndRebindsSources() throws {
        let aliURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorali.bilivideo.com/upgcxcode/12/34/998877665/998877665-1-30080.m4s?deadline=1700000100&sign=old")
        )
        let cosURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/998877665/998877665-1-30080.m4s?deadline=1700099999&sign=new")
        )
        let hwURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/12/34/998877665/998877665-1-30080.m4s?sign=backup")
        )
        let customA = try XCTUnwrap(URL(string: "https://custom-a.example.invalid/stream/998877665-1-30080.m4s?sig=1"))
        let customB = try XCTUnwrap(URL(string: "https://custom-b.example.invalid/stream/998877665-1-30080.m4s?sig=2"))

        let aliTrack = HLSBridgeTrack(url: aliURL, fallbackURLs: [hwURL], stream: nil, mediaType: .video)
        let cosTrack = HLSBridgeTrack(url: cosURL, fallbackURLs: [aliURL], stream: nil, mediaType: .video)
        let customTrackA = HLSBridgeTrack(url: customA, fallbackURLs: [], stream: nil, mediaType: .video)
        let customTrackB = HLSBridgeTrack(url: customB, fallbackURLs: [], stream: nil, mediaType: .video)

        XCTAssertEqual(aliTrack.canonicalMediaCacheIdentity, cosTrack.canonicalMediaCacheIdentity)
        XCTAssertNotEqual(aliTrack.cacheIdentity, cosTrack.cacheIdentity)
        XCTAssertNotEqual(customTrackA.canonicalMediaCacheIdentity, customTrackB.canonicalMediaCacheIdentity)

        let initBytes = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70])
        let ref = SIDXParser.Reference(
            range: HTTPByteRange(start: 2048, endInclusive: 8191),
            duration: 4.0, startTime: 0, startTimeTicks: 0, timescale: 90_000)
        let originalRendition = HLSRendition(
            sourceURL: aliURL, fallbackSourceURLs: [hwURL], mediaType: .video, quality: 80,
            initialization: HTTPByteRange(start: 0, endInclusive: 1023), initializationData: initBytes,
            references: [ref], targetDuration: 4.0, bandwidth: 2_500_000, codec: "hvc1.1.6.L120.B0",
            mediaTimeOffset: 0.04, baseMediaDecodeTimeOffsetTicks: 3_600, dynamicRange: .sdr,
            dolbyVisionConfiguration: nil, videoColorInformation: nil, hlsBaseLayerCodec: nil,
            dimensions: CGSize(width: 1920, height: 1080), frameRate: 60)

        let rebound = originalRendition.rebindingSources(url: cosURL, fallbackURLs: [hwURL, aliURL])
        XCTAssertEqual(rebound.sourceURL, cosURL)
        XCTAssertEqual(rebound.fallbackSourceURLs, [hwURL, aliURL])
        XCTAssertEqual(rebound.initializationData, initBytes)
        XCTAssertEqual(rebound.references.count, 1)
        XCTAssertEqual(rebound.mediaTimeOffset, 0.04)
        XCTAssertEqual(rebound.codec, "hvc1.1.6.L120.B0")
    }

    func testCommentFirstPageCacheProvidesSubMillisecondHitsSortIsolationTTLAndInvalidation() throws {
        let cache = BiliCommentFirstPageCache(ttl: 90, maxEntries: 3)
        let viewer = BiliCommentFirstPageCache.Viewer(
            playbackMID: 1, interactionMID: 1, playbackVersion: 1, interactionVersion: 1, guest: false)
        let hotPage = try JSONDecoder.bili.decode(
            CommentPage.self,
            from: Data(#"{"replies":[{"rpid":101,"like":42,"content":{"message":"热评"}}]}"#.utf8))
        let timePage = try JSONDecoder.bili.decode(
            CommentPage.self,
            from: Data(#"{"replies":[{"rpid":202,"like":1,"content":{"message":"最新"}}]}"#.utf8))

        let start: TimeInterval = 5_000
        cache.store(hotPage, oid: "10001", type: 1, sort: .hot, viewer: viewer, now: start)
        cache.store(timePage, oid: "10001", type: 1, sort: .time, viewer: viewer, now: start)

        let benchStart = CFAbsoluteTimeGetCurrent()
        for _ in 0..<500 {
            let hit = cache.page(oid: "10001", type: 1, sort: .hot, viewer: viewer, now: start + 10)
            XCTAssertEqual(hit?.replies?.first?.rpid, 101)
        }
        let averageMs = ((CFAbsoluteTimeGetCurrent() - benchStart) * 1_000) / 500.0
        XCTAssertLessThan(averageMs, 0.2, "Comment first-page cache hit averaged \(averageMs) ms")

        XCTAssertEqual(cache.page(oid: "10001", type: 1, sort: .time, viewer: viewer, now: start + 10)?.replies?.first?.rpid, 202)
        XCTAssertNil(cache.page(oid: "10001", type: 1, sort: .hot, viewer: viewer, now: start + 91))

        cache.store(hotPage, oid: "10001", type: 1, sort: .hot, viewer: viewer, now: start)
        cache.store(hotPage, oid: "10002", type: 1, sort: .hot, viewer: viewer, now: start)
        cache.invalidate(oid: "10001", type: 1)
        XCTAssertNil(cache.page(oid: "10001", type: 1, sort: .hot, viewer: viewer, now: start + 5))
        XCTAssertNil(cache.page(oid: "10001", type: 1, sort: .time, viewer: viewer, now: start + 5))
        XCTAssertNotNil(cache.page(oid: "10002", type: 1, sort: .hot, viewer: viewer, now: start + 5))
    }

    func testCommentFirstPageSeparatesViewersAndInvalidatesAllCopies() {
        let cache = BiliCommentFirstPageCache()
        let viewers = [
            (1, 1, 1, 1, false), (2, 1, 1, 1, false), (1, 2, 1, 1, false),
            (1, 1, 2, 1, false), (1, 1, 1, 2, false), (1, 1, 1, 1, true),
        ].map { BiliCommentFirstPageCache.Viewer(
            playbackMID: $0.0, interactionMID: $0.1, playbackVersion: $0.2, interactionVersion: $0.3, guest: $0.4) }
        for viewer in viewers {
            XCTAssertNil(cache.page(oid: "123", type: 1, sort: .hot, viewer: viewer))
            cache.store(CommentPage(replies: [], topReplies: [], cursor: nil),
                oid: "123", type: 1, sort: .hot, viewer: viewer)
        }
        XCTAssertEqual(cache.count, viewers.count)
        cache.invalidate(oid: "123", type: 1)
        XCTAssertEqual(cache.count, 0)
    }

    func testFastScrollResumeAndSessionConnectionBudgetsAreUpgraded() {
        XCTAssertEqual(FastScrollImageLoadSuppression.resumeDelayNanoseconds, 40_000_000)
        XCTAssertEqual(BiliURLSessionFactory.makeAPIConfiguration().httpMaximumConnectionsPerHost, 10)
        XCTAssertEqual(BiliURLSessionFactory.makePlaybackDataConfiguration().httpMaximumConnectionsPerHost, 10)
    }
}
