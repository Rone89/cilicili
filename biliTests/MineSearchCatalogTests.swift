import SwiftUI
import UIKit
import XCTest

@testable import bili

final class MineSearchCatalogTests: XCTestCase {
    func testSearchMatchesTitlesAndAliases() {
        XCTAssertEqual(MineSearchCatalog.search("画质").map(\.id), ["playback-settings"])
        XCTAssertEqual(MineSearchCatalog.search("图片质量").map(\.id), ["interface-settings"])
        XCTAssertEqual(MineSearchCatalog.search("多账号").map(\.id), ["account-management"])
        XCTAssertEqual(MineSearchCatalog.search("应用图标").map(\.id), ["interface-settings"])
        XCTAssertEqual(MineSearchCatalog.search("热门 搜索").map(\.id), ["home-search-settings"])
        XCTAssertEqual(MineSearchCatalog.search("首页自定义").map(\.id), ["home-search-settings"])
        XCTAssertEqual(MineSearchCatalog.search("视频流").map(\.id), ["home-search-settings", "playback-settings"])
        XCTAssertEqual(MineSearchCatalog.search("刷视频").map(\.id), ["home-search-settings"])
        XCTAssertEqual(MineSearchCatalog.search("默认打开页面").map(\.id), ["home-search-settings"])
        XCTAssertEqual(MineSearchCatalog.search("默认首页").map(\.id), ["home-search-settings"])
        XCTAssertEqual(MineSearchCatalog.search("强制-120hz").map(\.id), ["interface-settings"])
        XCTAssertEqual(MineSearchCatalog.search("默认展开视频页简介").map(\.id), ["detail-comment-settings"])
        XCTAssertEqual(MineSearchCatalog.search("显示互动数量").map(\.id), ["detail-comment-settings"])
        XCTAssertEqual(MineSearchCatalog.search("显示操作按钮数量").map(\.id), ["detail-comment-settings"])
        XCTAssertEqual(MineSearchCatalog.search("视频简介").map(\.id), ["detail-comment-settings"])
        XCTAssertEqual(MineSearchCatalog.search("左右滑切换简介和评论").map(\.id), ["detail-comment-settings"])
        XCTAssertEqual(MineSearchCatalog.search("全局右滑返回").map(\.id), ["detail-comment-settings"])
        XCTAssertEqual(MineSearchCatalog.search("竖屏视频默认 16:9 窗口").map(\.id), ["detail-comment-settings"])
        XCTAssertEqual(MineSearchCatalog.search("竖屏视频").map(\.id), ["detail-comment-settings"])
        XCTAssertEqual(MineSearchCatalog.search("下拉放大视频").map(\.id), ["detail-comment-settings"])
        XCTAssertEqual(MineSearchCatalog.search("顶部16:9").map(\.id), ["detail-comment-settings"])
        XCTAssertTrue(MineSearchCatalog.search("评论弹窗不展开到最大高度").isEmpty)
    }
    func testSearchReturnsNoResultsForEmptyOrUnknownQuery() {
        XCTAssertTrue(MineSearchCatalog.search("   ").isEmpty)
        XCTAssertTrue(MineSearchCatalog.search("不存在的设置").isEmpty)
    }
    func testInfoTipAccessibilityLabelIncludesSubjectWhenPresent() {
        XCTAssertEqual(MineSettingsInfoTip.accessibilityLabel(subject: "双指缩放全屏", text: "双指放大进全屏"), "双指缩放全屏的说明：双指放大进全屏")
        XCTAssertEqual(MineSettingsInfoTip.accessibilityLabel(subject: nil, text: "双指放大进全屏"), "说明：双指放大进全屏")
        XCTAssertEqual(MineSettingsInfoTip.accessibilityLabel(subject: "   ", text: "双指放大进全屏"), "说明：双指放大进全屏")
    }
    @MainActor func testInfoBubbleLongHintWrapsWithoutClippingAndShortHintHugsOneLine() throws {
        let longHint =
            "主账号负责首页、消息、关注和评论。视频取流账号负责普通视频、番剧和画面预览；动态页取流账号负责动态列表和顶部关注 UP；互动账号负责点赞、投币、收藏及收藏夹。直播仍使用主账号。选择“不上传记录”后不会上传新进度，但仍可查看主账号已有历史。"
        let shortHint = "双指放大进全屏"
        let font = MineSettingsInfoBubble.resolvedFont(for: .large)
        let horizontalPadding = MineSettingsInfoBubble.horizontalPadding * 2
        let verticalPadding = MineSettingsInfoBubble.verticalPadding * 2
        let wrappedHeight = (longHint as NSString).boundingRect(
            with: CGSize(width: MineSettingsInfoBubble.maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil
        ).height
        let longSize = try idealSize(MineSettingsInfoBubble(text: longHint).environment(\.dynamicTypeSize, .large))
        XCTAssertGreaterThan(longSize.width, MineSettingsInfoBubble.maxTextWidth + horizontalPadding - 2)
        XCTAssertLessThanOrEqual(longSize.width, MineSettingsInfoBubble.maxTextWidth + horizontalPadding)
        XCTAssertGreaterThan(longSize.height, wrappedHeight + verticalPadding - font.lineHeight)
        let shortOneLineWidth = (shortHint as NSString).size(withAttributes: [.font: font]).width
        let shortSize = try idealSize(MineSettingsInfoBubble(text: shortHint).environment(\.dynamicTypeSize, .large))
        XCTAssertLessThan(shortSize.width, MineSettingsInfoBubble.maxTextWidth + horizontalPadding)
        XCTAssertGreaterThanOrEqual(shortSize.width, ceil(shortOneLineWidth) + horizontalPadding)
        XCTAssertLessThan(shortSize.height, font.lineHeight * 2 + verticalPadding)
        for category in [UIContentSizeCategory.small, .large, .extraExtraExtraLarge, .accessibilityLarge] {
            for sample in [longHint, shortHint, String(repeating: "W", count: 300), ""] {
                let width = MineSettingsInfoBubble.textWidth(for: sample, contentSizeCategory: category)
                XCTAssertGreaterThan(width, 0)
                XCTAssertLessThanOrEqual(width, MineSettingsInfoBubble.maxTextWidth)
            }
        }
    }
    func testMineAboutRowIconSpecsUseUnifiedRestrainedBadgesAndAvoidLegacySymbols() {
        let rows = MineAboutRowIconSpec.allRows
        XCTAssertEqual(rows.map(\.kind), [.version, .checkUpdate, .autoCheckUpdate, .projectAddress])
        XCTAssertEqual(
            rows.map(\.systemImage),
            [
                "info.circle.fill",
                "arrow.down.circle.fill",
                "arrow.clockwise.circle.fill",
                "chevron.left.forwardslash.chevron.right",
            ]
        )
        XCTAssertEqual(rows.map(\.tone), [.secondary, .blue, .indigo, .secondary])

        let forbiddenSymbols: Set<String> = ["sparkles", "arrow.up.right.square"]
        for row in rows {
            XCTAssertFalse(forbiddenSymbols.contains(row.systemImage), "Unexpected legacy symbol: \(row.systemImage)")
            XCTAssertNotNil(UIImage(systemName: row.systemImage), "Missing SF Symbol: \(row.systemImage)")
        }

        XCTAssertEqual(SettingsRowIconBadge.sideLength, 28)
        XCTAssertEqual(SettingsRowIconBadge.cornerRadius, 7)
        XCTAssertEqual(SettingsRowIconBadge.symbolPointSize, 14)
        XCTAssertEqual(SettingsRowIconBadge.backgroundOpacity, 0.13, accuracy: 0.0001)
        XCTAssertEqual(SettingsRowIconBadge.titleSpacing, 13)
    }
    @MainActor func testSettingsRowIconBadgeRendersExact28x28FrameAcrossColorSchemes() throws {
        for row in MineAboutRowIconSpec.allRows {
            for scheme in [ColorScheme.light, ColorScheme.dark] {
                let badge = SettingsRowIconBadge(systemImage: row.systemImage, color: row.tone.color)
                    .environment(\.colorScheme, scheme)
                let size = try idealSize(badge)
                XCTAssertEqual(size.width, SettingsRowIconBadge.sideLength, accuracy: 0.5)
                XCTAssertEqual(size.height, SettingsRowIconBadge.sideLength, accuracy: 0.5)
            }
        }
    }
    @MainActor private func idealSize<Content: View>(_ view: Content) throws -> CGSize {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage)
        return image.size
    }
}
