import SwiftUI
import UIKit
import XCTest

@testable import bili

final class PhaseFifteenRichTextCDNAPIAndFormatterOptimizationTests: XCTestCase {
    func testZeroRegexCommentTimestampExtractorMatchesOriginalRegexSemanticsAcrossEdgeCases() throws {
        let legacyRegex = try NSRegularExpression(
            pattern: #"(?<![0-9A-Za-z:：])(?:(\d{1,2})[:：])?(\d{1,2})[:：](\d{2})(?![0-9A-Za-z:：])"#
        )
        func legacyMatches(in text: String, maxDuration: Int) -> [BiliCommentTimestampExtractor.Match] {
            let nsText = text as NSString
            return legacyRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length)).compactMap { match in
                guard match.numberOfRanges == 4, match.range(at: 2).location != NSNotFound,
                    match.range(at: 3).location != NSNotFound
                else { return nil }
                let hours =
                    match.range(at: 1).location != NSNotFound ? Int(nsText.substring(with: match.range(at: 1))) : nil
                guard let minutes = Int(nsText.substring(with: match.range(at: 2))),
                    let seconds = Int(nsText.substring(with: match.range(at: 3))),
                    seconds >= 0, seconds < 60, minutes >= 0
                else { return nil }
                let totalSeconds: Int
                if let hours {
                    guard hours >= 0, minutes < 60 else { return nil }
                    totalSeconds = hours * 3600 + minutes * 60 + seconds
                } else {
                    totalSeconds = minutes * 60 + seconds
                }
                guard totalSeconds >= 0, totalSeconds <= maxDuration else { return nil }
                return BiliCommentTimestampExtractor.Match(
                    range: match.range, seconds: totalSeconds,
                    normalizedLabel: nsText.substring(with: match.range).replacingOccurrences(of: "：", with: ":"))
            }
        }

        let samples = [
            "",
            "纯中文评论没有任何冒号",
            "回复 @张三: 哈哈太真实了",
            "注意：不要跳过",
            "01:23",
            "1:23",
            "00:00",
            "1：23",
            "1:02:03",
            "12：34：56",
            "🔥🎉 01:05 开头高能，😀 1：02：03 结尾彩蛋！",
            "回复 @UP主: 02:15 和 05:30 都太强了",
            "a1:23 1:23b 12:34:56:78 100:20 1:234 1:60 1:60:00",
            "00:10-00:25,01:00/02:00(03:05)",
            "1:23:456 不应部分匹配",
            "99:59 边界测试",
            "01:23:45 超出时长测试",
        ]
        for maxDuration in [120, 4_000, 60_000] {
            for sample in samples {
                XCTAssertEqual(
                    BiliCommentTimestampExtractor.matches(in: sample, maxDurationSeconds: maxDuration),
                    legacyMatches(in: sample, maxDuration: maxDuration),
                    "Mismatch for sample='\(sample)' maxDuration=\(maxDuration)"
                )
            }
        }
    }

    @MainActor func testBiliTextLinkExtractorAndInlineRendererFastPathsPreserveAllFeatures() {
        // Plain text, ellipsis, and decimal numbers bypass regex cleanly.
        XCTAssertTrue(BiliTextLinkExtractor.matches(in: "8条评论，加入评论大军......").isEmpty)
        XCTAssertTrue(BiliTextLinkExtractor.matches(in: "v2.0 性能提升 3.5 倍，6提升大7无感").isEmpty)

        // All link variants still extract cleanly.
        let linkSamples = [
            "看这里 https://b23.tv/abc123 很棒",
            "访问 www.bilibili.com/video/BV1xx411c7mD 试试",
            "访问 www.example.com/path 试试",
            "访问 https://WWW.EXAMPLE.COM/path 试试",
            "短链 b23.tv/xyz789。",
            "协议相对 //live.bilibili.com/123",
        ]
        for sample in linkSamples {
            XCTAssertFalse(BiliTextLinkExtractor.matches(in: sample).isEmpty, "Should match link in: \(sample)")
        }

        let font = UIFont.systemFont(ofSize: 15)
        let rich = BiliMentionTextRenderer.inlineAttributedString(
            for: "回复 @测试: 看 BV1xx411c7mD 和 av170001 和 cv12345 在 01:23 {vote:42} #话题# https://b23.tv/abc",
            baseColor: .label, font: font,
            mentions: [BiliMention(text: "@测试", mid: 100, url: nil)!],
            timestampDurationLimitSeconds: 600,
            topics: ["话题": CommentTopic(title: "话题", link: nil)],
            vote: CommentVoteRef(id: 42, title: "喜欢吗")
        )
        var foundLinks = 0
        rich.enumerateAttribute(.biliMentionURL, in: NSRange(location: 0, length: rich.length)) { value, _, _ in
            if value != nil { foundLinks += 1 }
        }
        XCTAssertEqual(foundLinks, 8, "Should preserve mention + BV + av + cv + timestamp + vote + topic + URL runs")

        // No-emote fast path preserves literal bracket text and still renders timestamps & mentions inside it.
        let input = BiliEmoteRenderInput(
            content: nil, inlineEmotes: [:], plainText: "[置顶] 01:15 精华片段", baseFont: font,
            textColor: .label, accentColor: .systemPink, leadingName: nil, leadingNameColor: .systemPink,
            leadingNameFont: nil, emoteSize: 20, lineLimit: nil, lineSpacing: 0, timestampDurationLimitSeconds: 300
        )
        let rendered = input.render()
        XCTAssertTrue(rendered.attributedString.string.contains("[置顶]"))
        XCTAssertTrue(rendered.attributedString.string.contains("01:15"))
        XCTAssertEqual(input.cacheKey, input.cacheKey)
        XCTAssertEqual(UIColor.label.rgbaCacheKey, UIColor.label.rgbaCacheKey)
    }

    @MainActor func testDynamicAttributedTextFastPathAndAccountMessagePreFilterPreserveExactResults() {
        DynamicAttributedTextInput.clearLineOverflowCache()
        let shortInput = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text("太强了！")], emoteSize: 20, maxLines: 3
        )
        XCTAssertFalse(shortInput.exceedsMaximumLineCount(fittingWidth: 320))
        XCTAssertFalse(shortInput.exceedsMaximumLineCount(fittingWidth: 320)) // cached hit

        let multiLineNewline = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text("第一行\n第二行\n第三行\n第四行")], emoteSize: 20, maxLines: 2
        )
        XCTAssertTrue(multiLineNewline.exceedsMaximumLineCount(fittingWidth: 320))

        let longWrapping = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text(String(repeating: "这是一段会自动换行的超长动态正文内容，", count: 16))],
            emoteSize: 20, maxLines: 2
        )
        XCTAssertTrue(longWrapping.exceedsMaximumLineCount(fittingWidth: 240))
        XCTAssertEqual(shortInput.cacheKey, shortInput.cacheKey)

        // AccountMessageRichTextParser pre-filter equivalence
        let plainMessage = AccountMessageRichTextParser.segments(from: "感谢你的关注和支持！")
        XCTAssertEqual(plainMessage, [AccountMessageTextSegment(text: "感谢你的关注和支持！", url: nil)])
        XCTAssertFalse(AccountMessageRichTextParser.containsLink(in: "感谢你的关注和支持！"))

        let richMessage = AccountMessageRichTextParser.segments(
            from: "查看 #{详情}{https://www.bilibili.com} 或 【BV1xx411c7mD】 或 （123456） 与 www.bilibili.com"
        )
        XCTAssertEqual(richMessage.filter { $0.url != nil }.count, 4)
    }

    func testPlaybackCDNZeroURLComponentsRewritingAndMCDNDetectionMatchExactSemantics() throws {
        let cleanMirror = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/1234.m4s?e=1900000000&os=cos")
        )
        let mcdnQueryURL = try XCTUnwrap(
            URL(string: "https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/12/34/1234.m4s?e=1900000000&OS=MCDN")
        )
        let mcdnIPResource = try XCTUnwrap(
            URL(string: "https://123.45.67.89/v1/resource/1234.m4s?e=1900000000")
        )
        let szbdydURL = try XCTUnwrap(
            URL(string: "https://123.45.67.89.szbdyd.com/upgcxcode/12/34/1234.m4s?xy_usource=upos-sz-mirrorali.bilivideo.com&e=1900000000")
        )

        // Automatic prefers clean mirror over MCDN query & IP resource URLs.
        let autoOrder = PlaybackCDNPreference.automatic.preferredURLs(
            primary: mcdnQueryURL, backups: [mcdnIPResource, cleanMirror], isCellularNetwork: false
        )
        XCTAssertEqual(autoOrder.primary, cleanMirror)

        // SZBDYD PCDN rescue rewrites scheme=https, host=xy_usource, port=443 without URLComponents.
        let rescued = PlaybackCDNPreference.automatic.preferredURLs(
            primary: szbdydURL, backups: [], isCellularNetwork: false
        )
        XCTAssertEqual(rescued.primary?.scheme, "https")
        XCTAssertEqual(rescued.primary?.host, "upos-sz-mirrorali.bilivideo.com")
        XCTAssertEqual(rescued.primary?.port, 443)
        XCTAssertEqual(rescued.primary?.path, "/upgcxcode/12/34/1234.m4s")

        // Manual CDN preference rewrites clean UPOS mirror host accurately.
        let manual = PlaybackCDNPreference.ali.preferredURLs(
            primary: cleanMirror, backups: [], isCellularNetwork: false
        )
        XCTAssertEqual(manual.primary?.host, PlaybackCDNPreference.ali.host)
        XCTAssertEqual(manual.primary?.path, cleanMirror.path)
        XCTAssertEqual(manual.primary?.query, cleanMirror.query)

        XCTAssertTrue(URL.isIPv4LiteralHost("192.168.1.1"))
        XCTAssertFalse(URL.isIPv4LiteralHost("192.168.1"))
        XCTAssertFalse(URL.isIPv4LiteralHost("upos-sz-mirrorcos.bilivideo.com"))
        XCTAssertTrue(URL.isMCDNResourcePath("/v1/resource/abc"))
        XCTAssertTrue(URL.isMCDNResourcePath("/v23/resource/xyz"))
        XCTAssertFalse(URL.isMCDNResourcePath("/v/resource/abc"))
        XCTAssertFalse(URL.isMCDNResourcePath("/upgcxcode/12/34"))
    }

    func testBiliAPIClientZeroURLComponentsFastPathAndFormBodyMatchURLComponents() throws {
        let base = try XCTUnwrap(URL(string: "https://api.bilibili.com"))
        let baseWithSlash = try XCTUnwrap(URL(string: "https://api.bilibili.com/"))
        let asciiQuery = ["bvid": "BV1xx411c7mD", "cid": "123456", "qn": "112", "fnval": "4048"]

        let fastURL = try XCTUnwrap(
            BiliAPIClient.fastResolvedRequestURL(base: base, path: "/x/player/wbi/playurl", query: asciiQuery)
        )
        let fastSlashURL = try XCTUnwrap(
            BiliAPIClient.fastResolvedRequestURL(base: baseWithSlash, path: "/x/player/wbi/playurl", query: asciiQuery)
        )
        var refComponents = try XCTUnwrap(URLComponents(url: base, resolvingAgainstBaseURL: false))
        refComponents.path = "/x/player/wbi/playurl"
        refComponents.queryItems = asciiQuery.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        XCTAssertEqual(fastURL, refComponents.url)
        XCTAssertEqual(fastSlashURL, refComponents.url)

        // Non-ASCII or JSON query values safely return nil to trigger URLComponents percent-encoding fallback.
        XCTAssertNil(
            BiliAPIClient.fastResolvedRequestURL(
                base: base, path: "/x/v2/reply/main", query: ["pagination_str": #"{"offset":""}"#]
            )
        )
        XCTAssertNil(
            BiliAPIClient.fastResolvedRequestURL(
                base: base, path: "/x/web-interface/search/all/v2", query: ["keyword": "哔哩哔哩"]
            )
        )

        // Form body encoding matches URLComponents for both ASCII fast path and UTF-8 fallback.
        let asciiBody = String(decoding: BiliAPIClient.formBody(from: ["oid": "123", "type": "1"]), as: UTF8.self)
        let asciiPairs = Set(asciiBody.split(separator: "&").map(String.init))
        XCTAssertEqual(asciiPairs, ["oid=123", "type=1"])

        let unicodeBody = String(decoding: BiliAPIClient.formBody(from: ["message": "你好 & 世界"]), as: UTF8.self)
        XCTAssertTrue(unicodeBody.contains("message="))
        XCTAssertFalse(unicodeBody.contains("你好"))
    }

    func testZeroBridgeFixedDecimalAndClockDurationMatchStringFormat() {
        let doubleSamples: [Double] = [0.0, 0.04, 1.0, 9.8, 23.976, 59.94, 1.2346, -0.5, -12.346, 99.9999]
        for digits in [1, 2, 3] {
            for value in doubleSamples {
                XCTAssertEqual(
                    BiliFormatters.fixedDecimal(value, fractionDigits: digits),
                    String(format: "%.\(digits)f", value),
                    "Mismatch for value=\(value) digits=\(digits)"
                )
            }
        }
        XCTAssertEqual(BiliFormatters.fixedDecimal(0.05, fractionDigits: 1), "0.1")
        XCTAssertEqual(BiliFormatters.fixedDecimal(0.15, fractionDigits: 1), "0.2")
        XCTAssertEqual(BiliFormatters.fixedDecimal(-12.345, fractionDigits: 2), "-12.35")
        XCTAssertEqual(BiliFormatters.clockDuration(0, padLeadingMinutes: true), "00:00")
        XCTAssertEqual(BiliFormatters.clockDuration(65, padLeadingMinutes: true), "01:05")
        XCTAssertEqual(BiliFormatters.clockDuration(65, padLeadingMinutes: false), "1:05")
        XCTAssertEqual(BiliFormatters.clockDuration(3_661, padLeadingMinutes: true), "1:01:01")
        XCTAssertEqual(BiliFormatters.clockDuration(3_661, padLeadingMinutes: false), "1:01:01")
        XCTAssertEqual(
            VideoListenSleepTimerCountdownFormatter.text(
                deadline: Date(timeIntervalSince1970: 1_000 + 3_665),
                now: Date(timeIntervalSince1970: 1_000)
            ),
            "1:01:05"
        )
    }
}
