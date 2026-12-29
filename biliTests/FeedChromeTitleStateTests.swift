import Combine
import UIKit
import XCTest

@testable import bili

final class FeedChromeTitleStateTests: XCTestCase {
    private let restingInset: CGFloat = 118
    func testProgressClampsAtFadeDistance() {
        XCTAssertEqual(FeedChromeTitleState.progress(forContentOffsetY: -12), 0)
        XCTAssertEqual(FeedChromeTitleState.progress(forContentOffsetY: 0), 0)
        XCTAssertEqual(
            FeedChromeTitleState.progress(forContentOffsetY: FeedChromeTitleState.fadeDistance / 2), 0.5,
            accuracy: 0.0001)
        XCTAssertEqual(FeedChromeTitleState.progress(forContentOffsetY: FeedChromeTitleState.fadeDistance), 1)
        XCTAssertEqual(FeedChromeTitleState.progress(forContentOffsetY: 400), 1)
    }
    func testStateIgnoresNegativeOffsetsAndSmallDeltas() {
        let state = FeedChromeTitleState()
        state.update(scrollSum: -40, insetsTop: restingInset)
        XCTAssertEqual(state.progress, 0)
        state.update(scrollSum: FeedChromeTitleState.fadeDistance / 2, insetsTop: restingInset)
        XCTAssertEqual(state.progress, 0.5, accuracy: 0.0001)
        state.update(scrollSum: FeedChromeTitleState.fadeDistance / 2 + 0.05, insetsTop: restingInset)
        XCTAssertEqual(state.progress, 0.5, accuracy: 0.0001)
    }
    func testResetRestoresVisibleTitle() {
        let state = FeedChromeTitleState()
        state.update(scrollSum: FeedChromeTitleState.fadeDistance, insetsTop: restingInset)
        XCTAssertEqual(state.progress, 1)
        state.reset()
        XCTAssertEqual(state.progress, 0)
    }
    func testRefreshInsetInflationFreezesTitleVisible() {
        let state = FeedChromeTitleState()
        // Establish the resting inset.
        state.update(scrollSum: 0, insetsTop: restingInset)
        // Pull-to-refresh inflates the top inset while the raw offset has not
        // compensated, so the sum reads as a downward scroll. The title must
        // stay visible instead of flickering out.
        state.update(scrollSum: 60, insetsTop: restingInset + 60)
        XCTAssertEqual(state.progress, 0)
        state.update(scrollSum: 16, insetsTop: restingInset + 60)
        XCTAssertEqual(state.progress, 0)
        // Once the inset settles back, normal scroll-driven fading resumes.
        state.update(scrollSum: 0, insetsTop: restingInset)
        state.update(scrollSum: FeedChromeTitleState.fadeDistance, insetsTop: restingInset)
        XCTAssertEqual(state.progress, 1)
    }
    func testExplicitRefreshFlagAlsoFreezesTitle() {
        let state = FeedChromeTitleState()
        state.update(scrollSum: 0, insetsTop: restingInset)
        state.update(scrollSum: FeedChromeTitleState.fadeDistance, insetsTop: restingInset)
        XCTAssertEqual(state.progress, 1)
        state.update(scrollSum: 400, insetsTop: restingInset, isRefreshing: true)
        XCTAssertEqual(state.progress, 0)
    }
    func testLayoutInsetIncreaseAfterInitialMountDoesNotDeadlockScrollFade() {
        let state = FeedChromeTitleState()
        // Frame 1 mounts with small top inset (e.g. 12pt) before horizontal navigation bar settles at 94pt.
        state.update(scrollSum: 0, insetsTop: 12)
        // Genuine pull-to-refresh small scrollSum <= insetDelta stays visible.
        state.update(scrollSum: 40, insetsTop: 94)
        XCTAssertEqual(state.progress, 0)
        // Real downward user scroll past the inset delta adopts the new baseline and fades out.
        state.update(scrollSum: 130, insetsTop: 94)
        XCTAssertEqual(state.progress, 1)
    }

