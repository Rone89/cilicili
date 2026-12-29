import Foundation
import UIKit
import XCTest

@testable import bili

final class PhaseEightFeedScrollAndRichTextOptimizationTests: XCTestCase {
    @MainActor
    func testHomeAndDynamicScrollSampleQuantizationEliminatesDeepFeedCallbacks() {
        let deepA = HomeTitleScrollSample.quantized(sum: 120, insetsTop: 59)
        let deepB = HomeTitleScrollSample.quantized(sum: 8_400, insetsTop: 59)
        XCTAssertEqual(deepA, deepB, "越过顶部过渡区后首页滚动采样应恒等以消除 120Hz 回调")
        XCTAssertFalse(deepA.isAtTop)
        XCTAssertGreaterThan(deepA.sum, 24)

        let topA = HomeTitleScrollSample.quantized(sum: 0.2, insetsTop: 59)
        let topB = HomeTitleScrollSample.quantized(sum: 12.0, insetsTop: 59)
        XCTAssertTrue(topA.isAtTop)
        XCTAssertFalse(topB.isAtTop)
        XCTAssertNotEqual(topA, topB)

        let dynTopA = DynamicTitleScrollSample.quantized(sum: 10.0, insetsTop: 59)
        let dynTopB = DynamicTitleScrollSample.quantized(sum: 10.6, insetsTop: 59)
        XCTAssertNotEqual(dynTopA, dynTopB, "顶部过渡区内应保持 0.5pt 精度")

        let dynDeepA = DynamicTitleScrollSample.quantized(sum: 201, insetsTop: 59)
        let dynDeepB = DynamicTitleScrollSample.quantized(sum: 203, insetsTop: 59)
        let dynDeepC = DynamicTitleScrollSample.quantized(sum: 216, insetsTop: 59)
        XCTAssertEqual(dynDeepA, dynDeepB, "深列表区应按 8pt 粗量化以大幅减少滚动回调")
        XCTAssertNotEqual(dynDeepA, dynDeepC)
    }

