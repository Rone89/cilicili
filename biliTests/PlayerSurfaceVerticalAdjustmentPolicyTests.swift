import CoreGraphics
import XCTest

@testable import bili

final class PlayerSurfaceVerticalAdjustmentPolicyTests: XCTestCase {
    func testAxisPolicyRequiresClearDirectionalIntent() {
        XCTAssertEqual(
            PlayerSurfaceGestureAxisPolicy.axis(
                translation: CGSize(width: 12, height: 2), activationDistance: 8, dominanceRatio: 3), .horizontal)
        XCTAssertEqual(
            PlayerSurfaceGestureAxisPolicy.axis(
                translation: CGSize(width: 2, height: -12), activationDistance: 8, dominanceRatio: 3), .vertical)
        XCTAssertNil(
            PlayerSurfaceGestureAxisPolicy.axis(
                translation: CGSize(width: 12, height: 8), activationDistance: 8, dominanceRatio: 3))
    }
    func testUsesLeftHalfForBrightnessAndRightHalfForVolume() {
        XCTAssertEqual(PlayerSurfaceVerticalAdjustmentPolicy.target(startLocationX: 0, width: 400), .brightness)
        XCTAssertEqual(PlayerSurfaceVerticalAdjustmentPolicy.target(startLocationX: 199, width: 400), .brightness)
        XCTAssertEqual(PlayerSurfaceVerticalAdjustmentPolicy.target(startLocationX: 200, width: 400), .volume)
        XCTAssertEqual(PlayerSurfaceVerticalAdjustmentPolicy.target(startLocationX: 400, width: 400), .volume)
    }
    func testRejectsLocationsOutsideUsableSurface() {
        XCTAssertNil(PlayerSurfaceVerticalAdjustmentPolicy.target(startLocationX: -1, width: 400))
        XCTAssertNil(PlayerSurfaceVerticalAdjustmentPolicy.target(startLocationX: 401, width: 400))
        XCTAssertNil(PlayerSurfaceVerticalAdjustmentPolicy.target(startLocationX: 0, width: 0))
    }
    func testRequiresClearlyVerticalMotion() {
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.shouldBegin(
                translation: CGSize(width: 2, height: -12), activationDistance: 8, dominanceRatio: 3))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.shouldBegin(
                translation: CGSize(width: 12, height: -2), activationDistance: 8, dominanceRatio: 3))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.shouldBegin(
                translation: CGSize(width: 2, height: -7), activationDistance: 8, dominanceRatio: 3))
    }
    func testMapsVerticalMovementToClampedSystemValue() {
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.adjustedValue(
                initialValue: 0.5, verticalTranslation: -100, height: 200), 1, accuracy: 0.0001)
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.adjustedValue(
                initialValue: 0.5, verticalTranslation: 50, height: 200), 0.25, accuracy: 0.0001)
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.adjustedValue(
                initialValue: 0.1, verticalTranslation: 100, height: 100), 0, accuracy: 0.0001)
    }
    func testPresentsHardwareVolumeChangeOutsideVerticalGesture() {
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.shouldPresentHardwareVolumeIndicator(
                previousValue: 0.4, currentValue: 0.5, isVerticalAdjusting: false))
    }
    func testDoesNotPresentUnchangedHardwareVolume() {
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.shouldPresentHardwareVolumeIndicator(
                previousValue: 0.5, currentValue: 0.5, isVerticalAdjusting: false))
    }
    func testDoesNotPresentHardwareVolumeDuringVerticalGesture() {
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.shouldPresentHardwareVolumeIndicator(
                previousValue: 0.4, currentValue: 0.5, isVerticalAdjusting: true))
    }
    func testThreeZoneActionSplitsWidthIntoThirdsWhenEnabled() {
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.zoneAction(startLocationX: 50, width: 300, threeZoneEnabled: true),
            .brightness)
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.zoneAction(startLocationX: 150, width: 300, threeZoneEnabled: true),
            .fullscreenToggle)
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.zoneAction(startLocationX: 250, width: 300, threeZoneEnabled: true),
            .volume)
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.zoneAction(startLocationX: 140, width: 300, threeZoneEnabled: false),
            .brightness)
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.zoneAction(startLocationX: 160, width: 300, threeZoneEnabled: false),
            .volume)
    }
    func testFullscreenSwipeDirectionRespectsFullscreenStateAndThreshold() {
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.fullscreenSwipeDirection(
                verticalTranslation: -40, isFullscreenActive: false), .enterFullscreen)
        XCTAssertNil(
            PlayerSurfaceVerticalAdjustmentPolicy.fullscreenSwipeDirection(
                verticalTranslation: 40, isFullscreenActive: false))
        XCTAssertEqual(
            PlayerSurfaceVerticalAdjustmentPolicy.fullscreenSwipeDirection(
                verticalTranslation: 40, isFullscreenActive: true), .exitFullscreen)
        XCTAssertNil(
            PlayerSurfaceVerticalAdjustmentPolicy.fullscreenSwipeDirection(
                verticalTranslation: -40, isFullscreenActive: true))
        XCTAssertNil(
            PlayerSurfaceVerticalAdjustmentPolicy.fullscreenSwipeDirection(
                verticalTranslation: -20, isFullscreenActive: false))
    }
    func testPinchFullscreenPolicyTriggersEnterAndExitAtExpectedThresholds() {
        XCTAssertNil(PlayerSurfacePinchFullscreenPolicy.action(scale: 1.0, isFullscreenActive: false))
        XCTAssertNil(PlayerSurfacePinchFullscreenPolicy.action(scale: 1.15, isFullscreenActive: false))
        XCTAssertNil(PlayerSurfacePinchFullscreenPolicy.action(scale: 0.70, isFullscreenActive: false))
        XCTAssertEqual(
            PlayerSurfacePinchFullscreenPolicy.action(scale: 1.22, isFullscreenActive: false), .enterFullscreen)
        XCTAssertEqual(
            PlayerSurfacePinchFullscreenPolicy.action(scale: 1.50, isFullscreenActive: false), .enterFullscreen)
        XCTAssertNil(PlayerSurfacePinchFullscreenPolicy.action(scale: 1.0, isFullscreenActive: true))
        XCTAssertNil(PlayerSurfacePinchFullscreenPolicy.action(scale: 0.88, isFullscreenActive: true))
        XCTAssertNil(PlayerSurfacePinchFullscreenPolicy.action(scale: 1.40, isFullscreenActive: true))
        XCTAssertEqual(
            PlayerSurfacePinchFullscreenPolicy.action(scale: 0.80, isFullscreenActive: true), .exitFullscreen)
        XCTAssertEqual(
            PlayerSurfacePinchFullscreenPolicy.action(scale: 0.60, isFullscreenActive: true), .exitFullscreen)
        XCTAssertNil(PlayerSurfacePinchFullscreenPolicy.action(scale: 0, isFullscreenActive: false))
        XCTAssertNil(PlayerSurfacePinchFullscreenPolicy.action(scale: .nan, isFullscreenActive: false))
        XCTAssertNil(PlayerSurfacePinchFullscreenPolicy.action(scale: .infinity, isFullscreenActive: true))
    }
    @MainActor func testPinchFullscreenSettingDefaultsToDisabledAndPersistsToggle() {
        let suiteName = "PlayerSurfacePinchFullscreenPolicyTests.\(#function)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.playerPinchFullscreenGestureEnabled)
        store.setPlayerPinchFullscreenGestureEnabled(true)
        XCTAssertTrue(store.playerPinchFullscreenGestureEnabled)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).playerPinchFullscreenGestureEnabled)
        store.setPlayerPinchFullscreenGestureEnabled(false)
        XCTAssertFalse(store.playerPinchFullscreenGestureEnabled)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).playerPinchFullscreenGestureEnabled)
        let searchIDs = MineSearchCatalog.search("双指缩放").map(\.id)
        XCTAssertTrue(searchIDs.contains("playback-settings"))
    }

    func testAllowsVerticalGestureStartExcludesTopAndBottomSystemEdgesInFullscreen() {
        let landscapeBounds = CGRect(x: 0, y: 0, width: 874, height: 402)
        let landscapeSafe = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 120, y: 0), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 750, y: 20), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 437, y: 47), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 120, y: 390), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 120, y: 48), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 750, y: 200), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 437, y: 360), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))

        let portraitBounds = CGRect(x: 0, y: 0, width: 440, height: 956)
        let portraitSafe = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 80, y: 30), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 360, y: 70), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 220, y: 930), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 80, y: 80), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 360, y: 500), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))

        let inlineBounds = CGRect(x: 0, y: 0, width: 440, height: 248)
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 80, y: 10), in: inlineBounds, safeAreaInsets: .zero, isFullscreenActive: false))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 360, y: 240), in: inlineBounds, safeAreaInsets: .zero, isFullscreenActive: false))
    }
}
