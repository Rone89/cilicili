import Foundation
import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class DynamicInteractionAndDetailTests: XCTestCase {
    func testDynamicFeedBodyUsesProductionReadingSpacing() {
        let input = DynamicAttributedTextInput.dynamicFeedBody(segments: [.text("正文")], emoteSize: 23, maxLines: 6)
        XCTAssertEqual(FeedTypography.bodyLineSpacing, 3)
        XCTAssertEqual(input.lineSpacing, 3)
        XCTAssertEqual(FeedTypography.primaryTextSize, 15)
    }
    func testDynamicBodyUsesSeventeenPointRegularBodyRole() {
        let role = AppTypography.Role.dynamicBody
        XCTAssertEqual(role.pointSize, 17)
        XCTAssertEqual(role.nativeUITextStyle, .body)
        XCTAssertNil(role.nativeWeight)
    }
    func testRetiredTypographyExperimentKeysAreCleared() {
        let suiteName = "cc.bili.tests.retired-typography-experiments.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let retiredKeys = [
            "cc.bili.display.unifiedAppTypographyExperimentEnabled.v1",
            "cc.bili.experimental.dynamicFeedLargeTypography.v1", "cc.bili.experimental.systemTextStyle.v1",
            "cc.bili.experimental.dynamicFeedAccurateExpansion.v1",
            "cc.bili.experimental.dynamicFeedPiliPlusLineSpacing.v1", "cc.bili.experimental.dynamicBodySystemStyle.v1",
        ]
        retiredKeys.forEach { defaults.set(true, forKey: $0) }
        _ = LibraryStore(userDefaults: defaults)
        for key in retiredKeys { XCTAssertNil(defaults.object(forKey: key)) }
    }
    func testRetiredMineSettingsSearchExperimentPreferenceIsCleared() {
        let suiteName = "cc.bili.tests.retired-mine-search-experiment.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let key = "cc.bili.experimental.mineSettingsSearch.v1"
        defaults.set(false, forKey: key)
        _ = LibraryStore(userDefaults: defaults)
        XCTAssertNil(defaults.object(forKey: key))
    }
    func testDynamicCommentHitAreaVisualizationExperimentDefaultsOffAndPersists() {
        let suiteName = "cc.bili.tests.dynamic-comment-hit-area.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let initialStore = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(initialStore.dynamicCommentHitAreaVisualizationExperimentEnabled)
        initialStore.setDynamicCommentHitAreaVisualizationExperimentEnabled(true)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).dynamicCommentHitAreaVisualizationExperimentEnabled)
        initialStore.setDynamicCommentHitAreaVisualizationExperimentEnabled(false)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).dynamicCommentHitAreaVisualizationExperimentEnabled)
    }
    func testStandardPageInsetAdaptsToScreenWidth() {
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 375), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 390), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 393), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 402), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 413.5), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 414), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 428), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 430), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 440), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 768), 16)
        XCTAssertEqual(LibraryStore.standardPageHorizontalInset(forWidth: 0), 16)
        let compactMetrics = HomeFeedLayoutMetrics(mode: .doubleColumn, containerWidth: 393)
        XCTAssertEqual(compactMetrics.feedHorizontalPadding, 12)
        XCTAssertEqual(compactMetrics.singleColumnHorizontalPadding, 16)
        XCTAssertEqual(compactMetrics.doubleColumnSpacing, 10)
        let regularMetrics = HomeFeedLayoutMetrics(mode: .doubleColumn, containerWidth: 440)
        XCTAssertEqual(regularMetrics.feedHorizontalPadding, 12)
        XCTAssertEqual(regularMetrics.singleColumnHorizontalPadding, 16)
        XCTAssertEqual(regularMetrics.doubleColumnSpacing, 10)
    }
    func testVideoDetailActionButtonStyleDefaultsPlainAndPersists() {
        let suiteName = "cc.bili.tests.video-detail-inline-actions-style.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let initialStore = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(initialStore.videoDetailActionButtonStyle, .plain)
        initialStore.setVideoDetailActionButtonStyle(.liquidGlass)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).videoDetailActionButtonStyle, .liquidGlass)
        initialStore.setVideoDetailActionButtonStyle(.plain)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).videoDetailActionButtonStyle, .plain)
    }
    func testShowsVideoDetailActionCountsDefaultsOffPersistsAndExportsInBackup() throws {
        let suiteName = "cc.bili.tests.video-detail-shows-action-counts.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let initialStore = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(initialStore.showsVideoDetailActionCounts, "显示操作按钮数量开关必须默认开启")
        XCTAssertTrue(RootRuntimeSettingsSnapshot(libraryStore: initialStore).showsVideoDetailActionCounts)

        initialStore.setShowsVideoDetailActionCounts(false)
        XCTAssertFalse(initialStore.showsVideoDetailActionCounts)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).showsVideoDetailActionCounts)

        let archive = SettingsBackupService.exportArchive(from: defaults)
        XCTAssertEqual(archive.entries["cc.bili.videoDetail.showsActionCounts.v1"], .bool(false))

        let restoreSuite = "cc.bili.tests.video-detail-shows-action-counts-restore.\(UUID().uuidString)"
        let restoreDefaults = UserDefaults(suiteName: restoreSuite)!
        defer { restoreDefaults.removePersistentDomain(forName: restoreSuite) }
        let restoredStore = LibraryStore(userDefaults: restoreDefaults)
        XCTAssertTrue(restoredStore.showsVideoDetailActionCounts)
        try SettingsBackupService.importArchive(archive, into: restoreDefaults)
        restoredStore.reloadPreferencesFromUserDefaults()
        XCTAssertFalse(restoredStore.showsVideoDetailActionCounts)

        initialStore.setShowsVideoDetailActionCounts(true)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).showsVideoDetailActionCounts)
    }
    func testVideoDetailActionCountFormatterZeroCollapseAndOptimisticReconciliation() {
        XCTAssertNil(VideoDetailActionCountFormatter.badgeText(for: nil), "加载中 nil 应自动收敛为纯图标")
        XCTAssertNil(VideoDetailActionCountFormatter.badgeText(for: 0), "零值应自动收敛为纯图标，不显示 0")
        XCTAssertNil(VideoDetailActionCountFormatter.badgeText(for: -3))
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 12), "12")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 999), "999")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 1_000), "1k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 2_200), "2.2k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 4_206), "4.2k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 18_420), "18k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 100_000), "100k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 999_999), "999k")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 1_000_000), "1m")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 1_286_000), "1.2m")
        XCTAssertEqual(VideoDetailActionCountFormatter.badgeText(for: 12_000_000), "12m")

        for width in [CGFloat(342), 358, 370, 408, 596, 768] {
            let capsuleLayout = VideoDetailActionCapsuleStripLayout(contentWidth: width)
            XCTAssertEqual(capsuleLayout.avatarWidth, 44, accuracy: 0.001)
            XCTAssertEqual(capsuleLayout.capsuleWidth, 78, accuracy: 0.001, "常规与宽屏下胶囊长度应固定一致为 78pt")
            XCTAssertEqual(
                VideoDetailActionCapsuleStripLayout.capsuleVisualHeight,
                capsuleLayout.avatarWidth,
                accuracy: 0.001,
                "胶囊视觉高度必须与 44pt 头像按钮高度完全一致"
            )
            XCTAssertEqual(capsuleLayout.moreWidth, 44, accuracy: 0.001, "更多圆钮直径应与 44pt 头像及胶囊高度一致")
            let expectedSpacing = (width - 44 - 78 * 3 - 44) / 4
            XCTAssertEqual(capsuleLayout.itemSpacing, expectedSpacing, accuracy: 0.001, "五个按钮之间的四段间距必须严格相等")
            XCTAssertEqual(capsuleLayout.contentGroupWidth, width, accuracy: 0.001)
        }
        for narrowWidth in [CGFloat(160), 280] {
            let narrowLayout = VideoDetailActionCapsuleStripLayout(contentWidth: narrowWidth)
            XCTAssertLessThanOrEqual(narrowLayout.contentGroupWidth, narrowWidth + 0.001)
            XCTAssertGreaterThan(narrowLayout.capsuleWidth, 0)
        }

        let baseStat = VideoStat(view: 1000, danmaku: 5, reply: 8, like: 12, coin: 0, favorite: 3)
        let seed = VideoItem(
            bvid: "BV1TestCount", aid: 1001, title: "计数测试", pic: nil, desc: nil, duration: 60, pubdate: nil,
            owner: VideoOwner(mid: 9, name: "UP", face: nil), stat: baseStat, cid: 1, pages: nil, dimension: nil)
        let optimistic = seed.updatingInteractionCounts(likeDelta: 1, coinDelta: 2, favoriteDelta: -1)
        XCTAssertEqual(optimistic.stat?.like, 13)
        XCTAssertEqual(optimistic.stat?.coin, 2)
        XCTAssertEqual(optimistic.stat?.favorite, 2)

        let confirmation = VideoDetailInteractionMutationConfirmation(
            kind: .like,
            state: VideoInteractionState(isLiked: true, coinCount: 2, isFavorited: false, isFollowing: false),
            previousStat: baseStat,
            optimisticStat: optimistic.stat
        )
        // CDN 尚未刷新仍返回旧值 12 时，应保留乐观更新后的 13 防止数字回跳
        let staleReconciled = confirmation.reconcilingStat(baseStat)
        XCTAssertEqual(staleReconciled?.like, 13)
        XCTAssertEqual(staleReconciled?.coin, 2)
        XCTAssertEqual(staleReconciled?.favorite, 2)

        // CDN 已返回更新后的真实计数 20 时，应采用最新服务端数值
        let freshServerStat = VideoStat(view: 1020, danmaku: 5, reply: 8, like: 20, coin: 5, favorite: 4)
        let freshReconciled = confirmation.reconcilingStat(freshServerStat)
        XCTAssertEqual(freshReconciled?.like, 20)
        XCTAssertEqual(freshReconciled?.coin, 5)
        XCTAssertEqual(freshReconciled?.favorite, 4)
    }
    func testVideoDetailActionStripFitsCompactAndWideWidthsWithoutOverflowWhenCountsToggled() async throws {
        let deps = AppDependencies()
        let owner = VideoOwner(mid: 42, name: "测试 UP", face: nil)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)

        for width in [CGFloat(358), CGFloat(596)] {
            for showsCounts in [false, true] {
                for style in [VideoDetailActionButtonStyle.liquidGlass, .plain] {
                    let model = VideoDetailActionStripModel(
                        owner: owner, aid: 101, canFavorite: true,
                        shareURL: URL(string: "https://www.bilibili.com/video/BV1test"),
                        shareSubject: "测试", shareMessage: "测试", contentWidth: width,
                        isFollowing: false, isLiked: true, isCoined: false, isFavorited: true,
                        coinCount: 0, isMutatingLike: false, isMutatingCoin: false,
                        isMutatingFavorite: false, isMutatingFollow: false,
                        likeCount: 1_286_000, totalCoinCount: 0, favoriteCount: 891_000,
                        shareCount: 12_300
                    )
                    let root = VideoDetailActionStrip(
                        model: model, onFollow: {}, onLike: {}, onCoin: {}, onFavorite: {}, onRepost: {}
                    )
                    .environment(\.showsVideoDetailActionCounts, showsCounts)
                    .environment(\.videoDetailActionButtonStyle, style)
                    .environmentObject(deps)
                    .environmentObject(deps.libraryStore).environment(deps.libraryStore)
                    .environmentObject(deps.sessionStore)

                    let host = UIHostingController(rootView: root)
                    host.safeAreaRegions = []
                    let window = UIWindow(windowScene: scene)
                    window.frame = CGRect(x: 0, y: 0, width: width + 32, height: 140)
                    window.rootViewController = host
                    window.makeKeyAndVisible()
                    try await Task.sleep(for: .milliseconds(80))
                    host.view.layoutIfNeeded()

                    let usesWide = VideoDetailActionStripLayoutPolicy.usesWideOwnerCapsuleStrip(
                        contentWidth: width, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
                    let expectedHeight: CGFloat = usesWide
                        ? VideoDetailActionStrip.Metrics.rowHeight
                        : VideoDetailActionStrip.Metrics.rowHeight * 2
                            + VideoDetailSummarySpacingPolicy.compactOwnerToActions
                    let fitted = host.sizeThatFits(in: CGSize(width: width, height: 140))
                    XCTAssertEqual(
                        fitted.height, expectedHeight, accuracy: 1.0,
                        "操作栏高度在 showsCounts=\(showsCounts), style=\(style), width=\(width) 下必须保持 \(expectedHeight)pt 零纵向增高"
                    )
                    XCTAssertLessThanOrEqual(
                        fitted.width, width + 1.0,
                        "操作栏总宽 \(fitted.width) 不得超出容器宽度 \(width)"
                    )
                    window.isHidden = true
                    window.rootViewController = nil
                }
            }
        }
    }
    func testActionCountCapsuleMaintainsHighContrastGlyphsWhenWindowUsesDarkStatusBarOverride() async throws {
        let deps = AppDependencies()
        let owner = VideoOwner(mid: 42, name: "测试 UP", face: nil)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let width: CGFloat = 390

        for style in [VideoDetailActionButtonStyle.liquidGlass, .plain] {
            let model = VideoDetailActionStripModel(
                owner: owner, aid: 101, canFavorite: true,
                shareURL: URL(string: "https://www.bilibili.com/video/BV1test"),
                shareSubject: "测试", shareMessage: "测试", contentWidth: width,
                isFollowing: false, isLiked: false, isCoined: false, isFavorited: false,
                coinCount: 0, isMutatingLike: false, isMutatingCoin: false,
                isMutatingFavorite: false, isMutatingFollow: false,
                likeCount: 37, totalCoinCount: 0, favoriteCount: 30
            )
            let root = ZStack {
                Color(white: 0.96)
                VideoDetailActionStrip(
                    model: model, onFollow: {}, onLike: {}, onCoin: {}, onFavorite: {}
                )
            }
            .frame(width: width + 24, height: 68)
            .environment(\.colorScheme, .light)
            .environment(\.showsVideoDetailActionCounts, true)
            .environment(\.videoDetailActionButtonStyle, style)
            .environmentObject(deps)
            .environmentObject(deps.libraryStore).environment(deps.libraryStore)
            .environmentObject(deps.sessionStore)

            let host = UIHostingController(rootView: root)
            host.safeAreaRegions = []
            let window = UIWindow(windowScene: scene)
            // 还原播放页在浅色模式下为保持白色状态栏而在窗口级设置的 .dark userInterfaceStyle
            window.overrideUserInterfaceStyle = .dark
            window.frame = CGRect(x: 0, y: 0, width: width + 24, height: 68)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            try await Task.sleep(for: .milliseconds(160))
            host.view.layoutIfNeeded()

            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let rawCGImage = try XCTUnwrap(image.cgImage)
            let pixelWidth = rawCGImage.width
            let pixelHeight = rawCGImage.height
            let bpp = 4
            let bytesPerRow = pixelWidth * bpp
            var rgbaBuffer = [UInt8](repeating: 255, count: pixelHeight * bytesPerRow)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            let ctx = try XCTUnwrap(
                CGContext(
                    data: &rgbaBuffer, width: pixelWidth, height: pixelHeight,
                    bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo
                )
            )
            ctx.draw(rawCGImage, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

            // 采样第一个未选中点赞圆钮及其右上角角标（"37"）区域的最小像素亮度，确保图标与角标在浅色模式下未被窗口级 .dark 覆盖反白
            let layout = VideoDetailActionStripLayout(contentWidth: width)
            let likeOriginX = 12 + layout.avatarColumnWidth + layout.avatarActionSpacing
            let likeMinX = Int(likeOriginX * format.scale)
            let likeMaxX = Int((likeOriginX + layout.columnWidth + 12) * format.scale)
            let minY = Int(8 * format.scale)
            let maxY = Int(56 * format.scale)

            var darkestLuma: Double = 1.0
            var brightestLuma: Double = 0.0
            for y in max(0, minY)..<min(pixelHeight, maxY) {
                for x in max(0, likeMinX)..<min(pixelWidth, likeMaxX) {
                    let offset = y * bytesPerRow + x * bpp
                    let r = Double(rgbaBuffer[offset]) / 255.0
                    let g = Double(rgbaBuffer[offset + 1]) / 255.0
                    let b = Double(rgbaBuffer[offset + 2]) / 255.0
                    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                    darkestLuma = min(darkestLuma, luma)
                    brightestLuma = max(brightestLuma, luma)
                }
            }
            if style == .liquidGlass {
                XCTAssertLessThan(
                    darkestLuma, 0.25,
                    "liquidGlass 下圆钮与角标应保持系统 .primary 清晰主色 (darkest=\(darkestLuma), brightest=\(brightestLuma))"
                )
                XCTAssertGreaterThan(
                    brightestLuma - darkestLuma, 0.60,
                    "liquidGlass 下角标文字与底色亮度差 \(brightestLuma - darkestLuma) 应保持高对比清晰度"
                )
            } else {
                // The renderer stores 8-bit channels. Compare against the nearest
                // representable value of the intended 0.24 minimum.
                XCTAssertGreaterThanOrEqual(
                    (darkestLuma * 255).rounded(), (0.24 * 255).rounded(),
                    "plain 普通样式应保持柔和次级灰而非死黑 (darkest=\(darkestLuma))"
                )
                XCTAssertLessThan(
                    darkestLuma, 0.62,
                    "plain 普通样式角标与图标不得因窗口 .dark 覆盖反白消失 (darkest=\(darkestLuma))"
                )
                XCTAssertGreaterThan(
                    brightestLuma - darkestLuma, 0.28,
                    "plain 普通样式角标文字与底色仍需保持清晰可读对比度 (diff=\(brightestLuma - darkestLuma))"
                )
            }
        }
    }
    func testVideoDetailInlineActionsUseExpandedTouchTarget() {
        let layout = VideoDetailActionStripLayout(contentWidth: 390)
        XCTAssertEqual(layout.rowHeight, 44)
        XCTAssertEqual(layout.actionLabelSide, 32)
        XCTAssertEqual(layout.avatarImageSide, 44)
        XCTAssertEqual(layout.columnWidth, 44)
        XCTAssertEqual(layout.avatarActionSpacing, 42.5, accuracy: 0.001)
        XCTAssertEqual(layout.actionSpacing, 42.5, accuracy: 0.001)
        XCTAssertEqual(layout.contentGroupWidth, 390, accuracy: 0.001)
        XCTAssertEqual(layout.rowHeight, VideoDetailActionStrip.Metrics.rowHeight)
    }
    func testRetiredVideoDetailExperimentPreferencesAreCleared() {
        let suiteName = "cc.bili.tests.retired-video-detail-experiments.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let retiredKeys = [
            "cc.bili.experimental.videoDetailInteractiveScrollCollapse.v1",
            "cc.bili.experimental.videoDetailInitialAspectRatio.v1",
            "cc.bili.experimental.dynamicDetailHorizontalInset.v1",
            "cc.bili.experimental.videoDetailInlineActionsPlainStyle.v1",
        ]
        retiredKeys.forEach { defaults.set(true, forKey: $0) }
        _ = LibraryStore(userDefaults: defaults)
        for key in retiredKeys { XCTAssertNil(defaults.object(forKey: key)) }
    }
    func testRetiredSocialExperimentPreferencesAreCleared() {
        let suiteName = "cc.bili.tests.retired-social-experiments.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let retiredKeys = [
            "cc.bili.experimental.videoDetailToolbarCommentComposer.v1",
            "cc.bili.experimental.commentSheetPrimaryAuthorName.v1", "cc.bili.dynamic.realLikeExperimentEnabled.v1",
            "cc.bili.comment.likeExperimentEnabled.v1", "cc.bili.dynamic.imageTextDetailExperimentEnabled.v1",
            "cc.bili.dynamic.commentPublishExperimentEnabled.v1",
            "cc.bili.dynamic.commentReplyPublishExperimentEnabled.v1",
            "cc.bili.experimental.dynamicDetailCommentSpacing.v1", "cc.bili.experimental.scrollMinimizingTabBar.v1",
            "cc.bili.experimental.videoDetailToolbarCommentComposer.v1",
            "cc.bili.experimental.commentSheetPrimaryAuthorName.v1",
        ]
        retiredKeys.forEach { defaults.set(false, forKey: $0) }
        _ = LibraryStore(userDefaults: defaults)
        for key in retiredKeys { XCTAssertNil(defaults.object(forKey: key)) }
    }
    func testDynamicCommentComposerTargetSeparatesTopLevelAndReplyDrafts() {
        let topLevel = DynamicCommentComposerTarget.dynamic
        let rootReply = DynamicCommentComposerTarget(rootID: 101, parentID: 101, authorName: "根评论作者")
        let nestedReply = DynamicCommentComposerTarget(rootID: 101, parentID: 202, authorName: "楼中楼作者")
        XCTAssertEqual(topLevel.id, "dynamic")
        XCTAssertEqual(rootReply.id, "reply:101:101")
        XCTAssertEqual(nestedReply.id, "reply:101:202")
        XCTAssertNotEqual(rootReply, nestedReply)
        XCTAssertEqual(topLevel.title, "发表评论")
        XCTAssertEqual(nestedReply.title, "回复 @楼中楼作者")
        XCTAssertEqual(nestedReply.prompt, "回复 @楼中楼作者…")
    }
    func testOptimisticStateUpdatesLikeCountAndReturnsToOriginalState() {
        let original = DynamicLikeDisplayState(isLiked: false, likeCount: 7)
        let liked = original.toggled()
        XCTAssertEqual(liked, DynamicLikeDisplayState(isLiked: true, likeCount: 8))
        XCTAssertEqual(liked.toggled(), original)
    }
    func testCommentLikeOptimisticStateUpdatesAndClampsAtZero() {
        let original = CommentLikeDisplayState(isLiked: false, likeCount: 7)
        let liked = original.toggled()
        XCTAssertEqual(liked, CommentLikeDisplayState(isLiked: true, likeCount: 8))
        XCTAssertEqual(liked.toggled(), original)
        XCTAssertEqual(
            CommentLikeDisplayState(isLiked: true, likeCount: 0).toggled(),
            CommentLikeDisplayState(isLiked: false, likeCount: 0))
    }
    func testDetailNavigationSupportsImageTextPureTextAndForwardDynamics() {
        XCTAssertTrue(
            DynamicFeedCardDisplayModel.supportsDetailNavigation(
                hasTopLevelText: false, imageCount: 1, isForward: false, hasVideo: false, hasLive: false,
                hasPaidContent: false))
        XCTAssertTrue(
            DynamicFeedCardDisplayModel.supportsDetailNavigation(
                hasTopLevelText: true, imageCount: 0, isForward: false, hasVideo: false, hasLive: false,
                hasPaidContent: false))
        XCTAssertTrue(
            DynamicFeedCardDisplayModel.supportsDetailNavigation(
                hasTopLevelText: false, imageCount: 0, isForward: true, hasVideo: true, hasLive: true,
                hasPaidContent: true))
        XCTAssertFalse(
            DynamicFeedCardDisplayModel.supportsDetailNavigation(
                hasTopLevelText: true, imageCount: 1, isForward: false, hasVideo: true, hasLive: false,
                hasPaidContent: false))
        XCTAssertFalse(
            DynamicFeedCardDisplayModel.supportsDetailNavigation(
                hasTopLevelText: true, imageCount: 1, isForward: false, hasVideo: false, hasLive: true,
                hasPaidContent: false))
        XCTAssertFalse(
            DynamicFeedCardDisplayModel.supportsDetailNavigation(
                hasTopLevelText: true, imageCount: 1, isForward: false, hasVideo: false, hasLive: false,
                hasPaidContent: true))
        XCTAssertFalse(
            DynamicFeedCardDisplayModel.supportsDetailNavigation(
                hasTopLevelText: false, imageCount: 0, isForward: false, hasVideo: false, hasLive: false,
                hasPaidContent: false))
    }
    func testUnlikeNeverProducesNegativeCount() {
        let state = DynamicLikeDisplayState(isLiked: true, likeCount: 0)
        XCTAssertEqual(state.toggled(), DynamicLikeDisplayState(isLiked: false, likeCount: 0))
    }
    func testCommentsSkeletonFitsDuoSplitColumnWithoutEdgeClipping() async throws {
        let spacing = VideoDetailSkeletonStyle.commentLineSpacing
        for availableWidth in [CGFloat(0), 120, 210, 243, 305, 380] {
            let metrics = CommentSkeletonColumnMetrics(availableWidth: availableWidth)
            if availableWidth >= spacing * 3 {
                XCTAssertLessThanOrEqual(
                    metrics.nameWidth + metrics.metaWidth + metrics.likeWidth + spacing * 3,
                    availableWidth + 0.001,
                    "骨架屏首行三段色块总宽在 availableWidth=\(availableWidth) 下不得溢出"
                )
            }
            XCTAssertLessThanOrEqual(metrics.bodyShortWidth, availableWidth + 0.001)
            XCTAssertLessThanOrEqual(metrics.replyWidth, availableWidth + 0.001)
        }

        let wideMetrics = CommentSkeletonColumnMetrics(availableWidth: 320)
        XCTAssertEqual(wideMetrics.nameWidth, VideoDetailSkeletonStyle.commentNameWidth)
        XCTAssertEqual(wideMetrics.metaWidth, VideoDetailSkeletonStyle.commentMetaWidth)
        XCTAssertEqual(wideMetrics.likeWidth, VideoDetailSkeletonStyle.commentLikeWidth)
        XCTAssertEqual(wideMetrics.bodyShortWidth, VideoDetailSkeletonStyle.commentBodyShortWidth)
        XCTAssertEqual(wideMetrics.replyWidth, VideoDetailSkeletonStyle.commentReplyWidth)

        let duoSplitMetrics = CommentSkeletonColumnMetrics(availableWidth: 210)
        XCTAssertGreaterThanOrEqual(duoSplitMetrics.likeWidth, 28)
        XCTAssertLessThan(duoSplitMetrics.bodyShortWidth, duoSplitMetrics.bodyFullWidth - 36)

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let pad: CGFloat = 16
        for paneWidth in [CGFloat(288), CGFloat(323)] {
            let vc = UIViewController()
            vc.view.backgroundColor = .black
            let cell = VideoDetailCommentSkeletonNativeTableViewCell(style: .default, reuseIdentifier: "skeleton-test")
            cell.configure(horizontalPadding: pad, displayScale: 2)
            let cellHeight = max(
                VideoDetailCommentSkeletonNativeTableViewCell.measureHeight(displayScale: 2), 420)
            cell.frame = CGRect(x: 0, y: 0, width: paneWidth, height: cellHeight)
            vc.view.addSubview(cell)

            let window = UIWindow(windowScene: scene)
            window.overrideUserInterfaceStyle = .dark
            window.backgroundColor = .black
            window.frame = CGRect(x: 0, y: 0, width: paneWidth, height: cellHeight)
            window.rootViewController = vc
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            try await Task.sleep(for: .milliseconds(120))
            vc.view.layoutIfNeeded()
            cell.layoutIfNeeded()

            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            format.preferredRange = .standard
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let rawCGImage = try XCTUnwrap(image.cgImage)
            let pixelWidth = rawCGImage.width
            let pixelHeight = rawCGImage.height
            let bpp = 4
            let bytesPerRow = pixelWidth * bpp
            var rgbaBuffer = [UInt8](repeating: 0, count: pixelHeight * bytesPerRow)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            let ctx = try XCTUnwrap(
                CGContext(
                    data: &rgbaBuffer, width: pixelWidth, height: pixelHeight,
                    bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo
                )
            )
            ctx.draw(rawCGImage, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

            func lumaAt(ptX: CGFloat, ptY: CGFloat) -> Double {
                let px = min(max(Int((ptX * format.scale).rounded()), 0), pixelWidth - 1)
                let py = min(max(Int((ptY * format.scale).rounded()), 0), pixelHeight - 1)
                let offset = py * bytesPerRow + px * bpp
                let r = Double(rgbaBuffer[offset]) / 255.0
                let g = Double(rgbaBuffer[offset + 1]) / 255.0
                let b = Double(rgbaBuffer[offset + 2]) / 255.0
                return 0.2126 * r + 0.7152 * g + 0.0722 * b
            }

            var leftMarginMaxLuma = 0.0
            var rightMarginMaxLuma = 0.0
            for y in stride(from: CGFloat(6), through: CGFloat(420), by: 2) {
                for x in stride(from: CGFloat(1), through: pad - 3, by: 2) {
                    leftMarginMaxLuma = max(leftMarginMaxLuma, lumaAt(ptX: x, ptY: y))
                }
                for x in stride(from: paneWidth - pad + 3, through: paneWidth - 1, by: 2) {
                    rightMarginMaxLuma = max(rightMarginMaxLuma, lumaAt(ptX: x, ptY: y))
                }
            }

            XCTAssertLessThan(
                leftMarginMaxLuma, 0.03,
                "Duo 横屏分栏 width=\(paneWidth) 左侧内边距区不得出现被左移裁切的骨架头像像素 (maxLuma=\(leftMarginMaxLuma))"
            )
            XCTAssertLessThan(
                rightMarginMaxLuma, 0.03,
                "Duo 横屏分栏 width=\(paneWidth) 右侧内边距区不得出现越界裁切的骨架色块像素 (maxLuma=\(rightMarginMaxLuma))"
            )

            let avatarCenterX = pad + VideoDetailSkeletonStyle.commentAvatarSize / 2
            let avatarCenterY = VideoDetailSkeletonStyle.commentRowVerticalPadding
                + VideoDetailSkeletonStyle.commentAvatarSize / 2
            XCTAssertGreaterThan(
                lumaAt(ptX: avatarCenterX, ptY: avatarCenterY), 0.08,
                "width=\(paneWidth) 下 38pt 圆形骨架头像应完整落在 x=\(pad)...\(pad + 38) 区间内"
            )

            let likeSampleX = paneWidth - pad - 10
            let likeSampleY = VideoDetailSkeletonStyle.commentRowVerticalPadding
                + VideoDetailSkeletonStyle.commentNameHeight / 2
            XCTAssertGreaterThan(
                lumaAt(ptX: likeSampleX, ptY: likeSampleY), 0.08,
                "width=\(paneWidth) 下右上角点赞骨架色块应完整贴齐右内边距内侧而不越界"
            )
        }

        let sheetSkeletonHost = UIHostingController(
            rootView: CommentLoadingSkeletonList()
                .padding(.horizontal, 20)
                .frame(width: 307, alignment: .leading)
        )
        sheetSkeletonHost.safeAreaRegions = []
        let fittedSheetSkeleton = sheetSkeletonHost.sizeThatFits(in: CGSize(width: 307, height: 600))
        XCTAssertLessThanOrEqual(
            fittedSheetSkeleton.width, 307.5,
            "307pt Duo 分栏回复弹窗骨架屏总宽不得超出弹窗宽度"
        )
    }
}