    @MainActor
    func testUIColorRGBACacheKeyAndDynamicAttributedTextOverflowCacheReuseAndClear() {
        let labelKey1 = UIColor.label.rgbaCacheKey
        let labelKey2 = UIColor.label.rgbaCacheKey
        XCTAssertEqual(labelKey1, labelKey2)
        XCTAssertNotEqual(UIColor.systemBlue.rgbaCacheKey, UIColor.systemPink.rgbaCacheKey)

        BiliEmoteMemoryCache.clear()
        defer { BiliEmoteMemoryCache.clear() }

        let shortInput = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text("短动态")], emoteSize: 20, maxLines: 3)
        let longText = Array(repeating: "这是一段用于验证动态折叠行数缓存的较长测试正文内容。", count: 14).joined()
        let longInput = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text(longText)], emoteSize: 20, maxLines: 3)

        XCTAssertFalse(shortInput.exceedsMaximumLineCount(fittingWidth: 320))
        XCTAssertTrue(longInput.exceedsMaximumLineCount(fittingWidth: 320))
        XCTAssertNotNil(DynamicAttributedTextLabel.cachedRenderResult(for: longInput.cacheKey))
        XCTAssertTrue(longInput.exceedsMaximumLineCount(fittingWidth: 320))

        BiliEmoteMemoryCache.clear()
        XCTAssertNil(DynamicAttributedTextLabel.cachedRenderResult(for: longInput.cacheKey))
    }

    @MainActor
    func testBiliEmoteTextTimestampFormattingAndPlainTextCacheKeyFastPath() {
        XCTAssertEqual(BiliCommentTimestampExtractor.formatSeconds(0), "00:00")
        XCTAssertEqual(BiliCommentTimestampExtractor.formatSeconds(65), "01:05")
        XCTAssertEqual(BiliCommentTimestampExtractor.formatSeconds(3_661), "1:01:01")

        let font = UIFont.systemFont(ofSize: 15)
        let plainA = BiliEmoteRenderInput(
            content: nil, inlineEmotes: [:], plainText: "普通纯文本评论", baseFont: font,
            textColor: .label, accentColor: .systemPink, leadingName: nil,
            leadingNameColor: .secondaryLabel, leadingNameFont: nil, emoteSize: 20, lineLimit: 6, lineSpacing: 2)
        let plainB = BiliEmoteRenderInput(
            content: nil, inlineEmotes: [:], plainText: "另一条纯文本评论", baseFont: font,
            textColor: .label, accentColor: .systemPink, leadingName: nil,
            leadingNameColor: .secondaryLabel, leadingNameFont: nil, emoteSize: 20, lineLimit: 6, lineSpacing: 2)
        XCTAssertEqual(plainA.cacheKey, plainA.cacheKey)
        XCTAssertNotEqual(plainA.cacheKey, plainB.cacheKey)
    }

    func testWBISignerZeroRegexSanitizationAndDeterministicSignature() {
        XCTAssertEqual(WBISigner.sanitizeWBIValue("clean_value-123.0~"), "clean_value-123.0~")
        XCTAssertEqual(WBISigner.sanitizeWBIValue("a!b'c(d)e*f"), "abcdef")

        let keys = WBIKeys(
            imgKey: "7cd084941338484aae1ad9425b84077c",
            subKey: "4932caff0ff746eab6f01bf08b70ac45")
        let signed = WBISigner.sign(
            ["foo": "114", "bar": "514", "baz": "19198!10'()"], keys: keys, timestamp: 1_702_204_169)
        XCTAssertEqual(signed["wts"], "1702204169")
        XCTAssertEqual(signed["w_rid"]?.count, 32)
        let signedAgain = WBISigner.sign(
            ["foo": "114", "bar": "514", "baz": "19198!10'()"], keys: keys, timestamp: 1_702_204_169)
        XCTAssertEqual(signed["w_rid"], signedAgain["w_rid"])
    }

    func testZeroRegexCDNClassifiersAndModelParsers() throws {
        XCTAssertTrue(URL.isIPv4LiteralHost("1.2.3.4"))
        XCTAssertTrue(URL.isIPv4LiteralHost("192.168.10.255"))
        XCTAssertFalse(URL.isIPv4LiteralHost("upos-sz-mirrorcos.bilivideo.com"))
        XCTAssertFalse(URL.isIPv4LiteralHost("1.2.3"))
        XCTAssertFalse(URL.isIPv4LiteralHost("1.2.3.4.5"))
        XCTAssertFalse(URL.isIPv4LiteralHost("1234.1.1.1"))
        XCTAssertFalse(URL.isIPv4LiteralHost("1.2.a.4"))

        XCTAssertTrue(URL.isMCDNResourcePath("/v1/resource/abc123"))
        XCTAssertTrue(URL.isMCDNResourcePath("/v20/resource"))
        XCTAssertFalse(URL.isMCDNResourcePath("/upgcxcode/12/34/56.m4s"))
        XCTAssertFalse(URL.isMCDNResourcePath("/v/resource"))
        XCTAssertFalse(URL.isMCDNResourcePath("/v1/other"))

        let spaceData = Data(#"{"text":"UP主A","uri":"bilibili://space/123456"}"#.utf8)
        let spaceButton = try JSONDecoder().decode(RecommendFeedDescButton.self, from: spaceData)
        XCTAssertEqual(spaceButton.owner?.mid, 123_456)
        XCTAssertEqual(spaceButton.owner?.name, "UP主A")

        let vmidData = Data(#"{"text":"UP主B","uri":"https://space.bilibili.com/?vmid=987654&from=feed"}"#.utf8)
        let vmidButton = try JSONDecoder().decode(RecommendFeedDescButton.self, from: vmidData)
        XCTAssertEqual(vmidButton.owner?.mid, 987_654)

        XCTAssertEqual(
            SponsorBlockServerPolicy.normalizeServerURL("https://bsb.prts.cc/api///")?.absoluteString,
            "https://bsb.prts.cc/api")
    }

    @MainActor
    func testDynamicPlainTextFastPathSkipsTextKitForShortSafeTextAndFallsBackForRichOrOverflow() {
        let shortPlain = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text("今天更新啦，欢迎来看新视频！")], emoteSize: 22, maxLines: 6)
        XCTAssertTrue(shortPlain.canUseNativePlainTextFastPath(allowsCollapsing: true, fittingWidth: 340))
        XCTAssertTrue(shortPlain.canUseNativePlainTextFastPath(allowsCollapsing: false, fittingWidth: 340))

        let mentionText = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text("感谢 @某位UP主 一起录制")], emoteSize: 22, maxLines: 6)
        XCTAssertFalse(mentionText.canUseNativePlainTextFastPath(allowsCollapsing: true, fittingWidth: 340))

        let bvidText = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text("传送门 BV1xx411c7mD")], emoteSize: 22, maxLines: 6)
        XCTAssertFalse(bvidText.canUseNativePlainTextFastPath(allowsCollapsing: true, fittingWidth: 340))

        let emojiRich = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text("开心"), .emoji(text: "[doge]", url: "https://i0.hdslb.com/doge.png")],
            emoteSize: 22, maxLines: 6)
        XCTAssertFalse(emojiRich.canUseNativePlainTextFastPath(allowsCollapsing: true, fittingWidth: 340))

        let sevenLines = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text("1\n2\n3\n4\n5\n6\n7")], emoteSize: 22, maxLines: 6)
        XCTAssertFalse(sevenLines.canUseNativePlainTextFastPath(allowsCollapsing: true, fittingWidth: 340))
        XCTAssertTrue(sevenLines.canUseNativePlainTextFastPath(allowsCollapsing: false, fittingWidth: 340))
    }

    @MainActor
    func testLiveAndUploaderScrollSampleQuantizationEliminatesDeepFeedCallbacks() {
        let liveDeepA = LiveTitleScrollSample.quantized(offset: 180, topInset: 59)
        let liveDeepB = LiveTitleScrollSample.quantized(offset: 4_800, topInset: 59)
        XCTAssertEqual(liveDeepA, liveDeepB, "直播深列表区应饱和恒等以避免 120Hz 回调")

        let liveTopA = LiveTitleScrollSample.quantized(offset: 4.0, topInset: 59)
        let liveTopB = LiveTitleScrollSample.quantized(offset: 10.0, topInset: 59)
        XCTAssertNotEqual(liveTopA, liveTopB)

        let upDeepA = UploaderScrollSample.quantized(offset: 320, hasBanner: true)
        let upDeepB = UploaderScrollSample.quantized(offset: 3_600, hasBanner: true)
        XCTAssertEqual(upDeepA, upDeepB)
        XCTAssertEqual(upDeepA.pullOffset, 0)
        XCTAssertTrue(upDeepA.showsScrolledTitle)

        let upPullA = UploaderScrollSample.quantized(offset: -24.1, hasBanner: true)
        let upPullB = UploaderScrollSample.quantized(offset: -24.2, hasBanner: true)
        let upPullC = UploaderScrollSample.quantized(offset: -30.0, hasBanner: true)
        XCTAssertEqual(upPullA, upPullB, "下拉拉伸区按 0.5pt 量化")
        XCTAssertNotEqual(upPullA, upPullC)
        XCTAssertFalse(upPullA.showsScrolledTitle)
    }
}
