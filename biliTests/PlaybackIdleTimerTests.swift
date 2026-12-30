import AVFoundation
import UIKit
import XCTest

@testable import bili

final class PlaybackIdleTimerTests: XCTestCase {
    func testPolicyTruthTableCoversAllBoundaries() {
        XCTAssertTrue(
            PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
                isAppActive: true,
                isActivePlayer: true,
                playbackContentMode: .video,
                isPlaying: true,
                isTerminated: false,
                hasPlaybackFailure: false,
                isExternalPlaybackActive: false,
                isPictureInPictureActive: false
            )
        )

        let falseCases: [(String, Bool)] = [
            (
                "appInactive",
                PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
                    isAppActive: false, isActivePlayer: true, playbackContentMode: .video, isPlaying: true,
                    isTerminated: false, hasPlaybackFailure: false, isExternalPlaybackActive: false,
                    isPictureInPictureActive: false)
            ),
            (
                "notActivePlayer",
                PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
                    isAppActive: true, isActivePlayer: false, playbackContentMode: .video, isPlaying: true,
                    isTerminated: false, hasPlaybackFailure: false, isExternalPlaybackActive: false,
                    isPictureInPictureActive: false)
            ),
            (
                "audioOnly",
                PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
                    isAppActive: true, isActivePlayer: true, playbackContentMode: .audioOnly, isPlaying: true,
                    isTerminated: false, hasPlaybackFailure: false, isExternalPlaybackActive: false,
                    isPictureInPictureActive: false)
            ),
            (
                "paused",
                PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
                    isAppActive: true, isActivePlayer: true, playbackContentMode: .video, isPlaying: false,
                    isTerminated: false, hasPlaybackFailure: false, isExternalPlaybackActive: false,
                    isPictureInPictureActive: false)
            ),
            (
                "terminated",
                PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
                    isAppActive: true, isActivePlayer: true, playbackContentMode: .video, isPlaying: true,
                    isTerminated: true, hasPlaybackFailure: false, isExternalPlaybackActive: false,
                    isPictureInPictureActive: false)
            ),
            (
                "playbackFailure",
                PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
                    isAppActive: true, isActivePlayer: true, playbackContentMode: .video, isPlaying: true,
                    isTerminated: false, hasPlaybackFailure: true, isExternalPlaybackActive: false,
                    isPictureInPictureActive: false)
            ),
            (
                "externalPlayback",
                PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
                    isAppActive: true, isActivePlayer: true, playbackContentMode: .video, isPlaying: true,
                    isTerminated: false, hasPlaybackFailure: false, isExternalPlaybackActive: true,
                    isPictureInPictureActive: false)
            ),
            (
                "pictureInPicture",
                PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
                    isAppActive: true, isActivePlayer: true, playbackContentMode: .video, isPlaying: true,
                    isTerminated: false, hasPlaybackFailure: false, isExternalPlaybackActive: false,
                    isPictureInPictureActive: true)
            ),
        ]

        for (label, result) in falseCases {
            XCTAssertFalse(result, "Expected shouldKeepScreenAwake == false for case \(label)")
        }
    }

    @MainActor func testCoordinatorReasonRefCountAndDeduplicatedWrites() {
        var writes: [Bool] = []
        let coordinator = AppIdleTimerCoordinator(
            setIdleTimerDisabled: { writes.append($0) },
            isAppActiveProvider: { true },
            activePlayerProvider: { nil },
            isActivePlayerCheck: { _ in false },
            observesAppLifecycle: false
        )

        coordinator.setReason(AppIdleTimerCoordinator.playbackActiveReason, active: false)
        XCTAssertFalse(coordinator.isIdleTimerDisabled)
        XCTAssertEqual(writes, [])

        coordinator.setReason(AppIdleTimerCoordinator.playbackActiveReason, active: true)
        coordinator.setReason(AppIdleTimerCoordinator.playbackActiveReason, active: true)
        XCTAssertTrue(coordinator.isIdleTimerDisabled)
        XCTAssertEqual(writes, [true])

        coordinator.setReason(AppIdleTimerCoordinator.danmakuDiagnosticsReason, active: true)
        coordinator.setReason(AppIdleTimerCoordinator.recoveryDiagnosticsReason, active: true)
        XCTAssertTrue(coordinator.isIdleTimerDisabled)
        XCTAssertEqual(writes, [true])

        coordinator.setReason(AppIdleTimerCoordinator.playbackActiveReason, active: false)
        XCTAssertTrue(coordinator.isIdleTimerDisabled)
        XCTAssertFalse(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertEqual(writes, [true])

        coordinator.setReason(AppIdleTimerCoordinator.danmakuDiagnosticsReason, active: false)
        XCTAssertTrue(coordinator.isIdleTimerDisabled)
        XCTAssertEqual(writes, [true])

        coordinator.setReason(AppIdleTimerCoordinator.recoveryDiagnosticsReason, active: false)
        XCTAssertFalse(coordinator.isIdleTimerDisabled)
        XCTAssertEqual(writes, [true, false])

        // Verify redundant false does not re-invoke setter
        coordinator.setReason(AppIdleTimerCoordinator.recoveryDiagnosticsReason, active: false)
        XCTAssertEqual(writes, [true, false])

        coordinator.setAppActiveForTesting(false)
        XCTAssertFalse(coordinator.currentIsAppActive)
        XCTAssertEqual(writes, [true, false])
    }

    @MainActor func testActiveVideoPlaybackKeepsScreenAwakeAndStandbyStopDoesNotClear() {
        let originalIdleTimer = UIApplication.shared.isIdleTimerDisabled
        let coordinator = AppIdleTimerCoordinator.shared
        let activeCoordinator = ActivePlaybackCoordinator.shared
        defer {
            activeCoordinator.stopActivePlayback()
            coordinator.setReason(AppIdleTimerCoordinator.playbackActiveReason, active: false)
            coordinator.setReason(AppIdleTimerCoordinator.danmakuDiagnosticsReason, active: false)
            coordinator.setReason(AppIdleTimerCoordinator.recoveryDiagnosticsReason, active: false)
            UIApplication.shared.isIdleTimerDisabled = originalIdleTimer
        }

        coordinator.setReason(AppIdleTimerCoordinator.danmakuDiagnosticsReason, active: false)
        coordinator.setReason(AppIdleTimerCoordinator.recoveryDiagnosticsReason, active: false)
        coordinator.setAppActiveForTesting(true)

        let activeEngine = PlayerLifecycleEngineSpy(isPlaying: true)
        let activePlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.m3u8"),
            audioURL: nil,
            title: "Active Video",
            referer: "https://www.bilibili.com",
            playbackContentMode: .video,
            engine: activeEngine
        )
        let standbyEngine = PlayerLifecycleEngineSpy(isPlaying: false)
        let standbyPlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/standby.m3u8"),
            audioURL: nil,
            title: "Standby Video",
            referer: "https://www.bilibili.com",
            playbackContentMode: .video,
            engine: standbyEngine
        )

        activeCoordinator.activate(activePlayer)
        activePlayer.isPlaying = true
        XCTAssertTrue(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertTrue(coordinator.isIdleTimerDisabled)
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        // Standby player stop/unregister must not clear active player's keep-awake.
        activeCoordinator.register(standbyPlayer)
        standbyPlayer.stop(reason: .replacedByAnotherPlayer)
        activeCoordinator.unregister(standbyPlayer)
        XCTAssertTrue(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        // Pause releases, resume restores.
        activePlayer.pause()
        XCTAssertFalse(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        activePlayer.isPlaying = true
        XCTAssertTrue(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        // Playback error releases, clearing restores.
        activePlayer.errorMessage = "network error"
        XCTAssertFalse(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        activePlayer.errorMessage = nil
        XCTAssertTrue(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        // External playback releases.
        activeEngine.isExternalPlaybackActive = true
        activeEngine.onExternalPlaybackActiveChange?(true)
        XCTAssertFalse(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        activeEngine.isExternalPlaybackActive = false
        activeEngine.onExternalPlaybackActiveChange?(false)
        XCTAssertTrue(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        // Picture-in-Picture releases.
        activePlayer.isPictureInPictureActive = true
        XCTAssertFalse(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        activePlayer.isPictureInPictureActive = false
        XCTAssertTrue(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        // App going inactive releases, returning active restores.
        coordinator.setAppActiveForTesting(false)
        XCTAssertFalse(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        coordinator.setAppActiveForTesting(true)
        XCTAssertTrue(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)

        // Deactivating active player releases.
        activeCoordinator.deactivate(activePlayer)
        XCTAssertFalse(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        // Audio-only playback must never keep screen awake.
        let audioEngine = PlayerLifecycleEngineSpy(isPlaying: true)
        let audioPlayer = PlayerStateViewModel(
            videoURL: nil,
            audioURL: URL(string: "https://example.com/audio.m4a"),
            title: "Audio Only",
            referer: "https://www.bilibili.com",
            playbackContentMode: .audioOnly,
            engine: audioEngine
        )
        activeCoordinator.activate(audioPlayer)
        audioPlayer.isPlaying = true
        XCTAssertFalse(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)

        // Re-activating video and stopping releases.
        activeCoordinator.activate(activePlayer)
        activePlayer.isPlaying = true
        XCTAssertTrue(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        activePlayer.stop(reason: .navigation)
        XCTAssertFalse(coordinator.hasReason(AppIdleTimerCoordinator.playbackActiveReason))
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
    }

    @MainActor func testAVPlayerHLSBridgeEngineDefaultsAndTogglesDisplaySleepPrevention() {
        let engine = AVPlayerHLSBridgeEngine()
        XCTAssertTrue(engine.player.preventsDisplaySleepDuringVideoPlayback)

        engine.setPreventsDisplaySleepDuringVideoPlayback(false)
        XCTAssertFalse(engine.player.preventsDisplaySleepDuringVideoPlayback)

        engine.setPreventsDisplaySleepDuringVideoPlayback(true)
        XCTAssertTrue(engine.player.preventsDisplaySleepDuringVideoPlayback)
    }
}
