import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartEightCraftTests: XCTestCase {
    func testQualityMenuPresentationPolicyUsesNativeCheckmarkStateAndFiltersPseudoBullets() {
        let makeVariant: (Int, String) -> PlayVariant = { quality, title in
            PlayVariant(
                quality: quality, title: title, videoURL: URL(string: "https://example.com/\(quality).mp4"),
                audioURL: nil, videoStream: nil, audioStream: nil, codec: "HEVC", resolution: title, frameRate: "60fps",
                bandwidth: 4_000_000, isHDR: false, badge: nil)
        }
        let selected = VideoDetailPlaybackQualityMenuItem(
            variant: makeVariant(80, "1080P"), title: "1080P 高清", subtitle: "硬解 DASH",
            systemImage: "largecircle.fill.circle", isDisabled: false)
        let unselected = VideoDetailPlaybackQualityMenuItem(
            variant: makeVariant(64, "720P"), title: "720P 高清", subtitle: "硬解 DASH",
            systemImage: "circle", isDisabled: false)
        let locked = VideoDetailPlaybackQualityMenuItem(
            variant: makeVariant(112, "1080P+"), title: "1080P 高码率", subtitle: nil,
            systemImage: "lock.fill", isDisabled: true)
        let pending = VideoDetailPlaybackQualityMenuItem(
            variant: makeVariant(120, "4K"), title: "4K 超清", subtitle: "HEVC DASH",
            systemImage: "arrow.triangle.2.circlepath", isDisabled: true)

        XCTAssertTrue(VideoDetailQualityMenuPresentationPolicy.isSelected(selected))
        XCTAssertEqual(VideoDetailQualityMenuPresentationPolicy.menuActionState(for: selected), .on)
        XCTAssertNil(VideoDetailQualityMenuPresentationPolicy.statusSystemImage(for: selected))

        XCTAssertFalse(VideoDetailQualityMenuPresentationPolicy.isSelected(unselected))
        XCTAssertEqual(VideoDetailQualityMenuPresentationPolicy.menuActionState(for: unselected), .off)
        XCTAssertNil(VideoDetailQualityMenuPresentationPolicy.statusSystemImage(for: unselected))

        XCTAssertFalse(VideoDetailQualityMenuPresentationPolicy.isSelected(locked))
        XCTAssertEqual(VideoDetailQualityMenuPresentationPolicy.menuActionState(for: locked), .off)
        XCTAssertEqual(VideoDetailQualityMenuPresentationPolicy.statusSystemImage(for: locked), "lock.fill")

        XCTAssertFalse(VideoDetailQualityMenuPresentationPolicy.isSelected(pending))
        XCTAssertEqual(VideoDetailQualityMenuPresentationPolicy.menuActionState(for: pending), .off)
        XCTAssertEqual(
            VideoDetailQualityMenuPresentationPolicy.statusSystemImage(for: pending), "arrow.triangle.2.circlepath")
    }

    func testSubtitlePresentationPolicyCoversAccessibilityLabelTracksSectionAndEmptyState() {
        XCTAssertEqual(VideoDetailSubtitlePresentationPolicy.rowAccessibilityLabel(title: "中文", isAI: false), "中文")
        XCTAssertEqual(
            VideoDetailSubtitlePresentationPolicy.rowAccessibilityLabel(title: "中文", isAI: true), "中文（AI 字幕）")
        XCTAssertFalse(VideoDetailSubtitlePresentationPolicy.showsTracksSection(trackCount: 0))
        XCTAssertTrue(VideoDetailSubtitlePresentationPolicy.showsTracksSection(trackCount: 2))
        XCTAssertTrue(
            VideoDetailSubtitlePresentationPolicy.showsEmptyTracksHint(
                trackCount: 0, isLoading: false, errorMessage: nil))
        XCTAssertFalse(
            VideoDetailSubtitlePresentationPolicy.showsEmptyTracksHint(
                trackCount: 0, isLoading: true, errorMessage: nil))
        XCTAssertFalse(
            VideoDetailSubtitlePresentationPolicy.showsEmptyTracksHint(
                trackCount: 0, isLoading: false, errorMessage: "字幕轨加载失败"))
        XCTAssertFalse(
            VideoDetailSubtitlePresentationPolicy.showsEmptyTracksHint(
                trackCount: 1, isLoading: false, errorMessage: nil))
    }

    func testPlaybackSettingsLayoutPolicyAdaptsGridColumnsSpeedWrapAndToastDuration() {
        XCTAssertEqual(PlaybackSettingsLayoutPolicy.quickActionsColumnCount(isAccessibilitySize: false), 4)
        XCTAssertEqual(PlaybackSettingsLayoutPolicy.quickActionsColumnCount(isAccessibilitySize: true), 2)
        XCTAssertFalse(PlaybackSettingsLayoutPolicy.usesWrappingSpeedLayout(isAccessibilitySize: false))
        XCTAssertTrue(PlaybackSettingsLayoutPolicy.usesWrappingSpeedLayout(isAccessibilitySize: true))
        XCTAssertGreaterThanOrEqual(PlaybackSettingsLayoutPolicy.quickTileMinHeight, 68)
        XCTAssertGreaterThanOrEqual(PlaybackSettingsLayoutPolicy.selectorPillMinHeight, 36)
        XCTAssertEqual(
            PlaybackSettingsLayoutPolicy.toastDurationSeconds(isVoiceOverRunning: false, isSwitchControlRunning: false),
            2.0)
        XCTAssertEqual(
            PlaybackSettingsLayoutPolicy.toastDurationSeconds(isVoiceOverRunning: true, isSwitchControlRunning: false),
            5.0)
        XCTAssertEqual(
            PlaybackSettingsLayoutPolicy.toastDurationSeconds(isVoiceOverRunning: false, isSwitchControlRunning: true),
            5.0)
    }

    @MainActor func testAccountRoleBadgeAndCopyPolicyCoversMultiAccountIdentityAndLogoutWording() {
        let singleMainBadges = AccountRoleBadgePolicy.badges(
            forAccountMID: 1001, mainMID: 1001, playbackMID: 1001, dynamicFeedMID: 1001, interactionMID: 1001,
            accountCount: 1)
        XCTAssertEqual(singleMainBadges, [AccountRoleBadge(id: "main", title: "主账号", emphasis: .primary)])
        XCTAssertFalse(AccountRoleBadgePolicy.showsManagementMenu(forAccountMID: 1001, mainMID: 1001))

        let delegatedSecondaryBadges = AccountRoleBadgePolicy.badges(
            forAccountMID: 2002, mainMID: 1001, playbackMID: 2002, dynamicFeedMID: 1001, interactionMID: 2002,
            accountCount: 2)
        XCTAssertEqual(
            delegatedSecondaryBadges,
            [
                AccountRoleBadge(id: "playback", title: "播放", emphasis: .secondary),
                AccountRoleBadge(id: "interaction", title: "互动", emphasis: .secondary),
            ])
        XCTAssertTrue(AccountRoleBadgePolicy.showsManagementMenu(forAccountMID: 2002, mainMID: 1001))
        XCTAssertEqual(AccountRoleBadgePolicy.accessibilityRolesSummary(badges: delegatedSecondaryBadges), "播放、互动")

        let idleSecondaryBadges = AccountRoleBadgePolicy.badges(
            forAccountMID: 3003, mainMID: 1001, playbackMID: 2002, dynamicFeedMID: 1001, interactionMID: 1001,
            accountCount: 3)
        XCTAssertTrue(idleSecondaryBadges.isEmpty)
        XCTAssertNil(AccountRoleBadgePolicy.accessibilityRolesSummary(badges: idleSecondaryBadges))

        let singleLogout = AccountManagementCopyPolicy.logoutConfirmationCopy(accountCount: 1)
        XCTAssertEqual(singleLogout.title, "确认退出登录？")
        XCTAssertEqual(singleLogout.confirmButton, "退出登录")

        let multiLogout = AccountManagementCopyPolicy.logoutConfirmationCopy(accountCount: 2)
        XCTAssertEqual(multiLogout.title, "确认退出所有账号？")
        XCTAssertEqual(multiLogout.confirmButton, "退出所有账号")

        XCTAssertEqual(WatchHistoryAccountPolicy.playback.title, "视频播放账号")
        XCTAssertFalse(WatchHistoryAccountPolicy.playback.detail.contains("取流"))
        XCTAssertEqual(
            MineSearchCatalog.search("视频播放").map(\.id),
            ["account-management", "home-search-settings", "playback-settings"])
        XCTAssertEqual(MineSearchCatalog.search("动态浏览").map(\.id), ["account-management"])
        XCTAssertEqual(MineSearchCatalog.search("视频取流").map(\.id), ["account-management"])
    }

    func testCommentFreeCopyLayoutPolicyValidatesDuplicatesRegexAndAccessibilityStacking() {
        XCTAssertFalse(CommentFreeCopyLayoutPolicy.usesStackedActionLayout(isAccessibilitySize: false))
        XCTAssertTrue(CommentFreeCopyLayoutPolicy.usesStackedActionLayout(isAccessibilitySize: true))
        XCTAssertEqual(
            CommentFreeCopyLayoutPolicy.validationError(candidate: "广告", existingKeywords: ["广告"]),
            "该屏蔽规则已存在")
        XCTAssertEqual(
            CommentFreeCopyLayoutPolicy.validationError(candidate: "/[abc/", existingKeywords: []),
            "正则表达式格式无效")
        XCTAssertNil(
            CommentFreeCopyLayoutPolicy.validationError(candidate: "/抽奖|带货/", existingKeywords: ["广告"]))
    }

    func testPlayerProgressAccessibilityFormatterSpeaksReadableTimeAndPercent() {
        XCTAssertEqual(
            PlayerProgressAccessibilityFormatter.accessibilityValue(progress: 0.42, duration: 600),
            "04:12 / 10:00（42%）")
        XCTAssertEqual(
            PlayerProgressAccessibilityFormatter.accessibilityValue(progress: 0, duration: 600),
            "00:00 / 10:00（0%）")
        XCTAssertEqual(
            PlayerProgressAccessibilityFormatter.accessibilityValue(progress: 0.5, duration: 7200),
            "1:00:00 / 2:00:00（50%）")
        XCTAssertEqual(
            PlayerProgressAccessibilityFormatter.accessibilityValue(progress: 0.42, duration: nil),
            "42%")
        XCTAssertEqual(
            PlayerProgressAccessibilityFormatter.accessibilityValue(progress: 0.42, duration: 0),
            "42%")
        XCTAssertEqual(
            PlayerProgressAccessibilityFormatter.accessibilityValue(progress: .nan, duration: 600),
            "00:00 / 10:00（0%）")
    }
}
