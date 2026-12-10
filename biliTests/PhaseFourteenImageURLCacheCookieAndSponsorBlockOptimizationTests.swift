import Foundation
import XCTest

@testable import bili

@MainActor final class PhaseFourteenImageURLCacheCookieAndSponsorBlockOptimizationTests: XCTestCase {
    func testBiliModelsImageURLZeroRegexIdentityAspectRatioPixelBucketAndHTMLStrip() {
        XCTAssertEqual("//i0.hdslb.com/a.jpg".normalizedBiliURL(), "https://i0.hdslb.com/a.jpg")
        XCTAssertEqual("http://i0.hdslb.com/a.jpg".normalizedBiliURL(), "https://i0.hdslb.com/a.jpg")
        XCTAssertEqual(
            "http://example.com/?next=http://foo.bar".normalizedBiliURL(),
            "https://example.com/?next=https://foo.bar")
        XCTAssertEqual("https://i0.hdslb.com/a.jpg".normalizedBiliURL(), "https://i0.hdslb.com/a.jpg")

        let i0 = "https://i0.hdslb.com/bfs/archive/pic.jpg@480w_270h.avif"
        let i1 = "https://i1.hdslb.com/bfs/archive/pic.jpg@480w_270h_90q.webp"
        let i2 = "https://i2.hdslb.com/bfs/archive/pic.jpg@480w_270h_60q.avif"
        XCTAssertEqual(i0.biliImageCacheIdentityURLString(), "https://i0.hdslb.com/bfs/archive/pic.jpg#crop-178#src-480")
        XCTAssertEqual(i0.biliImageCacheIdentityURLString(), i1.biliImageCacheIdentityURLString())
        XCTAssertEqual(i0.biliImageCacheIdentityURLString(), i2.biliImageCacheIdentityURLString())

        let fit0e = "https://i1.hdslb.com/bfs/archive/pic.jpg@480w_270h_0e.webp"
        XCTAssertEqual(
            fit0e.biliImageCacheIdentityURLString(),
            "https://i0.hdslb.com/bfs/archive/pic.jpg#fit@480w_270h_0e.webp")

        let widthOnly = "https://i0.hdslb.com/bfs/archive/pic.jpg@640w.avif"
        XCTAssertEqual(widthOnly.biliImageCacheIdentityURLString(), "https://i0.hdslb.com/bfs/archive/pic.jpg#fit#src-640")
        XCTAssertEqual(widthOnly.biliImageURLPixelBucket, 640)
        XCTAssertNil(widthOnly.biliImageURLAspectRatio)

        let legacy = "https://i0.hdslb.com/bfs/archive/pic.jpg?imageView2/2/w/480/h/270/format/webp"
        XCTAssertEqual(legacy.biliImageCacheIdentityURLString(), "https://i0.hdslb.com/bfs/archive/pic.jpg#crop-56#src-480")

        // Case-insensitive .GIF suffix check without full-string lowercased() copy
        XCTAssertTrue("https://i0.hdslb.com/bfs/new_dyn/ANIM.GIF".biliImageThumbnailURL(maxSide: 480).hasSuffix(".webp"))

        // Pure-Swift removingHTMLTags matches <[^>]+> identically
        XCTAssertEqual(#"<em class="keyword">Swift</em> 1 < 2 ok"#.removingHTMLTags(), "Swift 1 < 2 ok")
        XCTAssertEqual("a<>b".removingHTMLTags(), "a<>b")
        XCTAssertEqual(#"<em class="keyword">Swift</em> 1 < 2 <> ok"#.removingHTMLTags(), "Swift 1  ok")
        XCTAssertEqual("纯文本无标签".removingHTMLTags(), "纯文本无标签")
        XCTAssertEqual("unclosed <tag text".removingHTMLTags(), "unclosed <tag text")
    }

    func testRemoteImageCDNFailoverPolicyZeroURLComponentsFastPathAndFallback() throws {
        let u0 = try XCTUnwrap(URL(string: "https://i0.hdslb.com/bfs/archive/cover.jpg@480w_270h.avif?q=1"))
        XCTAssertTrue(RemoteImageCDNFailoverPolicy.isEligible(u0))
        let candidates0 = RemoteImageCDNFailoverPolicy.candidateURLs(for: u0)
        XCTAssertEqual(
            candidates0.map(\.absoluteString),
            [
                "https://i0.hdslb.com/bfs/archive/cover.jpg@480w_270h.avif?q=1",
                "https://i1.hdslb.com/bfs/archive/cover.jpg@480w_270h.avif?q=1",
                "https://i2.hdslb.com/bfs/archive/cover.jpg@480w_270h.avif?q=1",
            ])

        let u2 = try XCTUnwrap(URL(string: "https://i2.hdslb.com/bfs/face/avatar.jpg@96w_96h.avif"))
        let candidates2 = RemoteImageCDNFailoverPolicy.candidateURLs(for: u2)
        XCTAssertEqual(candidates2.count, 3)
        XCTAssertEqual(candidates2[0].host, "i0.hdslb.com")
        XCTAssertEqual(candidates2[1].host, "i1.hdslb.com")
        XCTAssertEqual(candidates2[2], u2)

        // Fallback path for non-standard scheme/casing
        let legacyHTTP = try XCTUnwrap(URL(string: "http://I1.HDSLB.COM/bfs/archive/a.jpg"))
        XCTAssertTrue(RemoteImageCDNFailoverPolicy.isEligible(legacyHTTP))
        XCTAssertEqual(RemoteImageCDNFailoverPolicy.candidateURLs(for: legacyHTTP).count, 3)

        let external = try XCTUnwrap(URL(string: "https://example.com/a.jpg"))
        XCTAssertFalse(RemoteImageCDNFailoverPolicy.isEligible(external))
        XCTAssertEqual(RemoteImageCDNFailoverPolicy.candidateURLs(for: external), [external])
    }

    func testBiliAPIClientCookieSinglePassAndCanonicalCacheURLStringZeroURLComponents() throws {
        let header = "  buvid3 = ABC-123 ; SESSDATA=token==with=eq ; empty= ; DedeUserID=424242 "
        XCTAssertEqual(BiliAPIClient.cookieValue(named: "buvid3", in: header), "ABC-123")
        XCTAssertEqual(BiliAPIClient.cookieValue(named: "SESSDATA", in: header), "token==with=eq")
        XCTAssertEqual(BiliAPIClient.cookieValue(named: "DedeUserID", in: header), "424242")
        XCTAssertNil(BiliAPIClient.cookieValue(named: "empty", in: header))
        XCTAssertNil(BiliAPIClient.cookieValue(named: "missing", in: header))

        // WBI canonicalization produces identical URL regardless of wts/w_rid and parameter order
        let wbi1 = try XCTUnwrap(
            URL(string: "https://api.bilibili.com/x/web-interface/view?cid=22&bvid=BV1xx&wts=1700000001&w_rid=aaa"))
        let wbi2 = try XCTUnwrap(
            URL(string: "https://api.bilibili.com/x/web-interface/view?w_rid=bbb&bvid=BV1xx&wts=1700000999&cid=22"))
        let expected = "https://api.bilibili.com/x/web-interface/view?bvid=BV1xx&cid=22"
        XCTAssertEqual(BiliAPIClient.canonicalCacheURLString(for: wbi1), expected)
        XCTAssertEqual(BiliAPIClient.canonicalCacheURLString(for: wbi2), expected)

        // Only wts/w_rid strips '?' completely
        let onlyWBI = try XCTUnwrap(URL(string: "https://api.bilibili.com/x/nav?wts=1&w_rid=abc#top"))
        XCTAssertEqual(BiliAPIClient.canonicalCacheURLString(for: onlyWBI), "https://api.bilibili.com/x/nav#top")

        // Percent-encoded fallback matches URLComponents
        let encoded = try XCTUnwrap(
            URL(string: "https://api.bilibili.com/x/search?keyword=hello%20world&wts=1&w_rid=xyz"))
        XCTAssertEqual(
            BiliAPIClient.canonicalCacheURLString(for: encoded),
            "https://api.bilibili.com/x/search?keyword=hello%20world")

        var req1 = URLRequest(url: wbi1)
        req1.setValue(header, forHTTPHeaderField: "Cookie")
        var req2 = URLRequest(url: wbi2)
        req2.setValue(header, forHTTPHeaderField: "Cookie")
        let key1 = try XCTUnwrap(BiliAPIClient.responseCacheKey(for: req1))
        let key2 = try XCTUnwrap(BiliAPIClient.responseCacheKey(for: req2))
        XCTAssertEqual(key1, key2)
        XCTAssertTrue(key1.contains("cookie:auth|mid:424242|buvid:ABC-123"))
    }

    func testPlayURLCacheExpirationPolicyAndAPIResponseCacheBVIDMatcherZeroURLComponents() async throws {
        // Test PlayURLCacheExpirationPolicy with decimal deadline + hex wstime + ms expire
        let playJSON = """
            {
              "dash": {
                "video": [
                  {
                    "id": 80,
                    "baseUrl": "https://cdn1.bilivideo.com/v.m4s?deadline=1800000500&trid=1",
                    "backupUrl": ["https://cdn2.bilivideo.com/v.m4s?wstime=6B49D200"]
                  }
                ],
                "audio": [
                  {
                    "id": 30280,
                    "baseUrl": "https://cdn3.bilivideo.com/a.m4s?expire=1800000200000"
                  }
                ]
              }
            }
            """
        let playData = try JSONDecoder.bili.decode(PlayURLData.self, from: Data(playJSON.utf8))
        let storedAt = Date(timeIntervalSince1970: 1_799_990_000)
        // Hex 0x6B49D200 == 1_800_000_000 (earliest of 1800000500, 1800000000, 1800000200)
        let expiry = PlayURLMediaExpiration.expirationDate(for: playData, storedAt: storedAt, fallbackTTL: 86_400)
        XCTAssertEqual(expiry.timeIntervalSince1970, 1_800_000_000 - PlayURLMediaExpiration.safetyMargin, accuracy: 0.5)

        // Test BiliAPIResponseMemoryCache BVID invalidation without URLComponents
        let cache = BiliAPIResponseMemoryCache()
        let policy = BiliAPIResponseCachePolicy(freshTTL: 60, staleTTL: 120)
        let matchingKey = "https://api.bilibili.com/x/web-interface/view?BVID=BV1Target&cid=1\nua:test"
        let otherKey = "https://api.bilibili.com/x/web-interface/view?bvid=BV1Other&cid=2\nua:test"
        await cache.store(Data("match".utf8), for: matchingKey, policy: policy)
        await cache.store(Data("other".utf8), for: otherKey, policy: policy)
        await cache.invalidate(bvid: "BV1Target")

        let matchLookup = await cache.freshData(for: matchingKey)
        let otherLookup = await cache.freshData(for: otherKey)
        XCTAssertNil(matchLookup)
        XCTAssertEqual(otherLookup, Data("other".utf8))
    }

    func testCommentTimestampLinkURLZeroURLComponentsRoundTrip() throws {
        let standardURL = try XCTUnwrap(BiliCommentTimestampExtractor.linkURL(seconds: 83, label: "01:23"))
        XCTAssertEqual(standardURL.absoluteString, "cilicili-comment-seek://jump?s=83&label=01:23")
        let parsedStandard = try XCTUnwrap(BiliCommentTimestampExtractor.parseLinkURL(standardURL))
        XCTAssertEqual(parsedStandard.seconds, 83)
        XCTAssertEqual(parsedStandard.label, "01:23")

        // Fallback path for non-ASCII / space label
        let specialURL = try XCTUnwrap(BiliCommentTimestampExtractor.linkURL(seconds: 3661, label: "空降 1:01:01"))
        let parsedSpecial = try XCTUnwrap(BiliCommentTimestampExtractor.parseLinkURL(specialURL))
        XCTAssertEqual(parsedSpecial.seconds, 3661)
        XCTAssertEqual(parsedSpecial.label, "空降 1:01:01")
    }

    func testLocalSponsorBlockDetectorSinglePassDanmakuCommentsAndSubtitles() {
        // 1. Danmaku: unsorted input with filler items + ad start cluster + jump cues + ad end
        var danmaku: [DanmakuItem] = (0..<200).map { i in
            DanmakuItem(id: "fill-\(i)", time: Double(i) * 1.5, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "哈哈哈好看\(i)")
        }
        danmaku.append(DanmakuItem(id: "jump2", time: 62, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "空降 02:00"))
        danmaku.append(DanmakuItem(id: "jump1", time: 60, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "指路 02:00"))
        danmaku.append(DanmakuItem(id: "start1", time: 58, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "猝不及防开始恰饭"))
        danmaku.append(DanmakuItem(id: "end1", time: 120, mode: 1, fontSize: 25, color: 0xFFFFFF, text: "欢迎回来"))

        let danmakuSegments = LocalSponsorBlockDetector.detectFromDanmaku(danmaku, duration: 300)
        XCTAssertEqual(danmakuSegments.count, 1)
        XCTAssertEqual(danmakuSegments.first?.category, SponsorBlockCategory.sponsor.rawValue)
        XCTAssertEqual(danmakuSegments.first?.startTime ?? -1, 58, accuracy: 0.5)
        XCTAssertEqual(danmakuSegments.first?.endTime ?? -1, 120, accuracy: 0.5)

        // 2. Comments: colon-free comments skipped fast; colon range comment detected cleanly
        let comments = [
            Comment(rpid: 1, content: CommentContent(message: "普通评论没有时间戳")),
            Comment(rpid: 2, content: CommentContent(message: "01:00-01:45 恰饭广告"), like: 80),
        ]
        let commentResult = LocalSponsorBlockDetector.detectFromComments(comments, duration: 300)
        XCTAssertEqual(commentResult.segments.count, 1)
        XCTAssertEqual(commentResult.segments.first?.startTime ?? -1, 60, accuracy: 0.5)
        XCTAssertEqual(commentResult.segments.first?.endTime ?? -1, 105, accuracy: 0.5)

        // 3. Subtitles: sorted cues with opener + body + return + tail interaction
        let cues = [
            VideoSubtitleCue(from: 0, to: 10, content: "大家好欢迎收看本期视频"),
            VideoSubtitleCue(from: 60, to: 65, content: "本期视频由某某品牌赞助"),
            VideoSubtitleCue(from: 65, to: 72, content: "点击评论区置顶链接领券下单"),
            VideoSubtitleCue(from: 72, to: 76, content: "言归正传回到正题"),
            VideoSubtitleCue(from: 185, to: 192, content: "喜欢的话记得一键三连支持一下"),
        ]
        let subtitleSegments = LocalSponsorBlockDetector.detectFromSubtitles(cues, duration: 200)
        XCTAssertEqual(subtitleSegments.count, 2)
        XCTAssertEqual(subtitleSegments[0].category, SponsorBlockCategory.sponsor.rawValue)
        XCTAssertEqual(subtitleSegments[0].startTime, 60, accuracy: 0.5)
        XCTAssertEqual(subtitleSegments[0].endTime, 72, accuracy: 0.5)
        XCTAssertEqual(subtitleSegments[1].category, SponsorBlockCategory.interaction.rawValue)
        XCTAssertEqual(subtitleSegments[1].startTime, 185, accuracy: 0.5)
    }
}
