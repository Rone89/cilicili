import SwiftUI
import XCTest

@testable import bili

final class AppleHIGPartNineCraftTests: XCTestCase {
    func testFavoriteFolderSelectionPolicyCoversEmptyUnchangedSaveAndDestructiveUnfavorite() {
        let empty = FavoriteFolderSelectionPolicy.submitPresentation(
            initialSelectedIDs: [], currentSelectedIDs: [], hasFolders: false, isLoading: false, isSaving: false)
        XCTAssertFalse(empty.isEnabled)
        XCTAssertFalse(empty.isDestructive)
        XCTAssertEqual(empty.title, "保存")

        let loading = FavoriteFolderSelectionPolicy.submitPresentation(
            initialSelectedIDs: [1], currentSelectedIDs: [1, 2], hasFolders: true, isLoading: true, isSaving: false)
        XCTAssertFalse(loading.isEnabled)

        let unchanged = FavoriteFolderSelectionPolicy.submitPresentation(
            initialSelectedIDs: [1], currentSelectedIDs: [1], hasFolders: true, isLoading: false, isSaving: false)
        XCTAssertFalse(unchanged.isEnabled)
        XCTAssertEqual(unchanged.title, "保存")

        let saveMulti = FavoriteFolderSelectionPolicy.submitPresentation(
            initialSelectedIDs: [1], currentSelectedIDs: [1, 2], hasFolders: true, isLoading: false, isSaving: false)
        XCTAssertTrue(saveMulti.isEnabled)
        XCTAssertFalse(saveMulti.isDestructive)
        XCTAssertEqual(saveMulti.title, "保存（2）")

        let unfavoriteAll = FavoriteFolderSelectionPolicy.submitPresentation(
            initialSelectedIDs: [1], currentSelectedIDs: [], hasFolders: true, isLoading: false, isSaving: false)
        XCTAssertTrue(unfavoriteAll.isEnabled)
        XCTAssertTrue(unfavoriteAll.isDestructive)
        XCTAssertEqual(unfavoriteAll.title, "取消收藏")

        let firstFavorite = FavoriteFolderSelectionPolicy.submitPresentation(
            initialSelectedIDs: [], currentSelectedIDs: [9], hasFolders: true, isLoading: false, isSaving: false)
        XCTAssertTrue(firstFavorite.isEnabled)
        XCTAssertFalse(firstFavorite.isDestructive)
        XCTAssertEqual(firstFavorite.title, "保存（1）")
    }

    func testRichCommentEmoteGridAndPreviewPhasePoliciesAdaptColumnsAndPreventInfiniteSpin() {
        XCTAssertGreaterThanOrEqual(RichCommentEmoteGridPolicy.packageTabMinHeight, 44)
        XCTAssertEqual(
            RichCommentEmoteGridPolicy.columnCount(isTextPackage: true, isLargePackage: false, isAccessibilitySize: false),
            4)
        XCTAssertEqual(
            RichCommentEmoteGridPolicy.columnCount(isTextPackage: true, isLargePackage: false, isAccessibilitySize: true),
            2)
        XCTAssertEqual(
            RichCommentEmoteGridPolicy.columnCount(isTextPackage: false, isLargePackage: true, isAccessibilitySize: false),
            5)
        XCTAssertEqual(
            RichCommentEmoteGridPolicy.columnCount(isTextPackage: false, isLargePackage: true, isAccessibilitySize: true),
            3)
        XCTAssertEqual(
            RichCommentEmoteGridPolicy.columnCount(
                isTextPackage: false, isLargePackage: false, isAccessibilitySize: false), 7)
        XCTAssertEqual(
            RichCommentEmoteGridPolicy.columnCount(
                isTextPackage: false, isLargePackage: false, isAccessibilitySize: true), 5)

        XCTAssertEqual(CommentEmotePreviewPhase.resolve(hasLoadedImage: false, didFinishAttempt: false), .loading)
        XCTAssertEqual(CommentEmotePreviewPhase.resolve(hasLoadedImage: false, didFinishAttempt: true), .failed)
        XCTAssertEqual(CommentEmotePreviewPhase.resolve(hasLoadedImage: true, didFinishAttempt: false), .loaded)
        XCTAssertEqual(CommentEmotePreviewPhase.resolve(hasLoadedImage: true, didFinishAttempt: true), .loaded)
    }

