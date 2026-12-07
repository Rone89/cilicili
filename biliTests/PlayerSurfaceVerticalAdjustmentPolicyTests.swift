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
        // Top exclusion: max(0 + 16, 48) = 48.
        // Side bottom exclusion: max(21 + 36, 56) = 57 -> y > 345 rejected.
        // Center Home-bar band (x in [237, 637]) bottom exclusion: min(57 + 24, 402 * 0.28) = 81 -> y > 321 rejected.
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
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 120, y: 350), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 437, y: 360), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 437, y: 330), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 120, y: 48), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 120, y: 340), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 750, y: 200), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 437, y: 315), in: landscapeBounds, safeAreaInsets: landscapeSafe, isFullscreenActive: true))

        let portraitBounds = CGRect(x: 0, y: 0, width: 440, height: 956)
        let portraitSafe = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        // Top exclusion: max(62 + 16, 48) = 78.
        // Side bottom exclusion: max(34 + 36, 56) = 70 -> y > 886 rejected.
        // Center Home-bar band (x in [110, 330]) bottom exclusion: 70 + 24 = 94 -> y > 862 rejected.
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 80, y: 30), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 360, y: 70), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 80, y: 890), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 220, y: 930), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 220, y: 870), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 80, y: 80), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 80, y: 880), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 220, y: 855), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 360, y: 500), in: portraitBounds, safeAreaInsets: portraitSafe, isFullscreenActive: true))

        // Standard inline player not touching bottom edge keeps full vertical area active.
        let inlineBounds = CGRect(x: 0, y: 0, width: 440, height: 248)
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 80, y: 10), in: inlineBounds, safeAreaInsets: .zero, isFullscreenActive: false))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 360, y: 240), in: inlineBounds, safeAreaInsets: .zero, isFullscreenActive: false))

        // Non-fullscreen surface touching screen bottom edge (e.g. split column) protects bottom without blocking top.
        let splitBounds = CGRect(x: 0, y: 0, width: 571, height: 669)
        let splitSafe = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 0)
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 100, y: 10), in: splitBounds, safeAreaInsets: splitSafe,
                isFullscreenActive: false, protectsBottomEdge: true))
        XCTAssertFalse(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 285, y: 600), in: splitBounds, safeAreaInsets: splitSafe,
                isFullscreenActive: false, protectsBottomEdge: true))
        XCTAssertTrue(
            PlayerSurfaceVerticalAdjustmentPolicy.allowsVerticalGestureStart(
                at: CGPoint(x: 285, y: 580), in: splitBounds, safeAreaInsets: splitSafe,
                isFullscreenActive: false, protectsBottomEdge: true))
    }

    @MainActor func testSurfaceGestureOverlayBlocksBottomTouchBeganDriftAndRollsBackOnCancel() {
        var appliedBrightness: Float = 0.5
        var beganCount = 0
        var endedCount = 0
        let clock = PlayerPlaybackClock()
        let overlay = BiliPlayerUIKitSurfaceGestureOverlay(
            clock: clock, durationHint: 120, canSeek: true, allowsDoubleTapPlaybackToggle: true,
            onSingleTap: {}, onDoubleTap: {}, onBeginSpeedBoost: { false },
            onUpdateSpeedBoost: { _, _ in }, onEndSpeedBoost: { _ in },
            onHorizontalSeekStart: { _ in }, onHorizontalSeekChanged: { _, _ in },
            onHorizontalSeekEnded: { _ in }, onHorizontalSeekCancelled: {},
            onHorizontalSeekCancelPendingChanged: { _ in },
            threeZoneVerticalGestureEnabled: false, pinchFullscreenGestureEnabled: false,
            isFullscreenActive: true, onRequestFullscreen: nil, onExitFullscreen: nil,
            systemValueProvider: { _ in appliedBrightness },
            onVerticalAdjustmentBegan: { _, _ in beganCount += 1 },
            onVerticalAdjustmentChanged: { _, value in appliedBrightness = value },
            onVerticalAdjustmentEnded: { endedCount += 1 }
        )
        let coordinator = overlay.makeCoordinator()
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 874, height: 402))

        // 1) Touch begins at bottom Home-bar edge (y = 384, only 18pt from bottom),
        //    then UIPanGestureRecognizer reports a drifted location (y = 300) when recognizing upward swipe.
        coordinator.debugRecordPanTouchBegan(at: CGPoint(x: 420, y: 384))
        XCTAssertFalse(
            coordinator.debugShouldBeginPan(
                fallbackLocation: CGPoint(x: 420, y: 300),
                velocity: CGPoint(x: 0, y: -600),
                in: view
            ),
            "Even when pan location drifts upward before shouldBegin, touchBegan at bottom edge must be rejected"
        )
        // Even if began/changed runs (e.g. diagonal start that later locks vertical), it must ignore and never adjust.
        coordinator.debugRecordPanTouchBegan(at: CGPoint(x: 420, y: 384))
        coordinator.debugSimulatePan(state: .began, location: CGPoint(x: 420, y: 300), translation: .zero, in: view)
        coordinator.debugSimulatePan(
            state: .changed, location: CGPoint(x: 420, y: 260), translation: CGPoint(x: 0, y: -40), in: view)
        coordinator.debugSimulatePan(
            state: .ended, location: CGPoint(x: 420, y: 260), translation: CGPoint(x: 0, y: -40), in: view)
        XCTAssertEqual(beganCount, 0)
        XCTAssertEqual(appliedBrightness, 0.5, accuracy: 0.0001)

        // 2) Valid vertical gesture in mid-screen adjusts brightness, then system cancels -> must roll back to 0.5.
        coordinator.debugRecordPanTouchBegan(at: CGPoint(x: 140, y: 200))
        XCTAssertTrue(
            coordinator.debugShouldBeginPan(
                fallbackLocation: CGPoint(x: 140, y: 188),
                velocity: CGPoint(x: 0, y: -300),
                in: view
            )
        )
        coordinator.debugSimulatePan(state: .began, location: CGPoint(x: 140, y: 188), translation: .zero, in: view)
        coordinator.debugSimulatePan(
            state: .changed, location: CGPoint(x: 140, y: 120), translation: CGPoint(x: 0, y: -80), in: view)
        XCTAssertEqual(beganCount, 1)
        XCTAssertGreaterThan(appliedBrightness, 0.65)
        coordinator.debugSimulatePan(
            state: .cancelled, location: CGPoint(x: 140, y: 120), translation: CGPoint(x: 0, y: -80), in: view)
        XCTAssertEqual(endedCount, 1)
        XCTAssertEqual(appliedBrightness, 0.5, accuracy: 0.0001, "System-cancelled gesture must roll back brightness")

        // 3) Deliberate vertical gesture ending normally (.ended) must keep the adjusted value.
        coordinator.debugRecordPanTouchBegan(at: CGPoint(x: 140, y: 200))
        coordinator.debugSimulatePan(state: .began, location: CGPoint(x: 140, y: 188), translation: .zero, in: view)
        coordinator.debugSimulatePan(
            state: .changed, location: CGPoint(x: 140, y: 120), translation: CGPoint(x: 0, y: -80), in: view)
        coordinator.debugSimulatePan(
            state: .ended, location: CGPoint(x: 140, y: 120), translation: CGPoint(x: 0, y: -80), in: view)
        XCTAssertGreaterThan(appliedBrightness, 0.65, "Normal .ended vertical gesture must keep adjusted brightness")
    }
}
