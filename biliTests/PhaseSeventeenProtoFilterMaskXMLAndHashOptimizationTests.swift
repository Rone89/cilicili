import CryptoKit
import CoreGraphics
import QuartzCore
import XCTest
import zlib

@testable import bili

final class PhaseSeventeenProtoFilterMaskXMLAndHashOptimizationTests: XCTestCase {
    func testTrimmedNilMatchesFoundationAcrossAllUnicodeScalarsAndBoundaryCases() {
        let ws = CharacterSet.whitespacesAndNewlines
        for value: UInt32 in 0...0x10_FFFF {
            guard let scalar = Unicode.Scalar(value) else { continue }
            XCTAssertEqual(
                String.isWhitespaceOrNewlineScalar(scalar),
                ws.contains(scalar),
                "Unicode scalar U+\(String(value, radix: 16, uppercase: true)) mismatch")
        }

        let cases: [(String, String?)] = [
            ("", nil),
            ("   \t\r\n  ", nil),
            ("\u{3000}\u{00A0}\u{2003}\u{2028}", nil),
            ("https://i0.hdslb.com/bfs/archive/test.jpg", "https://i0.hdslb.com/bfs/archive/test.jpg"),
            ("BV1fK411W7hP", "BV1fK411W7hP"),
            ("【评测】小米 18 Pro 深度体验", "【评测】小米 18 Pro 深度体验"),
            ("  \t前后空白\r\n ", "前后空白"),
            ("\u{3000}全角空格与不换行空格\u{00A0}", "全角空格与不换行空格"),
            ("\u{200B}", nil),
            (" \u{200B} ", nil),
            ("\u{200C}", "\u{200C}"),
            (" \u{200C} ", "\u{200C}"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(input.trimmedNil, expected, "Failed for input: \(input.debugDescription)")
            let legacy = input.trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertEqual(input.trimmedNil, legacy.isEmpty ? nil : legacy)
        }
    }

    func testBiliProtoReaderWithPinnedDataMatchesOwningReaderAcrossAllWireTypes() throws {
        var writer = BiliProtoWriter()
        writer.appendVarint(field: 1, value: 7)
        writer.appendVarint(field: 2, value: UInt64.max - 123)
        writer.appendDouble(field: 3, value: 123.456789)
        writer.appendString(field: 4, value: "")
        writer.appendString(field: 5, value: "哔哩哔哩🚀评论解码")
        writer.appendMessage(field: 6) { nested in
            nested.appendVarint(field: 1, value: 42)
            nested.appendString(field: 2, value: "二级子消息")
            nested.appendMessage(field: 3) { deep in
                deep.appendString(field: 1, value: "三级子消息")
            }
        }
        writer.appendMessage(field: 7, data: Data([0xDE, 0xAD, 0xBE, 0xEF]))
        writer.appendVarint(field: 99, value: 999_999) // skipped unknown varint
        let payload = writer.data

        struct Decoded: Equatable {
            var smallVarint: UInt64 = 0
            var bigVarint: UInt64 = 0
            var doubleVal: Double = 0
            var emptyStr: String = "unset"
            var utf8Str: String = ""
            var nestedInt: UInt64 = 0
            var nestedStr: String = ""
            var deepStr: String = ""
            var rawBytes: [UInt8] = []
        }

        func decodeAll(_ reader: inout BiliProtoReader) throws -> Decoded {
            var out = Decoded()
            while !reader.isAtEnd {
                let key = try reader.readKey()
                switch (key.field, key.wire) {
                case (1, .varint): out.smallVarint = try reader.readVarint()
                case (2, .varint): out.bigVarint = try reader.readVarint()
                case (3, .fixed64): out.doubleVal = try reader.readDouble()
                case (4, .lengthDelimited): out.emptyStr = try reader.readString()
                case (5, .lengthDelimited): out.utf8Str = try reader.readString()
                case (6, .lengthDelimited):
                    var nested = try reader.readSubmessage()
                    while !nested.isAtEnd {
                        let nk = try nested.readKey()
                        switch (nk.field, nk.wire) {
                        case (1, .varint): out.nestedInt = try nested.readVarint()
                        case (2, .lengthDelimited): out.nestedStr = try nested.readString()
                        case (3, .lengthDelimited):
                            var deep = try nested.readSubmessage()
                            while !deep.isAtEnd {
                                let dk = try deep.readKey()
                                if dk.field == 1, dk.wire == .lengthDelimited {
                                    out.deepStr = try deep.readString()
                                } else {
                                    try deep.skipField(wire: dk.wire)
                                }
                            }
                        default: try nested.skipField(wire: nk.wire)
                        }
                    }
                case (7, .lengthDelimited): out.rawBytes = try reader.readLengthDelimited()
                default: try reader.skipField(wire: key.wire)
                }
            }
            return out
        }

        var owningReader = BiliProtoReader(data: payload)
        let owningDecoded = try decodeAll(&owningReader)
        let pinnedDecoded = try BiliProtoReader.withPinnedData(payload) { try decodeAll(&$0) }
        XCTAssertEqual(pinnedDecoded, owningDecoded)
        XCTAssertEqual(pinnedDecoded.smallVarint, 7)
        XCTAssertEqual(pinnedDecoded.bigVarint, UInt64.max - 123)
        XCTAssertEqual(pinnedDecoded.doubleVal, 123.456789, accuracy: 1e-9)
        XCTAssertEqual(pinnedDecoded.emptyStr, "")
        XCTAssertEqual(pinnedDecoded.utf8Str, "哔哩哔哩🚀评论解码")
        XCTAssertEqual(pinnedDecoded.nestedInt, 42)
        XCTAssertEqual(pinnedDecoded.nestedStr, "二级子消息")
        XCTAssertEqual(pinnedDecoded.deepStr, "三级子消息")
        XCTAssertEqual(pinnedDecoded.rawBytes, [0xDE, 0xAD, 0xBE, 0xEF])

        // Empty and truncated error parity
        let emptyIsAtEnd = BiliProtoReader.withPinnedData(Data()) { $0.isAtEnd }
        XCTAssertTrue(emptyIsAtEnd)
        XCTAssertThrowsError(try BiliProtoReader.withPinnedData(Data([0x0A, 0x10, 0x01])) { reader in
            _ = try reader.readKey()
            _ = try reader.readString()
        })
    }

    func testBiliContentFilterZeroAllocMatchersPreserveFullEquivalence() {
        XCTAssertTrue(BiliContentFilter.isGoodsDynamicAdditionalType("additional_type_goods"))
        XCTAssertTrue(BiliContentFilter.isGoodsDynamicAdditionalType("ADDITIONAL_TYPE_GOODS"))
        XCTAssertFalse(BiliContentFilter.isGoodsDynamicAdditionalType("ADDITIONAL_TYPE_UGC"))

        XCTAssertTrue(BiliContentFilter.isLotteryDynamicAdditionalType("additional_type_lottery"))
        XCTAssertTrue(BiliContentFilter.isLotteryDynamicAdditionalType("ADDITIONAL_TYPE_UPOWER_LOTTERY"))
        XCTAssertFalse(BiliContentFilter.isLotteryDynamicAdditionalType("ADDITIONAL_TYPE_GOODS"))

        XCTAssertTrue(BiliContentFilter.isGoodsKey("myShoppingCart"))
        XCTAssertTrue(BiliContentFilter.isGoodsKey("MALL_ID"))
        XCTAssertFalse(BiliContentFilter.isGoodsKey("video_title"))
        XCTAssertTrue(BiliContentFilter.isLotteryKey("has_LOTTERY_flag"))
        XCTAssertFalse(BiliContentFilter.isLotteryKey("comment_id"))

        // isGoodsText positives & negatives
        for hit in [
            "https://GAONENG.BILIBILI.COM/tetris/promo",
            "ADDITIONAL_TYPE_GOODS",
            "desc_type_goods",
            "goods_cm_control",
            "goods_item_id=123",
            "goods_prefetched_cache",
            "https://mall.bilibili.com/detail",
            "https://b23.tv/mall/abc",
            "https://www.bilibili.com/mall/home",
            "打开会员购看详情",
            "左下角小黄车下单",
            "small_shop_card",
        ] {
            XCTAssertTrue(BiliContentFilter.isGoodsText(hit), "Expected goods match for: \(hit)")
        }
        for miss in ["", "短文本", "这个视频讲得非常清楚！", "https://www.bilibili.com/video/BV1fK411W7hP", "good morning"] {
            XCTAssertFalse(BiliContentFilter.isGoodsText(miss), "Unexpected goods match for: \(miss)")
        }

        // isLotteryMetadataText positives & negatives
        for hit in [
            "RICH_TEXT_NODE_TYPE_LOTTERY",
            "richtext_node_type_lottery",
            "additional_type_lottery",
            "additional_type_upower_lottery",
            "upower_lottery",
            "lottery_svr",
            "https://api.bilibili.com/lottery/v1",
            "lottery_id=888",
            "bilibili://lottery/123",
            "gift_lottery",
            "dynamic_lottery",
            "参与互动抽奖赢好礼",
            "点击预约有礼活动",
            "公布中奖名单啦",
        ] {
            XCTAssertTrue(BiliContentFilter.isLotteryMetadataText(hit), "Expected lottery metadata match for: \(hit)")
        }
        for miss in ["", "I won the lottery today", "今天心情真不错", "https://www.bilibili.com/opus/12345678"] {
            XCTAssertFalse(BiliContentFilter.isLotteryMetadataText(miss), "Unexpected lottery metadata match for: \(miss)")
        }

        // isDynamicAdCandidateType & isDynamicAdText (CJK + mixed-script + full-width)
        XCTAssertTrue(BiliContentFilter.isDynamicAdCandidateType("dynamic_type_draw"))
        XCTAssertTrue(BiliContentFilter.isDynamicAdCandidateType("DYNAMIC_TYPE_WORD"))
        XCTAssertTrue(BiliContentFilter.isDynamicAdCandidateType("Dynamic_Type_Article"))
        XCTAssertFalse(BiliContentFilter.isDynamicAdCandidateType("DYNAMIC_TYPE_AV"))

        for ad in [
            "今天发个百亿补贴好物分享",
            "直接手淘搜索领券",
            "限时清仓特惠",
            "长按copy这段口令",
            "长按ｃｏｐｙ这段口令",
            "长按FU制链接打开",
            "全网ＺＵＩ低价别错过",
            "手机京东直达链接",
        ] {
            XCTAssertTrue(BiliContentFilter.isDynamicAdText(ad), "Expected dynamic ad match for: \(ad)")
        }
        for nonAd in ["", "今天天气真好", "长按点赞一键三连支持一下", "全网首发评测视频来啦", "普通日常分享"] {
            XCTAssertFalse(BiliContentFilter.isDynamicAdText(nonAd), "Unexpected dynamic ad match for: \(nonAd)")
        }

        // Pinned lottery link context & strict regex guards
        XCTAssertTrue(BiliContentFilter.isPinnedLotteryLinkContextText("揪3位小伙伴送周边"))
        XCTAssertTrue(BiliContentFilter.isPinnedLotteryLinkContextText("转发并点赞评论区抽一台耳机"))
        XCTAssertFalse(BiliContentFilter.isPinnedLotteryLinkContextText("欢迎大家在评论区交流讨论技术问题"))
        XCTAssertTrue(BiliContentFilter.isStrictPinnedLotteryText("开奖结果会在动态公布"))
        XCTAssertTrue(BiliContentFilter.isStrictPinnedLotteryText("抽2名粉丝送礼"))
        XCTAssertFalse(BiliContentFilter.isStrictPinnedLotteryText("欢迎订阅频道并关注后续更新"))

        // Dynamic IDs & short links
        XCTAssertEqual(
            BiliContentFilter.extractDynamicIDs(from: "看这里 https://t.bilibili.com/987654321 和 bilibili://opus/detail/1234567"),
            ["987654321", "1234567"])
        XCTAssertTrue(BiliContentFilter.extractDynamicIDs(from: "纯中文普通评论不含链接").isEmpty)

        // Blocked keywords (plain & regex)
        XCTAssertTrue(BiliCommentFilterPolicy.matchesBlockedKeywords(["广告", "/test\\d+/"], in: "这是 TEST123 内容"))
        XCTAssertFalse(BiliCommentFilterPolicy.matchesBlockedKeywords(["广告", "推广"], in: "正常技术讨论"))
    }

    func testMobMaskA8BitmapMatchesCALayerMaskRenderAndHandlesOddDimensions() throws {
        // 1) Standard 40x20 frame with center occlusion rectangle
        let width = 40
        let height = 20
        var packed = [UInt8](repeating: 0, count: (width * height + 7) / 8)
        for y in 4..<16 {
            for x in 16..<24 {
                let p = y * width + x
                packed[p >> 3] |= UInt8(1 << (7 - (p & 7)))
            }
        }
        var rawSegment = Data()
        Self.appendUInt16BE(&rawSegment, UInt16(width))
        Self.appendUInt16BE(&rawSegment, UInt16(height))
        Self.appendUInt64BE(&rawSegment, 500)
        rawSegment.append(contentsOf: packed)

        let frames = try DanmakuWebMaskBinaryParser.parseSegmentFrames(rawSegment, encoding: .mobMaskBitmap)
        XCTAssertEqual(frames.count, 1)
        XCTAssertFalse(frames[0].isFullOpaque)
        guard case .bitmap(let image, let size, _) = frames[0].content else {
            return XCTFail("期望位图遮罩帧")
        }
        XCTAssertEqual(size, CGSize(width: width, height: height))
        XCTAssertEqual(image.bitsPerPixel, 8, "应使用 8-bit A8 遮罩以降低 4x 内存与显存带宽")

        // Render through real CALayer.mask and verify exact pixel masking (occluded center vs visible border)
        let parent = CALayer()
        parent.frame = CGRect(x: 0, y: 0, width: width, height: height)
        parent.backgroundColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
        let maskLayer = CALayer()
        maskLayer.frame = parent.bounds
        maskLayer.contents = image
        parent.mask = maskLayer

        var rendered = [UInt8](repeating: 0, count: width * height * 4)
        let outCtx = try XCTUnwrap(CGContext(
            data: &rendered, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        parent.render(in: outCtx)

        let visiblePixelIdx = (0 * width + 0) * 4
        let occludedPixelIdx = (10 * width + 20) * 4
        XCTAssertEqual(rendered[visiblePixelIdx + 3], 255, "人物外沿区域应保持不透明可见")
        XCTAssertEqual(rendered[occludedPixelIdx + 3], 0, "人物中心遮罩区应完全透明")

        // 2) Odd non-byte-aligned pixel count (13x7 = 91 pixels -> 12 bytes, low 5 padding bits set to 1)
        let oddW = 13, oddH = 7
        var oddPacked = [UInt8](repeating: 0, count: (oddW * oddH + 7) / 8)
        oddPacked[oddPacked.count - 1] = 0b0001_1111 // only unused padding bits set -> still full opaque!
        var oddSegment = Data()
        Self.appendUInt16BE(&oddSegment, UInt16(oddW))
        Self.appendUInt16BE(&oddSegment, UInt16(oddH))
        Self.appendUInt64BE(&oddSegment, 900)
        oddSegment.append(contentsOf: oddPacked)

        let oddFrames = try DanmakuWebMaskBinaryParser.parseSegmentFrames(oddSegment, encoding: .mobMaskBitmap)
        XCTAssertEqual(oddFrames.count, 1)
        XCTAssertTrue(oddFrames[0].isFullOpaque, "末尾未使用的填充位不得误触发人物遮罩判定")

        // 3) Zero-copy webMaskSVG base64 & raw SVG parity
        let svg = """
        <svg viewBox="0 0 320 180"><g transform="translate(0,180) scale(0.1,-0.1)">
        <path d="M0 900 l0 -900 1000 0 0 1800 -1000 0z"/></g></svg>
        """
        let base64Payload = Data("data:image/svg+xml;base64,\(Data(svg.utf8).base64EncodedString())".utf8)
        var svgSeg = Data()
        Self.appendUInt32BE(&svgSeg, UInt32(base64Payload.count))
        Self.appendUInt64BE(&svgSeg, 1200)
        svgSeg.append(base64Payload)
        let svgFrames = try DanmakuWebMaskBinaryParser.parseSegmentFrames(svgSeg, encoding: .webMaskSVG)
        XCTAssertEqual(svgFrames.count, 1)
        XCTAssertEqual(svgFrames[0].ptsMilliseconds, 1200)
        XCTAssertFalse(svgFrames[0].isFullOpaque)
    }

    func testDanmakuXMLParserFastUTF8HandlesEntitiesLimitsAndFallbackCleanly() throws {
        let xml = "\u{FEFF}<?xml version=\"1.0\" encoding=\"UTF-8\"?><i><chatserver>chat.bilibili.com</chatserver>"
            + "<d p=\"12.5,1,25,16777215,1700000000,0,abcd,99001\">你好 &amp; &lt;世界&gt; &quot;测试&quot; &apos;1&apos; &#20320;&#x597D;</d>"
            + "<d p='3.25,5,30,255,0,0,0,'>  顶部弹幕  </d>"
            + "<d p=\"4,7,25,16777215\">不支持的高级弹幕模式</d>"
            + "<d p=\"8,4,25,65280\"/>"
            + "<d p=\"9.5,4,25,65280,0,0,0,last\">底部弹幕</d></i>"
        let items = try DanmakuXMLParser(cid: 77, maxItems: 10).parse(data: Data(xml.utf8))
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].id, "77-99001-0")
        XCTAssertEqual(items[0].time, 12.5, accuracy: 0.0001)
        XCTAssertEqual(items[0].mode, 1)
        XCTAssertEqual(items[0].color, 16_777_215)
        XCTAssertEqual(items[0].text, "你好 & <世界> \"测试\" '1' 你好")
        XCTAssertEqual(items[1].id, "77-1")
        XCTAssertEqual(items[1].mode, 5)
        XCTAssertEqual(items[1].text, "顶部弹幕")
        XCTAssertEqual(items[2].id, "77-last-4")
        XCTAssertEqual(items[2].mode, 4)
        XCTAssertEqual(items[2].text, "底部弹幕")

        // CDATA smoothly falls back to Foundation XMLParser
        let cdataXML = #"<?xml version="1.0"?><i><d p="1.0,1,25,16777215"><![CDATA[A & B <C>]]></d></i>"#
        let cdataItems = try DanmakuXMLParser(cid: 88).parse(data: Data(cdataXML.utf8))
        XCTAssertEqual(cdataItems.count, 1)
        XCTAssertEqual(cdataItems[0].text, "A & B <C>")

        // Malformed XML falls back to XMLParser and throws
        XCTAssertThrowsError(try DanmakuXMLParser(cid: 88).parse(data: Data("<i><d p=\"1,1,25,0\">unclosed".utf8)))
    }

    func testZeroCopySHA256CoalescingKeyAndLiveZeroArrayPacketVisitor() {
        for sample in ["", "https://i0.hdslb.com/bfs/archive/abc.jpg", "哔哩哔哩🚀缓存键"] {
            let expectedFull = BiliFastHexEncoder.lowercaseHex(SHA256.hash(data: Data(sample.utf8)))
            let expected16 = BiliFastHexEncoder.lowercaseHex(SHA256.hash(data: Data(sample.utf8)).prefix(16))
            XCTAssertEqual(BiliFastHexEncoder.sha256LowercaseHex(sample), expectedFull)
            XCTAssertEqual(BiliFastHexEncoder.sha256LowercaseHex(sample, prefixBytes: 16), expected16)
            XCTAssertEqual(RemoteImageFastDiskCache.fileKey(for: sample), expected16)
            XCTAssertEqual(RemoteImageFastDiskCache.fileKey(for: sample), expected16) // memo hit
        }

        // Verify readRequestCoalescingKey matches legacy joined-string SHA256 formula byte-for-byte
        let url = URL(string: "https://api.bilibili.com/x/web-interface/view?bvid=BV1fK411W7hP&w_rid=abc&wts=123")!
        var reqNoHeaders = URLRequest(url: url)
        reqNoHeaders.httpMethod = "GET"
        let canonical = BiliAPIClient.canonicalCacheURLString(for: url)
        let legacyEmptyMaterial = [canonical, "cache=\(reqNoHeaders.cachePolicy.rawValue)", ""].joined(separator: "\n")
        XCTAssertEqual(
            BiliAPIClient.readRequestCoalescingKey(for: reqNoHeaders),
            BiliFastHexEncoder.lowercaseHex(SHA256.hash(data: Data(legacyEmptyMaterial.utf8))))

        var reqWithHeaders = URLRequest(url: url)
        reqWithHeaders.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        reqWithHeaders.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
        let legacyHeaders = (reqWithHeaders.allHTTPHeaderFields ?? [:])
            .map { ($0.key.lowercased(), $0.value) }.sorted { $0.0 < $1.0 }
            .map { "\($0.0)=\($0.1)" }.joined(separator: "\n")
        let legacyMaterial = [canonical, "cache=\(reqWithHeaders.cachePolicy.rawValue)", legacyHeaders].joined(separator: "\n")
        XCTAssertEqual(
            BiliAPIClient.readRequestCoalescingKey(for: reqWithHeaders),
            BiliFastHexEncoder.lowercaseHex(SHA256.hash(data: Data(legacyMaterial.utf8))))

        // LiveDanmakuService multi-packet frame with colon-suffixed DANMU_MSG command
        let json1 = Data(#"{"cmd":"DANMU_MSG:4:0:2:2:2:0","info":[[0,1,25,16777215],"直播零数组拆包测试",[100,"观众A"]]}"#.utf8)
        let json2 = Data(#"{"cmd":"DANMU_MSG","info":[[0,1,25,65280],"第二条弹幕",[101,"观众B"]]}"#.utf8)
        var combinedFrame = Data()
        combinedFrame.append(LiveDanmakuService.encodePacketForTesting(operation: 5, version: 0, body: json1))
        combinedFrame.append(LiveDanmakuService.encodePacketForTesting(operation: 8, version: 1, body: Data("{}".utf8)))
        combinedFrame.append(LiveDanmakuService.encodePacketForTesting(operation: 5, version: 0, body: json2))

        let parsed = LiveDanmakuService.parseWebSocketFrame(combinedFrame, roomID: 22637261, startDate: Date())
        XCTAssertTrue(parsed.sawAuthReply)
        XCTAssertEqual(parsed.danmakuParsedCount, 2)
        XCTAssertEqual(parsed.items.map(\.text), ["直播零数组拆包测试", "第二条弹幕"])
        XCTAssertEqual(parsed.items.map(\.senderName), ["观众A", "观众B"])
    }

    private static func appendUInt16BE(_ data: inout Data, _ value: UInt16) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }
    private static func appendUInt32BE(_ data: inout Data, _ value: UInt32) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }
    private static func appendUInt64BE(_ data: inout Data, _ value: UInt64) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }
}
