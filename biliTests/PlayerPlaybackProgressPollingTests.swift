#if DEBUG
import XCTest

@testable import bili

final class PlayerPlaybackProgressPollingTests: XCTestCase {
    @MainActor private func makePlayer(playing: Bool, firstFrame: Bool = true) -> (
        PlayerStateViewModel, PlayerLifecycleEngineSpy, VideoSurfaceContainerView
    ) {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: playing)
        let player = PlayerStateViewModel(
            videoURL: URL(fileURLWithPath: "/test.mp4"), audioURL: nil, title: "Progress polling",
            referer: "https://example.invalid", engine: engine)
        let surface = VideoSurfaceContainerView()
        // Suppress the async attach autoplay so only explicit commands reach the spy.
        player.setPlaybackIntent(false)
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        if firstFrame { engine.onFirstFrame?(engine.snapshotTime) }
        return (player, engine, surface)
    }

    @MainActor private func waitForBuffering(_ player: PlayerStateViewModel) async throws {
        for _ in 0..<100 {
            if player.isBuffering { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("A frozen nonzero clock must outlast the deferred buffering indicator")
    }

    @MainActor func testFrozenTimeDoesNotCancelBufferingOrRepeatedlyPlay() async throws {
        let (player, engine, surface) = makePlayer(playing: false)
        defer { player.stop(); withExtendedLifetime(surface) {} }
        engine.onPlaybackStateChange?(.buffering)
        player.debugPollPlaybackState()
        XCTAssertFalse(player.isBuffering)
        try await waitForBuffering(player)
        for _ in 0..<4 { player.debugPollPlaybackState() }
        XCTAssertTrue(player.isBuffering)
        XCTAssertEqual(player.bufferingCount, 1)
        XCTAssertEqual(engine.playCallCount, 0)

        engine.play()
        XCTAssertFalse(player.isBuffering)
        XCTAssertEqual(player.playbackPhase, .playing)
    }

    @MainActor func testStaleDisplayedTimeAndPositiveRateDoNotProveProgress() async throws {
        let (player, engine, surface) = makePlayer(playing: true)
        defer { player.stop(); withExtendedLifetime(surface) {} }
        // The displayed clock was last sampled at 12s. The transport stalls at 13s.
        engine.snapshotTime = 13
        engine.onPlaybackStateChange?(.buffering)
        player.debugPollPlaybackState()
        try await waitForBuffering(player)
        player.debugPollPlaybackState()
        XCTAssertTrue(player.isBuffering)
        engine.snapshotTime = 13.5
        player.debugPollPlaybackState()
        XCTAssertFalse(player.isBuffering)
        XCTAssertEqual(player.playbackPhase, .playing)
        XCTAssertEqual(engine.playCallCount, 0)
    }

    @MainActor func testExplicitPauseAndScrubRemainInControlDuringStall() {
        let (player, engine, surface) = makePlayer(playing: false)
        defer { player.stop(); withExtendedLifetime(surface) {} }
        engine.onPlaybackStateChange?(.buffering)
        player.pause()
        player.debugPollPlaybackState()
        XCTAssertFalse(player.wantsAutoplay)
        XCTAssertEqual(engine.playCallCount, 0)
        player.play()
        XCTAssertTrue(player.wantsAutoplay)
        XCTAssertEqual(engine.playCallCount, 1)
        player.beginUserScrubInteraction()
        player.debugPollPlaybackState()
        XCTAssertEqual(player.playbackPhase, .seeking)
        XCTAssertEqual(engine.playCallCount, 1)
        player.cancelUserScrubInteraction()
        XCTAssertEqual(engine.playCallCount, 2)
    }

    @MainActor func testBackgroundPauseCancelsStallWithoutAutoplayOnForeground() {
        let (player, engine, surface) = makePlayer(playing: false)
        defer { player.stop(); withExtendedLifetime(surface) {} }
        player.setBackgroundPlaybackEnabled(false)
        engine.onPlaybackStateChange?(.buffering)
        XCTAssertTrue(player.pauseForAppBackground())
        player.debugPollPlaybackState()
        player.setAppInBackgroundForNowPlaying(false)
        XCTAssertTrue(player.prepareStoppedPlaybackAfterAppBackgroundIfNeeded())
        player.debugPollPlaybackState()
        XCTAssertFalse(player.wantsAutoplay)
        XCTAssertEqual(engine.playCallCount, 0)
        player.play()
        XCTAssertEqual(engine.playCallCount, 1)
    }

    @MainActor func testFirstFrameClearsStartupBuffering() {
        let (player, engine, surface) = makePlayer(playing: false, firstFrame: false)
        defer { player.stop(); withExtendedLifetime(surface) {} }
        engine.onPlaybackStateChange?(.buffering)
        XCTAssertTrue(player.isBuffering)
        XCTAssertFalse(player.hasPresentedPlayback)
        engine.onFirstFrame?(engine.snapshotTime)
        XCTAssertTrue(player.hasPresentedPlayback)
        XCTAssertFalse(player.isBuffering)
    }
}
#endif
