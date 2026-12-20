import SwiftUI
import UIKit
import XCTest

@testable import bili

final class AppleHIGPartFiveFinalPolishTests: XCTestCase {
    func testSearchPresentationPolicyHandlesAXCollapseAndFriendlyLiveFallbacks() {
        XCTAssertEqual(SearchPresentationPolicy.effectiveColumnCount(baseColumnCount: 3, isAccessibilitySize: false), 3)
        XCTAssertEqual(SearchPresentationPolicy.effectiveColumnCount(baseColumnCount: 3, isAccessibilitySize: true), 1)
        XCTAssertEqual(SearchPresentationPolicy.liveRoomDisplayTitle("   "), "未知直播间")
        XCTAssertEqual(SearchPresentationPolicy.liveRoomDisplayTitle("高能实测"), "高能实测")
        XCTAssertEqual(SearchPresentationPolicy.liveRoomDisplayAnchor(""), "未知主播")
        XCTAssertEqual(SearchPresentationPolicy.liveRoomDisplayAnchor("极客工坊"), "极客工坊")
    }

    func testUploaderSpaceLayoutPolicyKeepsDuoPortraitThreeColumnsAndScrollTitleThresholds() {
        // Duo portrait inner display (~669pt) keeps 3 columns per explicit user choice
        XCTAssertEqual(
            UploaderSpaceLayoutPolicy.favoritePreviewSlotCount(
                containerWidth: 669, isDuoUnfolded: true, isAccessibilitySize: false),
            3)
        XCTAssertEqual(
            UploaderSpaceLayoutPolicy.bangumiGridColumnCount(
                containerWidth: 669, isDuoUnfolded: true, isAccessibilitySize: false),
            3)
        // Duo landscape inner display (~951pt) uses 4 symmetric columns
        XCTAssertEqual(
            UploaderSpaceLayoutPolicy.favoritePreviewSlotCount(
                containerWidth: 951, isDuoUnfolded: true, isAccessibilitySize: false),
            4)
        XCTAssertEqual(
            UploaderSpaceLayoutPolicy.bangumiGridColumnCount(
                containerWidth: 951, isDuoUnfolded: true, isAccessibilitySize: false),
            4)
        // AX dynamic type reduces columns cleanly
        XCTAssertEqual(
            UploaderSpaceLayoutPolicy.bangumiGridColumnCount(
                containerWidth: 390, isDuoUnfolded: false, isAccessibilitySize: true),
            2)
        XCTAssertFalse(UploaderSpaceLayoutPolicy.showsScrolledNavigationTitle(scrollOffset: 120, hasBanner: true))
        XCTAssertTrue(UploaderSpaceLayoutPolicy.showsScrolledNavigationTitle(scrollOffset: 200, hasBanner: true))
        XCTAssertTrue(UploaderSpaceLayoutPolicy.showsScrolledNavigationTitle(scrollOffset: 100, hasBanner: false))
    }

    func testAccountLibraryFeedbackPolicyUsesToastForRoutineSuccessAndAlertForErrorsOrRetries() {
        XCTAssertFalse(AccountLibraryFeedbackPolicy.usesBlockingAlert(isError: false, retryCount: 0))
        XCTAssertTrue(AccountLibraryFeedbackPolicy.usesBlockingAlert(isError: true, retryCount: 0))
        XCTAssertTrue(AccountLibraryFeedbackPolicy.usesBlockingAlert(isError: false, retryCount: 2))
    }

    func testThemeSwatchCheckmarkStaysWhiteInNormalLightAndDarkModes() {
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        for preset in AppThemeTintColor.tonePresets {
            let checkmark = AppThemeTintColor.swatchCheckmarkUIColor(for: preset.hex)
            XCTAssertEqual(
                checkmark.resolvedColor(with: lightTraits), UIColor.white,
                "Expected crisp white checkmark in normal light mode for \(preset.name)")
            XCTAssertEqual(
                checkmark.resolvedColor(with: darkTraits), UIColor.white,
                "Expected crisp white checkmark in normal dark mode for \(preset.name)")
        }
    }

    func testMineSettingsVisibilityAndDuoLayoutPolicies() {
        XCTAssertFalse(
            MineSettingsVisibilityPolicy.showsDuoAxisSection(
                isDuoUnfolded: false, isDuoFolded: false, showsDeveloperEntries: false))
        XCTAssertTrue(
            MineSettingsVisibilityPolicy.showsDuoAxisSection(
                isDuoUnfolded: true, isDuoFolded: false, showsDeveloperEntries: false))
        XCTAssertTrue(
            MineSettingsVisibilityPolicy.showsDuoAxisSection(
                isDuoUnfolded: false, isDuoFolded: false, showsDeveloperEntries: true))

        // Duo portrait inner (~669x951) stays 3 columns
        XCTAssertEqual(
            AdaptiveLayoutPolicy.feedGridColumnCount(
                containerWidth: 669, containerHeight: 951, horizontalSizeClass: .regular,
                horizontalInset: 24, columnSpacing: 12),
            3)
        // Duo landscape inner (~951x669) stays even (4 columns, and odd 5 clamps to 4)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.feedGridColumnCount(
                containerWidth: 951, containerHeight: 669, horizontalSizeClass: .regular,
                horizontalInset: 28, columnSpacing: 12),
            4)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoAdjustedGridColumns(5, containerSize: CGSize(width: 951, height: 669)),
            4)
        // iPad preserves 3-column listCardColumnCount in wide mode, and caps grid columns to 3 portrait / 4 landscape.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.listCardColumnCount(
                containerWidth: 1366, containerHeight: 1024, horizontalSizeClass: .regular),
            3)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.feedGridColumnCount(
                containerWidth: 1032, containerHeight: 1376, horizontalSizeClass: .regular,
                horizontalInset: 28, columnSpacing: 12),
            3)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.feedGridColumnCount(
                containerWidth: 1366, containerHeight: 1024, horizontalSizeClass: .regular,
                horizontalInset: 32, columnSpacing: 12),
            4)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                containerWidth: 1032, containerHeight: 1376, horizontalSizeClass: .regular),
            3)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                containerWidth: 1366, containerHeight: 1024, horizontalSizeClass: .regular),
            4)
        // Both Duo inner and Duo outer (folded cover) displays hide status bar (signal & time) by default;
        // regular non-Duo displays show it unless playback hides.
        XCTAssertTrue(
            AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
                isDuoInnerDisplay: true, isDuoFoldedCoverDisplay: false, hidesPlaybackStatusBar: false))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
                isDuoInnerDisplay: false, isDuoFoldedCoverDisplay: true, hidesPlaybackStatusBar: false))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
                isDuoInnerDisplay: false, isDuoFoldedCoverDisplay: false, isPadDisplay: true,
                hidesPlaybackStatusBar: false))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
                isDuoInnerDisplay: false, isDuoFoldedCoverDisplay: false, hidesPlaybackStatusBar: false))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.shouldHideRootBrowsingStatusBar(
                isDuoInnerDisplay: false, isDuoFoldedCoverDisplay: false, hidesPlaybackStatusBar: true))
        XCTAssertFalse(AdaptiveLayoutPolicy.shouldHideRootBrowsingHomeIndicator(hidesPlaybackStatusBar: false))
        XCTAssertTrue(AdaptiveLayoutPolicy.shouldHideRootBrowsingHomeIndicator(hidesPlaybackStatusBar: true))
    }
}