    func testSMSLoginFormPolicyProvidesProgressiveReadinessHintsAndCountdownAccessibility() {
        XCTAssertEqual(
            SMSLoginFormPolicy.readinessHint(phoneDigits: "", captchaKey: "", codeDigits: ""), "请先输入手机号")
        XCTAssertEqual(
            SMSLoginFormPolicy.readinessHint(phoneDigits: "13800138000", captchaKey: "", codeDigits: ""),
            "请先轻点「获取验证码」")
        XCTAssertEqual(
            SMSLoginFormPolicy.readinessHint(phoneDigits: "13800138000", captchaKey: "key123", codeDigits: ""),
            "请输入收到的短信验证码")
        XCTAssertNil(
            SMSLoginFormPolicy.readinessHint(phoneDigits: "13800138000", captchaKey: "key123", codeDigits: "654321"))

        XCTAssertEqual(
            SMSLoginFormPolicy.sendCodeAccessibilityLabel(cooldown: 0, isSending: true), "正在获取验证码")
        XCTAssertEqual(
            SMSLoginFormPolicy.sendCodeAccessibilityLabel(cooldown: 42, isSending: false), "重新获取验证码，剩余 42 秒")
        XCTAssertEqual(
            SMSLoginFormPolicy.sendCodeAccessibilityLabel(cooldown: 0, isSending: false), "获取验证码")
    }

    @MainActor func testThemeColorSettingsPolicyValidatesHexAdaptsAXColumnsAndDetectsDefault() {
        XCTAssertEqual(ThemeColorSettingsPolicy.swatchColumnCount(isAccessibilitySize: false), 4)
        XCTAssertEqual(ThemeColorSettingsPolicy.swatchColumnCount(isAccessibilitySize: true), 2)
        XCTAssertNil(ThemeColorSettingsPolicy.hexValidationError(draft: "   "))
        XCTAssertNotNil(ThemeColorSettingsPolicy.hexValidationError(draft: "#12345"))
        XCTAssertNotNil(ThemeColorSettingsPolicy.hexValidationError(draft: "ZZZZZZ"))
        XCTAssertNil(ThemeColorSettingsPolicy.hexValidationError(draft: "#E54B78"))
        XCTAssertNil(ThemeColorSettingsPolicy.hexValidationError(draft: "007aff"))
        XCTAssertTrue(ThemeColorSettingsPolicy.isDefaultColor(currentHex: AppThemeTintColor.defaultHex))
        XCTAssertTrue(ThemeColorSettingsPolicy.isDefaultColor(currentHex: AppThemeTintColor.defaultHex.lowercased()))
        XCTAssertFalse(ThemeColorSettingsPolicy.isDefaultColor(currentHex: "#007AFF"))
    }

    @MainActor func testSettingsResetStatePolicyDisablesResetAtDefaultsAndDisablesSingleKindReorder() {
        XCTAssertFalse(SettingsResetStatePolicy.canResetRootTabs(AppTab.defaultVisibleTabs))
        XCTAssertTrue(SettingsResetStatePolicy.canResetRootTabs([.home, .mine]))
        XCTAssertFalse(SettingsResetStatePolicy.canResetDynamicFeedTabs(DynamicFeedKind.defaultOrder))
        XCTAssertTrue(SettingsResetStatePolicy.canResetDynamicFeedTabs([.all]))
        XCTAssertFalse(SettingsResetStatePolicy.canResetDynamicFeedLayouts(DynamicFeedLayoutMode.defaultOrder))
        XCTAssertTrue(SettingsResetStatePolicy.canResetDynamicFeedLayouts([.list]))
        XCTAssertFalse(SettingsResetStatePolicy.canReorderDynamicFeedTabs([.all]))
        XCTAssertTrue(SettingsResetStatePolicy.canReorderDynamicFeedTabs([.all, .video]))
    }

    func testSkeletonShimmerPolicyDisablesBreathingAnimationUnderReduceMotion() {
        XCTAssertTrue(SkeletonShimmerPolicy.shouldAnimate(reduceMotion: false))
        XCTAssertFalse(SkeletonShimmerPolicy.shouldAnimate(reduceMotion: true))
        XCTAssertEqual(SkeletonShimmerPolicy.restingOpacity(reduceMotion: true), 1.0)
        XCTAssertGreaterThanOrEqual(SkeletonShimmerPolicy.minOpacity, 0.45)
        XCTAssertLessThan(SkeletonShimmerPolicy.minOpacity, SkeletonShimmerPolicy.maxOpacity)
        XCTAssertGreaterThanOrEqual(SkeletonShimmerPolicy.cycleDuration, 0.8)
    }
}
