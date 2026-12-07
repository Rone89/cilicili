import XCTest

@testable import bili

final class PlayerPlaybackControlsVisibilityModelTests: XCTestCase {
    @MainActor func testDefaultAutoHideStillRemovesControls() async throws {
        let model = PlayerPlaybackControlsVisibilityModel()
        model.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
        let deadline = ContinuousClock.now + .seconds(6)
        while model.isVisible, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertFalse(model.isVisible)
        XCTAssertEqual(model.opacity, 0)
        XCTAssertFalse(model.acceptsHitTesting)
    }
    @MainActor func testImmediateHideRemovesControlsWithoutTransitionDelay() {
        let model = PlayerPlaybackControlsVisibilityModel()
        model.hide(animated: false)
        XCTAssertFalse(model.isVisible)
        XCTAssertEqual(model.opacity, 0)
        XCTAssertFalse(model.acceptsHitTesting)
    }
    @MainActor func testAnimatedHideStopsHitTestingBeforeTheFadeCompletes() async throws {
        let model = PlayerPlaybackControlsVisibilityModel()
        model.hide(animated: true)
        XCTAssertTrue(model.isVisible)
        XCTAssertEqual(model.opacity, 0)
        XCTAssertFalse(model.acceptsHitTesting)
        for _ in 0..<12 where model.isVisible { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertFalse(model.isVisible)
        XCTAssertFalse(model.acceptsHitTesting)
    }
    @MainActor func testShowCancelsPendingAnimatedHideRemoval() async throws {
        let model = PlayerPlaybackControlsVisibilityModel()
        model.hide(animated: true)
        model.show(scheduleAutoHide: false, animated: false, showsPlaybackControls: true)
        try await Task.sleep(nanoseconds: 420_000_000)
        XCTAssertTrue(model.isVisible)
        XCTAssertEqual(model.opacity, 1)
        XCTAssertTrue(model.acceptsHitTesting)
    }
    @MainActor func testHideForRotationImmediatelyHidesControlsAndStaysHiddenAfterTransitionSettles() {
        let model = PlayerPlaybackControlsVisibilityModel()
        model.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
        model.hideForRotation()
        XCTAssertFalse(model.isVisible)
        XCTAssertEqual(model.opacity, 0)
        XCTAssertFalse(model.acceptsHitTesting)
        // Ending layout transition only schedules auto-hide if already visible; must not re-show hidden controls.
        model.scheduleAutoHide(showsPlaybackControls: true, isLayoutTransitioning: false)
        XCTAssertFalse(model.isVisible)
        XCTAssertEqual(model.opacity, 0)
        XCTAssertFalse(model.acceptsHitTesting)
    }
    @MainActor func testAnimatedHideWhenAlreadyHiddenDoesNotRemountControls() {
        let model = PlayerPlaybackControlsVisibilityModel()
        model.hide(animated: false)
        model.hide(animated: true)
        XCTAssertFalse(model.isVisible)
        XCTAssertEqual(model.opacity, 0)
        XCTAssertFalse(model.acceptsHitTesting)
        model.show(scheduleAutoHide: false, animated: true, showsPlaybackControls: true)
        XCTAssertTrue(model.isVisible)
        XCTAssertEqual(model.opacity, 1)
        XCTAssertTrue(model.acceptsHitTesting)
    }
    @MainActor func testToggleFullscreenActionHidesControlsInsteadOfWakingThem() {
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Rotation Controls Probe", referer: "https://www.bilibili.com",
            engine: engine)
        defer { player.stop() }
        let visibility = PlayerPlaybackControlsVisibilityModel()
        var requestFullscreenCount = 0
        var exitFullscreenCount = 0

        let enterConfig = BiliPlayerViewOptions(
            showsPlaybackControls: true,
            fullscreenMode: nil,
            onRequestFullscreen: { requestFullscreenCount += 1 },
            onExitFullscreen: { exitFullscreenCount += 1 }
        ).configuration()
        let enterActions = BiliPlayerNativeControlsActionBuilder(
            viewModel: player,
            configuration: enterConfig,
            visibilityActions: BiliPlayerPlaybackControlsVisibilityActions(
                playbackControlsVisibility: visibility, configuration: enterConfig),
            seekPreviewModel: PlayerSeekPreviewModel(),
            seekPreviewAPI: nil,
            seekPreviewContext: nil,
            holdCurrentFrameForSeek: {},
            prepareUserSeekWarmup: { _, _ in },
            resetPreparedScrubProgress: {}
        ).actions

        XCTAssertTrue(visibility.isVisible)
        enterActions.onToggleFullscreen()
        XCTAssertEqual(requestFullscreenCount, 1)
        XCTAssertFalse(visibility.isVisible)
        XCTAssertEqual(visibility.opacity, 0)
        XCTAssertFalse(visibility.acceptsHitTesting)

        let exitConfig = BiliPlayerViewOptions(
            showsPlaybackControls: true,
            fullscreenMode: .landscape(.landscapeRight),
            onRequestFullscreen: { requestFullscreenCount += 1 },
            onExitFullscreen: { exitFullscreenCount += 1 }
        ).configuration()
        let exitActions = BiliPlayerNativeControlsActionBuilder(
            viewModel: player,
            configuration: exitConfig,
            visibilityActions: BiliPlayerPlaybackControlsVisibilityActions(
                playbackControlsVisibility: visibility, configuration: exitConfig),
            seekPreviewModel: PlayerSeekPreviewModel(),
            seekPreviewAPI: nil,
            seekPreviewContext: nil,
            holdCurrentFrameForSeek: {},
            prepareUserSeekWarmup: { _, _ in },
            resetPreparedScrubProgress: {}
        ).actions

        exitActions.onToggleFullscreen()
        XCTAssertEqual(exitFullscreenCount, 1)
        XCTAssertFalse(visibility.isVisible)
        XCTAssertEqual(visibility.opacity, 0)
        XCTAssertFalse(visibility.acceptsHitTesting)
    }
}