    @MainActor func testCompactPillStateOnlyPublishesOnThresholdTransitions() {
        let state = FeedChromeTitleState()
        var pillChangeCount = 0
        let cancellable = state.compactPillState.objectWillChange.sink { _ in
            pillChangeCount += 1
        }
        defer { cancellable.cancel() }

        // Continuous progress updates below activation threshold (0.50) do not publish compactPillState.
        for offset in stride(from: CGFloat(2), through: 20, by: 2) {
            state.update(scrollSum: offset, insetsTop: restingInset)
        }
        XCTAssertFalse(state.isCompactPillActive)
        XCTAssertFalse(state.compactPillState.isActive)
        XCTAssertEqual(pillChangeCount, 0)

        // Crossing activation threshold publishes once; further progress ticks stay silent.
        state.update(scrollSum: 24, insetsTop: restingInset)
        XCTAssertTrue(state.isCompactPillActive)
        XCTAssertTrue(state.compactPillState.isActive)
        XCTAssertEqual(pillChangeCount, 1)

        for offset in stride(from: CGFloat(26), through: 44, by: 2) {
            state.update(scrollSum: offset, insetsTop: restingInset)
        }
        XCTAssertEqual(pillChangeCount, 1)

        // Hysteresis zone (0.28 < progress < 0.50) stays active without publishing.
        state.update(scrollSum: 16, insetsTop: restingInset)
        XCTAssertTrue(state.compactPillState.isActive)
        XCTAssertEqual(pillChangeCount, 1)

        // Dropping below deactivation threshold (<= 0.28) publishes once.
        state.update(scrollSum: 10, insetsTop: restingInset)
        XCTAssertFalse(state.isCompactPillActive)
        XCTAssertFalse(state.compactPillState.isActive)
        XCTAssertEqual(pillChangeCount, 2)
    }

    @MainActor func testAppTypographyUIFontCachesInstancesByRoleAndCategory() {
        let f1 = AppTypography.Role.homeCardTitle.uiFont(contentSizeCategory: .large)
        let f2 = AppTypography.Role.homeCardTitle.uiFont(contentSizeCategory: .large)
        XCTAssertTrue(f1 === f2)

        let larger = AppTypography.Role.homeCardTitle.uiFont(contentSizeCategory: .accessibilityLarge)
        XCTAssertFalse(f1 === larger)
        XCTAssertGreaterThan(larger.pointSize, f1.pointSize)

        let mono1 = AppTypography.Role.diagnostic.uiFont(contentSizeCategory: .large)
        let mono2 = AppTypography.Role.diagnostic.uiFont(contentSizeCategory: .large)
        XCTAssertTrue(mono1 === mono2)
        XCTAssertFalse(f1 === mono1)
    }

    @MainActor func testHomeFeedNativeStyleSnapshotCachedReusesFontsAndMetrics() {
        let tint = UIColor.systemPink
        let fill = UIColor.systemPink
        let badge = UIColor.systemPink

        let snapA = HomeFeedNativeStyleSnapshot.cached(
            contentSizeCategory: .large,
            displayScale: 3,
            reduceMotion: false,
            reduceTransparency: false,
            increasedContrast: false,
            showsVideoCoverStats: true,
            showsVideoCoverDurationBadges: true,
            appTintColor: tint,
            appTintFillColor: fill,
            softBadgeTextColor: badge)
        let snapB = HomeFeedNativeStyleSnapshot.cached(
            contentSizeCategory: .large,
            displayScale: 3,
            reduceMotion: false,
            reduceTransparency: false,
            increasedContrast: false,
            showsVideoCoverStats: true,
            showsVideoCoverDurationBadges: true,
            appTintColor: tint,
            appTintFillColor: fill,
            softBadgeTextColor: badge)

        XCTAssertEqual(snapA, snapB)
        XCTAssertTrue(snapA.doubleTitleFont === snapB.doubleTitleFont)
        XCTAssertTrue(snapA.metaFont === snapB.metaFont)
        XCTAssertEqual(snapA.doubleTitleTwoLineHeight, snapB.doubleTitleTwoLineHeight)

        let snapDifferent = HomeFeedNativeStyleSnapshot.cached(
            contentSizeCategory: .extraExtraLarge,
            displayScale: 3,
            reduceMotion: false,
            reduceTransparency: false,
            increasedContrast: false,
            showsVideoCoverStats: true,
            showsVideoCoverDurationBadges: true,
            appTintColor: tint,
            appTintFillColor: fill,
            softBadgeTextColor: badge)
        XCTAssertNotEqual(snapA, snapDifferent)
        XCTAssertGreaterThan(snapDifferent.doubleTitleTwoLineHeight, snapA.doubleTitleTwoLineHeight)
    }
}
