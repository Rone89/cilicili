import AVFoundation
import CoreGraphics
import Foundation
import UIKit
import XCTest

@testable import bili

final class PlaybackGlobalModeAndAppReturnTests: XCTestCase {
    // MARK: - Requirement 1: Global Video Playback Mode

    func testGlobalPlaybackModeRoutingEligibilityAcrossModesAndEnvironments() {
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.shouldUsePortraitPlayerRouting(
                mode: .classic, isEligibleVideo: true, isEligibleEnvironment: true, hasRetainedMiniPlayer: false))
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.shouldUsePortraitPlayerRouting(
                mode: .automatic, isEligibleVideo: true, isEligibleEnvironment: true, hasRetainedMiniPlayer: false))
        XCTAssertTrue(
            HomePortraitPlaybackPolicy.shouldUsePortraitPlayerRouting(
                mode: .portrait, isEligibleVideo: true, isEligibleEnvironment: true, hasRetainedMiniPlayer: false))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.shouldUsePortraitPlayerRouting(
                mode: .portrait, isEligibleVideo: false, isEligibleEnvironment: true, hasRetainedMiniPlayer: false))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.shouldUsePortraitPlayerRouting(
                mode: .portrait, isEligibleVideo: true, isEligibleEnvironment: false, hasRetainedMiniPlayer: false))
        XCTAssertFalse(
            HomePortraitPlaybackPolicy.shouldUsePortraitPlayerRouting(
                mode: .portrait, isEligibleVideo: true, isEligibleEnvironment: true, hasRetainedMiniPlayer: true))

        XCTAssertTrue(HomeVideoPlaybackMode.settingsInfo.contains("全局生效"))
        XCTAssertFalse(HomeVideoPlaybackMode.settingsInfo.contains("仅对 iPhone 竖持时从首页推荐点开的视频生效"))
    }

    func testPortraitFeedSnapshotVerticalLiftMatchesLiveVideoLift() {
        let screenSize = CGSize(width: 440, height: 956)
        let landscapeRatio: CGFloat = 16.0 / 9.0
        let expectedLift = PortraitFeedChromePolicy.videoLift(
            containerSize: screenSize, aspectRatio: landscapeRatio)
        XCTAssertGreaterThan(expectedLift, 0)
        XCTAssertEqual(
            PortraitFeedChromePolicy.snapshotVerticalLift(
                isPortraitFeedActive: true, isPortraitFullscreen: true, isLandscape: false,
                containerSize: screenSize, aspectRatio: landscapeRatio),
            expectedLift, accuracy: 0.01)
        XCTAssertEqual(
            PortraitFeedChromePolicy.snapshotVerticalLift(
                isPortraitFeedActive: true, isPortraitFullscreen: true, isLandscape: false,
                containerSize: screenSize, aspectRatio: 9.0 / 16.0),
            0, accuracy: 0.01)
        XCTAssertEqual(
            PortraitFeedChromePolicy.snapshotVerticalLift(
                isPortraitFeedActive: false, isPortraitFullscreen: true, isLandscape: false,
                containerSize: screenSize, aspectRatio: landscapeRatio),
            0, accuracy: 0.01)
        XCTAssertEqual(
            PortraitFeedChromePolicy.snapshotVerticalLift(
                isPortraitFeedActive: true, isPortraitFullscreen: true, isLandscape: true,
                containerSize: CGSize(width: 956, height: 440), aspectRatio: landscapeRatio),
            0, accuracy: 0.01)
    }

    // MARK: - Requirement 2: Resume Playback On App Return Setting & Policy

    @MainActor func testResumesPlaybackOnAppReturnDefaultsFalsePersistsAndBacksUp() throws {
        let suite = "PlaybackGlobalModeAndAppReturnTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.resumesPlaybackOnAppReturnEnabled)

        store.setResumesPlaybackOnAppReturnEnabled(true)
        XCTAssertTrue(store.resumesPlaybackOnAppReturnEnabled)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).resumesPlaybackOnAppReturnEnabled)

        let archive = SettingsBackupService.exportArchive(from: defaults)
        XCTAssertEqual(
            archive.entries[LibraryStore.resumesPlaybackOnAppReturnEnabledKey],
            .bool(true))

        store.setResumesPlaybackOnAppReturnEnabled(false)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).resumesPlaybackOnAppReturnEnabled)
    }

    func testAppBackgroundResumePolicyTruthTable() {
        // Default OFF -> never auto-resumes recorded video
        XCTAssertFalse(
            PlayerAppBackgroundResumePolicy.shouldAutoResumeOnAppReturn(
                isLiveStream: false,
                continuesPlaybackInBackground: false,
                allowsOutOfAppPictureInPicture: false,
                isPictureInPictureActive: false,
                wasActivelyPlaying: true,
                resumesPlaybackOnAppReturnEnabled: false))

        // Setting ON + playing + no background playback + no out-of-app PiP -> auto-resumes
        XCTAssertTrue(
            PlayerAppBackgroundResumePolicy.shouldAutoResumeOnAppReturn(
                isLiveStream: false,
                continuesPlaybackInBackground: false,
                allowsOutOfAppPictureInPicture: false,
                isPictureInPictureActive: false,
                wasActivelyPlaying: true,
                resumesPlaybackOnAppReturnEnabled: true))

        // Setting ON + paused before leaving -> must NOT auto-resume
        XCTAssertFalse(
            PlayerAppBackgroundResumePolicy.shouldAutoResumeOnAppReturn(
                isLiveStream: false,
                continuesPlaybackInBackground: false,
                allowsOutOfAppPictureInPicture: false,
                isPictureInPictureActive: false,
                wasActivelyPlaying: false,
                resumesPlaybackOnAppReturnEnabled: true))

        // Setting ON + background playback ON -> handled by background playback, not auto-resume
        XCTAssertFalse(
            PlayerAppBackgroundResumePolicy.shouldAutoResumeOnAppReturn(
                isLiveStream: false,
                continuesPlaybackInBackground: true,
                allowsOutOfAppPictureInPicture: false,
                isPictureInPictureActive: false,
                wasActivelyPlaying: true,
                resumesPlaybackOnAppReturnEnabled: true))

        // Setting ON + out-of-app PiP ON -> does NOT auto-resume
        XCTAssertFalse(
            PlayerAppBackgroundResumePolicy.shouldAutoResumeOnAppReturn(
                isLiveStream: false,
                continuesPlaybackInBackground: false,
                allowsOutOfAppPictureInPicture: true,
                isPictureInPictureActive: false,
                wasActivelyPlaying: true,
                resumesPlaybackOnAppReturnEnabled: true))

        // Setting ON + PiP already active -> does NOT auto-resume
        XCTAssertFalse(
            PlayerAppBackgroundResumePolicy.shouldAutoResumeOnAppReturn(
                isLiveStream: false,
                continuesPlaybackInBackground: false,
                allowsOutOfAppPictureInPicture: false,
                isPictureInPictureActive: true,
                wasActivelyPlaying: true,
                resumesPlaybackOnAppReturnEnabled: true))

        // Live streams retain existing auto-resume behavior when playing
        XCTAssertTrue(
            PlayerAppBackgroundResumePolicy.shouldAutoResumeOnAppReturn(
                isLiveStream: true,
                continuesPlaybackInBackground: false,
                allowsOutOfAppPictureInPicture: true,
                isPictureInPictureActive: false,
                wasActivelyPlaying: true,
                resumesPlaybackOnAppReturnEnabled: false))
    }

    @MainActor func testPlayerViewModelAutoResumesRecordedVideoOnlyWhenSettingEnabledAndConditionsMet() {
        func makePlayingRecorderPlayer(
            backgroundPlayback: Bool,
            pipControllerEnabled: Bool,
            outOfAppAutoPiP: Bool,
            resumeOnReturn: Bool,
            startPlaying: Bool = true
        ) -> (PlayerStateViewModel, PlayerLifecycleEngineSpy, VideoSurfaceContainerView) {
            let engine = PlayerLifecycleEngineSpy(isPlaying: startPlaying)
            engine.snapshotTime = 32
            let vm = PlayerStateViewModel(
                videoURL: URL(string: "https://example.com/v.m4s"),
                audioURL: nil,
                title: "test",
                referer: "https://www.bilibili.com/video/BV1test",
                durationHint: 120,
                resumeTime: 0,
                metricsID: "BV1test",
                engine: engine)
            let surface = VideoSurfaceContainerView()
            vm.attachSurface(surface, prefersNativePlaybackControls: false)
            vm.setBackgroundPlaybackEnabled(backgroundPlayback)
            vm.setPictureInPictureEnabled(pipControllerEnabled)
            vm.setAutomaticPictureInPictureFromInlineAllowed(outOfAppAutoPiP)
            vm.setResumesPlaybackOnAppReturnEnabled(resumeOnReturn)
            ActivePlaybackCoordinator.shared.activate(vm)
            vm.wantsAutoplay = startPlaying
            vm.isPlaying = startPlaying
            return (vm, engine, surface)
        }

        // 1. Default OFF: stays stopped on return
        do {
            let (vm, _, surface) = makePlayingRecorderPlayer(
                backgroundPlayback: false, pipControllerEnabled: false, outOfAppAutoPiP: false, resumeOnReturn: false)
            _ = surface
            XCTAssertTrue(vm.pauseForAppBackground())
            XCTAssertTrue(vm.isPlaybackStoppedForAppBackground)
            XCTAssertFalse(vm.shouldResumePlaybackAfterAppBackground)
            XCTAssertFalse(vm.resumePlaybackAfterAppBackgroundIfNeeded())
            vm.stop()
        }

        // 2. Setting ON + playing + no background playback + no out-of-app PiP: resumes on return
        do {
            let (vm, engine, surface) = makePlayingRecorderPlayer(
                backgroundPlayback: false, pipControllerEnabled: false, outOfAppAutoPiP: false, resumeOnReturn: true)
            _ = surface
            XCTAssertTrue(vm.pauseForAppBackground())
            XCTAssertFalse(vm.isPlaybackStoppedForAppBackground)
            XCTAssertTrue(vm.shouldResumePlaybackAfterAppBackground)
            XCTAssertTrue(vm.resumePlaybackAfterAppBackgroundIfNeeded())
            XCTAssertTrue(vm.wantsAutoplay)
            XCTAssertGreaterThan(engine.playCallCount, 0)
            vm.stop()
        }

        // 3. Setting ON + in-app mini window ON (pipControllerEnabled=true) + out-of-app PiP OFF (outOfAppAutoPiP=false): still resumes on return
        do {
            let (vm, _, surface) = makePlayingRecorderPlayer(
                backgroundPlayback: false, pipControllerEnabled: true, outOfAppAutoPiP: false, resumeOnReturn: true)
            _ = surface
            XCTAssertTrue(vm.pauseForAppBackground())
            XCTAssertTrue(vm.shouldResumePlaybackAfterAppBackground)
            XCTAssertTrue(vm.resumePlaybackAfterAppBackgroundIfNeeded())
            vm.stop()
        }

        // 4. Setting ON + out-of-app PiP ON: does NOT auto-resume
        do {
            let (vm, _, surface) = makePlayingRecorderPlayer(
                backgroundPlayback: false, pipControllerEnabled: true, outOfAppAutoPiP: true, resumeOnReturn: true)
            _ = surface
            XCTAssertTrue(vm.pauseForAppBackground())
            XCTAssertTrue(vm.isPlaybackStoppedForAppBackground)
            XCTAssertFalse(vm.shouldResumePlaybackAfterAppBackground)
            XCTAssertFalse(vm.resumePlaybackAfterAppBackgroundIfNeeded())
            vm.stop()
        }

        // 5. Setting ON + paused before leaving: does NOT auto-resume
        do {
            let (vm, _, surface) = makePlayingRecorderPlayer(
                backgroundPlayback: false, pipControllerEnabled: false, outOfAppAutoPiP: false, resumeOnReturn: true,
                startPlaying: false)
            _ = surface
            XCTAssertTrue(vm.pauseForAppBackground())
            XCTAssertTrue(vm.isPlaybackStoppedForAppBackground)
            XCTAssertFalse(vm.shouldResumePlaybackAfterAppBackground)
            XCTAssertFalse(vm.resumePlaybackAfterAppBackgroundIfNeeded())
            vm.stop()
        }
    }
}
