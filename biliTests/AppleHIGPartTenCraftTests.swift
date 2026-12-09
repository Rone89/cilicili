import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartTenCraftTests: XCTestCase {
    func testPrivateMessageSessionPresentationPolicyProtectsSwipesAndBuildsVoiceOverSummary() {
        XCTAssertFalse(PrivateMessageSessionPresentationPolicy.leadingSwipeAllowsFullSwipe)
        XCTAssertFalse(PrivateMessageSessionPresentationPolicy.trailingSwipeAllowsFullSwipe)

        let rich = PrivateMessageSessionPresentationPolicy.accessibilitySummary(
            actorName: "星穹研究所",
            preview: "今晚八点直播",
            displayTime: "12:40",
            isPinned: true,
            isMuted: true,
            unreadCount: 3)
        XCTAssertEqual(rich, "星穹研究所，已置顶，已免打扰，3 条未读私信，今晚八点直播，12:40")

        let plain = PrivateMessageSessionPresentationPolicy.accessibilitySummary(
            actorName: "测试用户",
            preview: "   ",
            displayTime: nil,
            isPinned: false,
            isMuted: false,
            unreadCount: 0)
        XCTAssertEqual(plain, "测试用户")
    }

    func testPrivateMessageReportEmoteAndBubblePoliciesCoverAccessibilityAndValidation() {
        XCTAssertEqual(PrivateMessageEmoteGridPolicy.columnCount(isAccessibilitySize: false), 5)
        XCTAssertEqual(PrivateMessageEmoteGridPolicy.columnCount(isAccessibilitySize: true), 3)

        XCTAssertFalse(
            PrivateMessageReportPolicy.canSubmit(
                selectedReasonRawValue: nil, otherReasonRawValue: 0, customReason: "", isSubmitting: false))
        XCTAssertFalse(
            PrivateMessageReportPolicy.canSubmit(
                selectedReasonRawValue: 0, otherReasonRawValue: 0, customReason: "   ", isSubmitting: false))
        XCTAssertTrue(
            PrivateMessageReportPolicy.canSubmit(
                selectedReasonRawValue: 0, otherReasonRawValue: 0, customReason: "异常骚扰", isSubmitting: false))
        XCTAssertTrue(
            PrivateMessageReportPolicy.canSubmit(
                selectedReasonRawValue: 4, otherReasonRawValue: 0, customReason: "", isSubmitting: false))
        XCTAssertFalse(
            PrivateMessageReportPolicy.canSubmit(
                selectedReasonRawValue: 4, otherReasonRawValue: 0, customReason: "", isSubmitting: true))
        XCTAssertEqual(
            PrivateMessageReportPolicy.resolvedDescription(
                selectedReasonTitle: "其他问题", isOtherReason: true, customReason: "  广告引流  "),
            "广告引流")
        XCTAssertEqual(
            PrivateMessageReportPolicy.resolvedDescription(
                selectedReasonTitle: "广告骚扰", isOtherReason: false, customReason: "忽略"),
            "广告骚扰")

        XCTAssertEqual(
            PrivateMessageBubbleAccessibilityPolicy.summary(
                isOutgoing: true, isWithdrawn: true, text: "已撤回", hasImage: false),
            "你撤回了一条消息")
        XCTAssertEqual(
            PrivateMessageBubbleAccessibilityPolicy.summary(
                isOutgoing: false, isWithdrawn: true, text: "已撤回", hasImage: false),
            "对方撤回了一条消息")
        XCTAssertEqual(
            PrivateMessageBubbleAccessibilityPolicy.summary(
                isOutgoing: true, isWithdrawn: false, text: "[图片]", hasImage: true),
            "我发送：图片消息")
        XCTAssertEqual(
            PrivateMessageBubbleAccessibilityPolicy.summary(
                isOutgoing: false, isWithdrawn: false, text: "收到啦", hasImage: false),
            "对方发送：收到啦")
    }

    func testAccountLibrarySwipeRemovalAndFolderStatusPoliciesMatchApprovedTradeOff() {
        XCTAssertFalse(AccountLibrarySwipeRemovalPolicy.allowsFullSwipe)

        XCTAssertEqual(
            FavoriteFolderRowPolicy.statusSummary(isDefault: true, hasAttr: true, isPrivate: false),
            "默认 · 公开")
        XCTAssertEqual(
            FavoriteFolderRowPolicy.statusSummary(isDefault: true, hasAttr: true, isPrivate: true),
            "默认 · 私密")
        XCTAssertEqual(
            FavoriteFolderRowPolicy.statusSummary(isDefault: false, hasAttr: true, isPrivate: true),
            "私密")
        XCTAssertEqual(
            FavoriteFolderRowPolicy.statusSummary(isDefault: false, hasAttr: false, isPrivate: false),
            "状态未知")
    }

    func testFavoriteFolderEditorAndSortPoliciesEnforceDirtyStateAndNonEmptyTitle() {
        XCTAssertFalse(
            FavoriteFolderEditorPolicy.canSave(
                isEditingExisting: false, title: "   ", intro: "", isPrivate: false,
                originalTitle: nil, originalIntro: nil, originalIsPrivate: nil,
                isLoading: false, isBusy: false, hasContext: true))
        XCTAssertTrue(
            FavoriteFolderEditorPolicy.canSave(
                isEditingExisting: false, title: "技术干货", intro: "", isPrivate: false,
                originalTitle: nil, originalIntro: nil, originalIsPrivate: nil,
                isLoading: false, isBusy: false, hasContext: true))
        XCTAssertFalse(
            FavoriteFolderEditorPolicy.canSave(
                isEditingExisting: true, title: "技术干货", intro: "说明", isPrivate: true,
                originalTitle: "技术干货", originalIntro: "说明", originalIsPrivate: true,
                isLoading: false, isBusy: false, hasContext: true))
        XCTAssertTrue(
            FavoriteFolderEditorPolicy.canSave(
                isEditingExisting: true, title: "技术干货", intro: "说明", isPrivate: false,
                originalTitle: "技术干货", originalIntro: "说明", originalIsPrivate: true,
                isLoading: false, isBusy: false, hasContext: true))

        XCTAssertFalse(
            FavoriteFolderSortPolicy.canSave(
                originalIDs: [1, 2, 3], orderedIDs: [1, 2, 3], isBusy: false, hasContext: true))
        XCTAssertTrue(
            FavoriteFolderSortPolicy.canSave(
                originalIDs: [1, 2, 3], orderedIDs: [1, 3, 2], isBusy: false, hasContext: true))
        XCTAssertFalse(
            FavoriteFolderSortPolicy.canSave(
                originalIDs: [1, 2, 3], orderedIDs: [1, 3, 2], isBusy: true, hasContext: true))
        XCTAssertFalse(
            FavoriteFolderSortPolicy.canSave(
                originalIDs: [], orderedIDs: [], isBusy: false, hasContext: true))
    }

    func testSearchFilterPgcRouteAndUploaderHeaderCopyPoliciesRespectReduceMotionAndState() {
        XCTAssertNotNil(SearchFilterAndRoutePolicy.scopeTransitionAnimation(reduceMotion: false))
        XCTAssertNil(SearchFilterAndRoutePolicy.scopeTransitionAnimation(reduceMotion: true))
        XCTAssertEqual(SearchFilterAndRoutePolicy.pgcRouteAccessibilityLabel(isFailed: false), "正在打开番剧")
        XCTAssertEqual(SearchFilterAndRoutePolicy.pgcRouteAccessibilityLabel(isFailed: true), "打开番剧失败")

        XCTAssertEqual(UploaderHeaderCopyPolicy.uidDisplayText(mid: 123456, isCopied: false), "UID: 123456")
        XCTAssertEqual(UploaderHeaderCopyPolicy.uidDisplayText(mid: 123456, isCopied: true), "已复制 UID: 123456")
        XCTAssertEqual(UploaderHeaderCopyPolicy.uidAccessibilityLabel(mid: 123456, isCopied: false), "UID 123456，轻点复制")
        XCTAssertEqual(UploaderHeaderCopyPolicy.uidAccessibilityLabel(mid: 123456, isCopied: true), "已复制 UID 123456")
    }
}
