import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI
import UIKit
import XCTest

@testable import bili

final class PlayerFormalPlaybackConfigurationTests: XCTestCase {
    @MainActor func testTelegramProgressThumbTracksPlaybackPosition() {
        let width: CGFloat = 200
        let diameter: CGFloat = 16
        XCTAssertEqual(
            PlayerNativeProgressSlider.thumbLeadingOffset(progress: 0, width: width, thumbDiameter: diameter), 0)
        XCTAssertEqual(
            PlayerNativeProgressSlider.thumbLeadingOffset(progress: 0.5, width: width, thumbDiameter: diameter), 92)
        XCTAssertEqual(
            PlayerNativeProgressSlider.thumbLeadingOffset(progress: 1, width: width, thumbDiameter: diameter), 184)
    }
    @MainActor func testBottomEdgeHairlineProgressStyleUsesSlimTrackAndExpandsWhileEditing() {
        XCTAssertTrue(PlayerNativeProgressStyle.bottomEdgeHairline.usesEdgeToEdgeBottomAlignment)
        XCTAssertFalse(PlayerNativeProgressStyle.telegram.usesEdgeToEdgeBottomAlignment)
        XCTAssertFalse(PlayerNativeProgressStyle.standard.usesEdgeToEdgeBottomAlignment)
        XCTAssertEqual(
            PlayerNativeProgressSlider.resolvedTrackHeight(
                for: .bottomEdgeHairline, isEditing: false, sliderVisualScale: 0.82), 4.0, accuracy: 0.001)
        XCTAssertEqual(
            PlayerNativeProgressSlider.resolvedTrackHeight(
                for: .bottomEdgeHairline, isEditing: true, sliderVisualScale: 0.82), 10.0, accuracy: 0.001)
        XCTAssertEqual(PlayerNativeProgressSlider.bottomEdgeLayoutHeight, 28.0, accuracy: 0.001)
        XCTAssertEqual(PlayerNativeProgressSlider.bottomEdgeHitHeight, 44.0, accuracy: 0.001)
        XCTAssertEqual(
            PlayerNativeProgressSlider.resolvedTrackHeight(for: .telegram, isEditing: false, sliderVisualScale: 0.92),
            8.0, accuracy: 0.001)
        XCTAssertEqual(
            PlayerNativeProgressSlider.resolvedTrackHeight(for: .telegram, isEditing: true, sliderVisualScale: 0.92),
            10.0, accuracy: 0.001)

        // All full-height bottom progress bars (portrait/landscape/swipe-feed/audio) use pure clear glass with a
        // transparent unplayed track, no redundant manual white border, and restrained translucent played fill.
        XCTAssertTrue(
            PlayerNativeProgressTrackStylePolicy.usesClearGlassTrack(
                style: .bottomEdgeHairline, usesCompactTrack: false, isEditing: false))
        XCTAssertEqual(
            PlayerNativeProgressTrackStylePolicy.unplayedTrackOpacity(
                style: .bottomEdgeHairline, usesCompactTrack: false, isEditing: false), 0, accuracy: 0.001)
        XCTAssertEqual(
            PlayerNativeProgressTrackStylePolicy.unplayedTrackOpacity(
                style: .bottomEdgeHairline, usesCompactTrack: false, isEditing: true), 0, accuracy: 0.001)
        XCTAssertEqual(
            PlayerNativeProgressTrackStylePolicy.unplayedTrackOpacity(
                style: .telegram, usesCompactTrack: false, isEditing: false), 0, accuracy: 0.001)
        XCTAssertFalse(
            PlayerNativeProgressTrackStylePolicy.drawsManualStroke(
                style: .bottomEdgeHairline, usesCompactTrack: false, isEditing: false))
        XCTAssertLessThanOrEqual(
            PlayerNativeProgressTrackStylePolicy.playedTrackOpacity(isEditing: false, highContrast: false), 0.60)
        XCTAssertGreaterThan(
            PlayerNativeProgressTrackStylePolicy.playedTrackOpacity(isEditing: true, highContrast: false),
            PlayerNativeProgressTrackStylePolicy.playedTrackOpacity(isEditing: false, highContrast: false))
        XCTAssertGreaterThan(
            PlayerNativeProgressTrackStylePolicy.playedTrackOpacity(isEditing: false, highContrast: true), 0.80)
        // Compact 3.5 pt idle hairline retains subtle unplayed visibility, switching to clear glass when expanded.
        XCTAssertFalse(
            PlayerNativeProgressTrackStylePolicy.usesClearGlassTrack(
                style: .bottomEdgeHairline, usesCompactTrack: true, isEditing: false))
        XCTAssertGreaterThan(
            PlayerNativeProgressTrackStylePolicy.unplayedTrackOpacity(
                style: .bottomEdgeHairline, usesCompactTrack: true, isEditing: false), 0)
        XCTAssertTrue(
            PlayerNativeProgressTrackStylePolicy.usesClearGlassTrack(
                style: .bottomEdgeHairline, usesCompactTrack: true, isEditing: true))
        XCTAssertEqual(
            PlayerNativeProgressTrackStylePolicy.unplayedTrackOpacity(
                style: .bottomEdgeHairline, usesCompactTrack: true, isEditing: true), 0, accuracy: 0.001)
    }
    @MainActor func testAdaptivePlayerControlMetricsScaleAcrossPhoneDuoAndIPad() {
        let duoCover = PlayerNativeControlMetrics.adaptive(
            for: CGSize(width: 381, height: 214), horizontalSizeClass: .compact, verticalSizeClass: .regular,
            isFullscreen: false)
        XCTAssertEqual(duoCover.controlHeight, 32)
        XCTAssertEqual(duoCover.horizontalEdgeInset, 16)
        XCTAssertNil(duoCover.maxChromeWidth)
        let compactPhone = PlayerNativeControlMetrics.adaptive(
            for: CGSize(width: 390, height: 220), horizontalSizeClass: .compact, verticalSizeClass: .regular,
            isFullscreen: false)
        XCTAssertEqual(compactPhone.controlHeight, 34)
        XCTAssertEqual(compactPhone.horizontalEdgeInset, 16)
        let proMaxInline = PlayerNativeControlMetrics.adaptive(
            for: CGSize(width: 440, height: 248), horizontalSizeClass: .compact, verticalSizeClass: .regular,
            isFullscreen: false)
        XCTAssertEqual(proMaxInline.controlHeight, 36)
        XCTAssertEqual(proMaxInline.horizontalEdgeInset, 20)
        let portraitFullscreen = PlayerNativeControlMetrics.adaptive(
            for: CGSize(width: 440, height: 956), horizontalSizeClass: .compact, verticalSizeClass: .regular,
            isFullscreen: true)
        XCTAssertEqual(portraitFullscreen.controlHeight, 38)
        XCTAssertEqual(portraitFullscreen.horizontalEdgeInset, 16)
        let duoInner = PlayerNativeControlMetrics.adaptive(
            for: CGSize(width: 669, height: 376), horizontalSizeClass: .regular, verticalSizeClass: .regular,
            isFullscreen: false)
        XCTAssertEqual(duoInner.controlHeight, 38)
        XCTAssertEqual(duoInner.horizontalEdgeInset, 24)
        let landscapeFullscreen = PlayerNativeControlMetrics.adaptive(
            for: CGSize(width: 956, height: 440), horizontalSizeClass: .compact, verticalSizeClass: .compact,
            isFullscreen: true, isLandscapeFullscreen: true)
        XCTAssertEqual(landscapeFullscreen.controlHeight, 40)
        XCTAssertEqual(landscapeFullscreen.horizontalEdgeInset, 28)
        XCTAssertEqual(landscapeFullscreen.maxChromeWidth, 960)
        let iPadWideFullscreen = PlayerNativeControlMetrics.adaptive(
            for: CGSize(width: 1366, height: 1024), horizontalSizeClass: .regular, verticalSizeClass: .regular,
            isFullscreen: true, isLandscapeFullscreen: true)
        XCTAssertEqual(iPadWideFullscreen.controlHeight, 44)
        XCTAssertEqual(iPadWideFullscreen.horizontalEdgeInset, 32)
        XCTAssertNil(iPadWideFullscreen.maxChromeWidth)
    }
    @MainActor func testFineScrubCalculatorScalesProgressAndClampsCleanly() {
        XCTAssertEqual(PlayerNativeProgressScrubCalculator.fineScrubScale(verticalLift: 0), 1.0, accuracy: 0.001)
        XCTAssertEqual(PlayerNativeProgressScrubCalculator.fineScrubScale(verticalLift: 31.9), 1.0, accuracy: 0.001)
        XCTAssertEqual(PlayerNativeProgressScrubCalculator.fineScrubScale(verticalLift: 32), 0.5, accuracy: 0.001)
        XCTAssertEqual(PlayerNativeProgressScrubCalculator.fineScrubScale(verticalLift: 63.9), 0.5, accuracy: 0.001)
        XCTAssertEqual(PlayerNativeProgressScrubCalculator.fineScrubScale(verticalLift: 64), 0.25, accuracy: 0.001)
        XCTAssertEqual(PlayerNativeProgressScrubCalculator.fineScrubScale(verticalLift: 120), 0.25, accuracy: 0.001)
        XCTAssertEqual(
            PlayerNativeProgressScrubCalculator.adjustedProgress(
                anchorProgress: 0.5, anchorX: 100, currentX: 140, width: 200, scale: 1.0), 0.7, accuracy: 0.0001)
        XCTAssertEqual(
            PlayerNativeProgressScrubCalculator.adjustedProgress(
                anchorProgress: 0.5, anchorX: 100, currentX: 140, width: 200, scale: 0.5), 0.6, accuracy: 0.0001)
        XCTAssertEqual(
            PlayerNativeProgressScrubCalculator.adjustedProgress(
                anchorProgress: 0.5, anchorX: 100, currentX: 140, width: 200, scale: 0.25), 0.55, accuracy: 0.0001)
        XCTAssertEqual(
            PlayerNativeProgressScrubCalculator.adjustedProgress(
                anchorProgress: 0.9, anchorX: 100, currentX: 300, width: 200, scale: 1.0), 1.0, accuracy: 0.0001)
        XCTAssertEqual(
            PlayerNativeProgressScrubCalculator.adjustedProgress(
                anchorProgress: 0.1, anchorX: 100, currentX: 0, width: 200, scale: 1.0), 0.0, accuracy: 0.0001)
        XCTAssertEqual(
            PlayerNativeProgressScrubCalculator.adjustedProgress(
                anchorProgress: 0.5, anchorX: 100, currentX: 140, width: 0, scale: 1.0), 0.0, accuracy: 0.0001)
    }
    @MainActor func testPortraitSubtitleLayerUsesCompactBottomClearanceWithBottomEdgeControls() {
        XCTAssertEqual(
            VideoDetailPlayerSurfaceSubtitleLayer.resolvedBottomPadding(
                controlsVisible: false, isFullscreen: false, contentBottomInset: 0), 24, accuracy: 0.001)
        XCTAssertEqual(
            VideoDetailPlayerSurfaceSubtitleLayer.resolvedBottomPadding(
                controlsVisible: true, isFullscreen: false, contentBottomInset: 0), 48, accuracy: 0.001)
        XCTAssertEqual(
            VideoDetailPlayerSurfaceSubtitleLayer.resolvedBottomPadding(
                controlsVisible: true, isFullscreen: true, contentBottomInset: 12), 82, accuracy: 0.001)
    }
    @MainActor func testControlsOverlayShowsOnlyProgressBarWhileScrubbing() {
        // Surface horizontal swipe when controls were hidden -> only progress bar appears, button row unmounted
        let hiddenSurfaceScrub = PlayerControlsOverlayPresentation.resolve(
            showsActivePlaybackControls: false, playbackControlsOpacity: 0, playbackControlsAllowsHitTesting: false,
            activeScrubSource: .surfaceGesture, allowsProgressOnlyOverlay: true)
        XCTAssertTrue(hiddenSurfaceScrub.isProgressOnlyScrubbing)
        XCTAssertFalse(hiddenSurfaceScrub.showsAuxiliaryChrome)
        XCTAssertEqual(hiddenSurfaceScrub.auxiliaryChromeOpacity, 0, accuracy: 0.001)
        XCTAssertFalse(hiddenSurfaceScrub.auxiliaryChromeAllowsHitTesting)
        XCTAssertTrue(hiddenSurfaceScrub.showsPlaybackControlsContainer)
        XCTAssertFalse(hiddenSurfaceScrub.showsControlButtonRow)
        XCTAssertEqual(hiddenSurfaceScrub.playbackControlsContainerOpacity, 1, accuracy: 0.001)
        XCTAssertFalse(hiddenSurfaceScrub.playbackControlsContainerAllowsHitTesting)
        // End of surface swipe while controls remain hidden -> button row stays false (cannot flash during dismiss)
        let hiddenAfterSwipe = PlayerControlsOverlayPresentation.resolve(
            showsActivePlaybackControls: false, playbackControlsOpacity: 0, playbackControlsAllowsHitTesting: false,
            activeScrubSource: nil, allowsProgressOnlyOverlay: true)
        XCTAssertFalse(hiddenAfterSwipe.isProgressOnlyScrubbing)
        XCTAssertFalse(hiddenAfterSwipe.showsAuxiliaryChrome)
        XCTAssertFalse(hiddenAfterSwipe.showsPlaybackControlsContainer)
        XCTAssertFalse(hiddenAfterSwipe.showsControlButtonRow)
        // Direct progress slider drag when controls were visible -> hides all other chrome, keeps slider hit-testable
        let directSliderScrub = PlayerControlsOverlayPresentation.resolve(
            showsActivePlaybackControls: true, playbackControlsOpacity: 1, playbackControlsAllowsHitTesting: true,
            activeScrubSource: .nativeProgress, allowsProgressOnlyOverlay: true)
        XCTAssertTrue(directSliderScrub.isProgressOnlyScrubbing)
        XCTAssertFalse(directSliderScrub.showsAuxiliaryChrome)
        XCTAssertEqual(directSliderScrub.auxiliaryChromeOpacity, 0, accuracy: 0.001)
        XCTAssertFalse(directSliderScrub.auxiliaryChromeAllowsHitTesting)
        XCTAssertTrue(directSliderScrub.showsPlaybackControlsContainer)
        XCTAssertFalse(directSliderScrub.showsControlButtonRow)
        XCTAssertEqual(directSliderScrub.playbackControlsContainerOpacity, 1, accuracy: 0.001)
        XCTAssertTrue(directSliderScrub.playbackControlsContainerAllowsHitTesting)
        // End of scrub restores normal visibility when controls are active
        let idleVisible = PlayerControlsOverlayPresentation.resolve(
            showsActivePlaybackControls: true, playbackControlsOpacity: 1, playbackControlsAllowsHitTesting: true,
            activeScrubSource: nil, allowsProgressOnlyOverlay: true)
        XCTAssertFalse(idleVisible.isProgressOnlyScrubbing)
        XCTAssertTrue(idleVisible.showsAuxiliaryChrome)
        XCTAssertEqual(idleVisible.auxiliaryChromeOpacity, 1, accuracy: 0.001)
        XCTAssertTrue(idleVisible.auxiliaryChromeAllowsHitTesting)
        XCTAssertTrue(idleVisible.showsPlaybackControlsContainer)
        XCTAssertTrue(idleVisible.showsControlButtonRow)
        XCTAssertEqual(idleVisible.playbackControlsContainerOpacity, 1, accuracy: 0.001)
        XCTAssertTrue(idleVisible.playbackControlsContainerAllowsHitTesting)
        // SeekPreviewModel updates scrubState only across beginScrub / endScrub
        let previewModel = PlayerSeekPreviewModel()
        XCTAssertNil(previewModel.scrubState.activeSource)
        previewModel.beginScrub(api: nil, context: nil, source: .surfaceGesture, progress: 0.25, duration: 120)
        XCTAssertEqual(previewModel.scrubState.activeSource, .surfaceGesture)
        previewModel.endScrub()
        XCTAssertNil(previewModel.scrubState.activeSource)
    }
    @MainActor func testControlsOverlayUnmountsButtonRowAndUIKitAccessoriesWhileScrubbing() {
        let probeID = "test.player.controls.buttonRowProbe"
        for progressStyle in [PlayerNativeProgressStyle.bottomEdgeHairline, .telegram] {
            let clock = PlayerPlaybackClock()
            clock.update(time: 30, duration: 120, force: true)
            let scrubState = PlayerScrubChromeState()
            func makeChromeState(showsControls: Bool) -> BiliPlayerSurfaceChromeState {
                BiliPlayerSurfaceChromeState(
                    presentation: .embedded, surfaceOverlay: nil, rotationSnapshot: nil, seekSnapshot: nil,
                    appBackgroundRecoverySnapshot: nil, rotationFallbackCoverURL: nil, rotationSnapshotOpacity: 0,
                    seekSnapshotOpacity: 0, appBackgroundRecoverySnapshotOpacity: 0,
                    constrainsRotationSnapshotToVideoAspect: false, showsPlayerLoadingChrome: false, isBuffering: false,
                    isPlaying: true, hasPresentedPlayback: true, showsInlineLoadingProgress: false,
                    isUserSeeking: scrubState.isScrubbing, showsActivePlaybackControls: showsControls,
                    playbackControlsOpacity: showsControls ? 1 : 0, playbackControlsAllowsHitTesting: showsControls,
                    topLeadingControlsAccessory: nil, topCenterControlsAccessory: nil,
                    topTrailingControlsAccessory: nil, isFullscreenActive: false, controlsBottomLift: 0,
                    controlsHorizontalInset: 0, contentInsets: EdgeInsets(), errorMessage: nil)
            }
            func makeRootView(showsControls: Bool) -> AnyView {
                let actions = PlayerNativePlaybackControlsActions(
                    onScrubStart: { _ in }, onScrubChanged: { _ in }, onScrubEnded: { _ in }, onScrubCancelled: {},
                    onTogglePlayback: {}, onToggleDanmaku: {}, onToggleFullscreen: {})
                let controls = PlayerNativePlaybackControls(
                    clock: clock, metrics: .portrait, layout: .standard, canSeek: true, isPlaying: true,
                    isDanmakuEnabled: true, showsDanmakuButton: false, canToggleFullscreen: true,
                    isFullscreenActive: false,
                    controlsAccessory: AnyView(ScrubButtonRowUIKitProbe(identifier: probeID)),
                    controlsCenterAccessory: nil, progressStyle: progressStyle, actions: actions)
                return AnyView(
                    BiliPlayerControlsOverlayLayer(
                        state: makeChromeState(showsControls: showsControls), playbackControls: AnyView(controls),
                        usesEdgeToEdgeBottomProgress: progressStyle.usesEdgeToEdgeBottomAlignment,
                        scrubState: scrubState, allowsProgressOnlyOverlay: true
                    ).frame(width: 390, height: 220))
            }
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 220))
            let host = UIHostingController(rootView: makeRootView(showsControls: false))
            host.view.frame = window.bounds
            window.rootViewController = host
            window.makeKeyAndVisible()
            func flushLayout() {
                host.view.setNeedsLayout()
                host.view.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                host.view.layoutIfNeeded()
            }
            func findProbeButton(in view: UIView) -> UIButton? {
                if let button = view as? UIButton, button.accessibilityIdentifier == probeID { return button }
                for subview in view.subviews { if let match = findProbeButton(in: subview) { return match } }
                return nil
            }
            // 1. Controls hidden + reactive surface swipe (without replacing rootView) -> button row MUST NOT mount
            flushLayout()
            XCTAssertNil(findProbeButton(in: host.view))
            scrubState.update(source: .surfaceGesture)
            flushLayout()
            XCTAssertNil(
                findProbeButton(in: host.view),
                "Style \(progressStyle): button row must remain unmounted during reactive hidden surface swipe")
            // 2. Controls visible + idle -> button row mounts normally
            scrubState.update(source: nil)
            host.rootView = makeRootView(showsControls: true)
            flushLayout()
            XCTAssertNotNil(
                findProbeButton(in: host.view),
                "Style \(progressStyle): button row should mount when controls are visible and idle")
            // 3. Controls visible -> reactive direct slider drag (without replacing rootView) -> button row immediately unmounts
            scrubState.update(source: .nativeProgress)
            flushLayout()
            XCTAssertNil(
                findProbeButton(in: host.view),
                "Style \(progressStyle): button row must unmount while dragging progress slider")
            // 4. Release while controls stay visible -> button row remounts
            scrubState.update(source: nil)
            flushLayout()
            XCTAssertNotNil(
                findProbeButton(in: host.view),
                "Style \(progressStyle): button row should remount after ending direct slider drag")
            // 5. Hide controls -> button row unmounts cleanly
            host.rootView = makeRootView(showsControls: false)
            flushLayout()
            XCTAssertNil(
                findProbeButton(in: host.view),
                "Style \(progressStyle): button row must stay unmounted when controls are hidden")
            window.isHidden = true
            window.rootViewController = nil
        }
    }
    @MainActor func testLeadingControlsAccessoryMountsRightOfPlaybackToggleAndLeftOfTrailingAccessory() {
        let leadingProbeID = "test.player.controls.leadingProbe"
        let trailingProbeID = "test.player.controls.trailingProbe"
        for width in [CGFloat(390), CGFloat(852)] {
            let clock = PlayerPlaybackClock()
            clock.update(time: 30, duration: 120, force: true)
            let actions = PlayerNativePlaybackControlsActions(
                onScrubStart: { _ in }, onScrubChanged: { _ in }, onScrubEnded: { _ in }, onScrubCancelled: {},
                onTogglePlayback: {}, onToggleDanmaku: {}, onToggleFullscreen: {})
            let row = PlayerNativeControlButtonRow(
                clock: clock, metrics: width > 600 ? .landscape : .portrait, layout: .standard, isPlaying: true,
                isDanmakuEnabled: true, showsDanmakuButton: false, canToggleFullscreen: true,
                isFullscreenActive: width > 600,
                controlsLeadingAccessory: AnyView(ScrubButtonRowUIKitProbe(identifier: leadingProbeID)),
                controlsAccessory: AnyView(ScrubButtonRowUIKitProbe(identifier: trailingProbeID)),
                controlsCenterAccessory: nil, hidesTimeLabel: true, actions: actions
            ).frame(width: width, height: 44)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 44))
            let host = UIHostingController(rootView: row)
            host.view.frame = window.bounds
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            host.view.layoutIfNeeded()
            func findProbe(id: String, in view: UIView) -> UIButton? {
                if let button = view as? UIButton, button.accessibilityIdentifier == id { return button }
                for subview in view.subviews { if let match = findProbe(id: id, in: subview) { return match } }
                return nil
            }
            let leadingButton = findProbe(id: leadingProbeID, in: host.view)
            let trailingButton = findProbe(id: trailingProbeID, in: host.view)
            XCTAssertNotNil(leadingButton, "Width \(width): leading accessory should mount")
            XCTAssertNotNil(trailingButton, "Width \(width): trailing accessory should mount")
            if let leadingButton, let trailingButton {
                let leadingFrame = leadingButton.convert(leadingButton.bounds, to: window)
                let trailingFrame = trailingButton.convert(trailingButton.bounds, to: window)
                XCTAssertGreaterThan(leadingFrame.minX, 0)
                XCTAssertLessThan(leadingFrame.maxX, trailingFrame.minX)
            }
            window.isHidden = true
            window.rootViewController = nil
        }
    }
    @MainActor func testSystemControlsHostViewKeepsVolumeViewVisibleAndFullSizedInsideClippedHost() {
        let host = PlayerSystemControlsHostView(frame: PlayerSystemControlsHostView.hiddenVolumeViewFrame)
        host.prepareForWindowHosting()
        XCTAssertFalse(host.clipsToBounds)
        XCTAssertFalse(host.volumeView.clipsToBounds)
        XCTAssertEqual(host.alpha, 1.0, accuracy: 0.001)
        XCTAssertFalse(host.volumeView.isHidden)
        XCTAssertEqual(host.volumeView.alpha, 1.0, accuracy: 0.001)
        XCTAssertTrue(host.volumeView.showsVolumeSlider)
        XCTAssertEqual(host.volumeView.frame, PlayerSystemControlsHostView.hiddenVolumeViewFrame)
        XCTAssertTrue(host.accessibilityElementsHidden)
    }
    @MainActor func testLivePlayerControlLayoutOnlyKeepsNavigationActions() {
        XCTAssertFalse(BiliPlayerControlLayout.live.showsProgress)
        XCTAssertFalse(BiliPlayerControlLayout.live.showsPlaybackToggle)
        XCTAssertFalse(BiliPlayerControlLayout.live.showsTimeLabel)
        XCTAssertFalse(BiliPlayerControlLayout.livePiliPod.showsProgress)
        XCTAssertTrue(BiliPlayerControlLayout.livePiliPod.showsPlaybackToggle)
        XCTAssertFalse(BiliPlayerControlLayout.livePiliPod.showsTimeLabel)
        XCTAssertTrue(BiliPlayerControlLayout.standard.showsProgress)
        XCTAssertTrue(BiliPlayerControlLayout.standard.showsPlaybackToggle)
        XCTAssertTrue(BiliPlayerControlLayout.standard.showsTimeLabel)
    }
    @MainActor func testSystemNowPlayingPublicationPolicyForForegroundAndBackgroundHandoff() {
        XCTAssertTrue(PlayerSystemMediaPresentationPolicy.publishesNowPlayingInfo)
        XCTAssertFalse(
            PlayerSystemMediaPresentationPolicy.continuesPlaybackInBackground(
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: false))
        XCTAssertTrue(
            PlayerSystemMediaPresentationPolicy.continuesPlaybackInBackground(
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: true))
        XCTAssertTrue(
            PlayerSystemMediaPresentationPolicy.continuesPlaybackInBackground(
                playbackContentMode: .video, isLiveStream: true, backgroundPlaybackEnabled: true))
        XCTAssertTrue(
            PlayerSystemMediaPresentationPolicy.continuesPlaybackInBackground(
                playbackContentMode: .audioOnly, isLiveStream: false, backgroundPlaybackEnabled: false))
        XCTAssertEqual(PlayerSystemMediaPresentationPolicy.mediaType(for: .video), .video)
        XCTAssertEqual(PlayerSystemMediaPresentationPolicy.mediaType(for: .audioOnly), .audio)

        // Without background playback or listen mode, neither foreground nor background publishes Now Playing.
        XCTAssertFalse(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: false,
                isAppInBackground: false))
        XCTAssertFalse(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: false,
                isAppInBackground: true))
        XCTAssertFalse(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: true, backgroundPlaybackEnabled: false,
                isAppInBackground: true))

        // Foreground playback with background playback (or listen mode) and auto-inline PiP OFF pre-publishes immediately.
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: true,
                isAppInBackground: false, allowsAutoInlinePictureInPicture: false, isPictureInPictureActive: false))
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: false, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: true,
                isAppInBackground: false, allowsAutoInlinePictureInPicture: false, isPictureInPictureActive: false))
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: false, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: true,
                isAppInBackground: false, allowsAutoInlinePictureInPicture: false, isPictureInPictureActive: false))
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .audioOnly, isLiveStream: false, backgroundPlaybackEnabled: false,
                isAppInBackground: false, allowsAutoInlinePictureInPicture: false, isPictureInPictureActive: false))

        // Foreground stays silent when paused (even with retainsPausedSessionInBackground), auto-PiP enabled, active PiP, inactive, terminated, or failed.
        let foregroundSilentStates = [
            (true, false, false, false, false, true, false, false),
            (true, true, true, false, false, false, true, false),
            (true, true, true, false, false, false, false, true),
            (false, true, true, false, false, false, false, false),
            (true, true, true, true, false, false, false, false),
            (true, true, true, false, true, false, false, false),
        ]
        for state in foregroundSilentStates {
            XCTAssertFalse(
                PlayerNowPlayingPublicationPolicy.shouldPublish(
                    isActive: state.0, wantsAutoplay: state.1, isPlaying: state.2, isTerminated: state.3,
                    hasPlaybackFailure: state.4, playbackContentMode: .video, isLiveStream: false,
                    backgroundPlaybackEnabled: true, isAppInBackground: false,
                    retainsPausedSessionInBackground: state.5,
                    allowsAutoInlinePictureInPicture: state.6, isPictureInPictureActive: state.7))
        }

        // Background playback with background-playback enabled publishes when active, healthy, and playing (or retained pause), including auto-inline PiP.
        let playbackStates = [
            (true, true, false, false, false, false, true),
            (true, false, true, false, false, false, true),
            (true, false, false, false, false, false, false),
            (true, false, false, false, false, true, true),
            (false, true, true, false, false, false, false),
            (true, true, true, true, false, false, false),
            (true, true, true, false, true, false, false),
        ]
        for state in playbackStates {
            XCTAssertEqual(
                PlayerNowPlayingPublicationPolicy.shouldPublish(
                    isActive: state.0, wantsAutoplay: state.1, isPlaying: state.2, isTerminated: state.3,
                    hasPlaybackFailure: state.4, playbackContentMode: .video, isLiveStream: false,
                    backgroundPlaybackEnabled: true, isAppInBackground: true,
                    retainsPausedSessionInBackground: state.5), state.6)
        }
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: true,
                isAppInBackground: true, allowsAutoInlinePictureInPicture: true))
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: true, backgroundPlaybackEnabled: true,
                isAppInBackground: true))
    }
    @MainActor func testBackgroundPlaybackPreferenceDefaultsOffAndPersists() {
        let suite = "PlayerFormalPlaybackConfigurationTests.backgroundPlayback.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.backgroundPlaybackEnabled)
        store.setBackgroundPlaybackEnabled(true)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).backgroundPlaybackEnabled)
        store.setBackgroundPlaybackEnabled(false)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).backgroundPlaybackEnabled)
    }
    @MainActor func testAudioOnlyPlaybackPrepublishesInForegroundAndPublishesInBackground() {
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .audioOnly, isAppInBackground: false))
        XCTAssertFalse(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: false, isPlaying: false, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .audioOnly, isAppInBackground: false,
                retainsPausedSessionInBackground: true))
        XCTAssertFalse(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .audioOnly, isAppInBackground: false, isPictureInPictureActive: true))
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .audioOnly, isAppInBackground: true))
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: false, isPlaying: false, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .audioOnly, isAppInBackground: true,
                retainsPausedSessionInBackground: true))
        XCTAssertFalse(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: false, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .audioOnly, isAppInBackground: true))
    }
    @MainActor func testPlayerRemoteControlSessionPrepublishesForDirectHandoffAndClearsOnPauseOrAutoPiP() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        PlayerSystemMediaControls.clear()
        defer {
            coordinator.stopActivePlayback()
            PlayerSystemMediaControls.clear()
        }

        let standardEngine = PlayerLifecycleEngineSpy(isPlaying: true)
        let standardPlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.mp4"), audioURL: nil, title: "普通视频",
            authorName: "UP主A", referer: "https://www.bilibili.com", playbackContentMode: .video,
            engine: standardEngine)
        defer { standardPlayer.stop() }
        coordinator.activate(standardPlayer)
        standardPlayer.setBackgroundPlaybackEnabled(false)
        standardPlayer.setPlaybackIntent(true)
        standardEngine.onPlaybackStateChange?(.playing)
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)

        // Exiting to background with backgroundPlaybackEnabled == false must not publish Now Playing.
        standardPlayer.setAppInBackgroundForNowPlaying(true)
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)

        // Enabling background playback (with auto-inline PiP OFF) while in background publishes .audio Now Playing & remote controls.
        standardPlayer.setPictureInPictureEnabled(false)
        standardPlayer.setBackgroundPlaybackEnabled(true)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyMediaType] as? UInt,
            MPNowPlayingInfoMediaType.audio.rawValue)

        // Pausing while in background retains paused Now Playing session so Lock Screen / Dynamic Island resume works.
        standardPlayer.pause()
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .paused)

        // Returning to foreground while still paused immediately clears Now Playing and unregisters remote commands.
        standardPlayer.setAppInBackgroundForNowPlaying(false)
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .stopped)

        // Playing in foreground with background playback ON and auto-inline PiP OFF immediately pre-publishes .audio Now Playing.
        standardPlayer.setPlaybackIntent(true)
        standardEngine.onPlaybackStateChange?(.playing)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .playing)
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyMediaType] as? UInt,
            MPNowPlayingInfoMediaType.audio.rawValue)

        // Returning from background while still playing (non-PiP) maintains the active session.
        standardPlayer.setAppInBackgroundForNowPlaying(true)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        standardPlayer.setAppInBackgroundForNowPlaying(false)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .playing)

        // Pausing in foreground immediately clears Now Playing and unregisters remote commands without retaining a stale session.
        standardPlayer.pause()
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .stopped)

        // When auto-inline PiP is supported and enabled, foreground stays silent and background publishes on demand.
        if AVPictureInPictureController.isPictureInPictureSupported() {
            standardPlayer.setPlaybackIntent(true)
            standardEngine.onPlaybackStateChange?(.playing)
            XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)

            standardPlayer.setAutomaticPictureInPictureFromInlineAllowed(true)
            standardPlayer.setPictureInPictureEnabled(true)
            XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
            XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
            XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)

            standardPlayer.setAppInBackgroundForNowPlaying(true)
            XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
            XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
            standardPlayer.setAppInBackgroundForNowPlaying(false)
            XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        }

        // Listen mode (audioOnly) pre-publishes .audio Now Playing in foreground and stays active in background.
        let listenEngine = PlayerLifecycleEngineSpy(isPlaying: true)
        let listenPlayer = PlayerStateViewModel(
            videoURL: nil, audioURL: URL(string: "https://example.com/audio.m4a"), title: "听视频内容",
            authorName: "UP主B", referer: "https://www.bilibili.com", playbackContentMode: .audioOnly,
            engine: listenEngine)
        defer { listenPlayer.stop() }
        coordinator.activate(listenPlayer)
        listenPlayer.setPlaybackIntent(true)
        listenEngine.onPlaybackStateChange?(.playing)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String, "听视频内容")
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyMediaType] as? UInt,
            MPNowPlayingInfoMediaType.audio.rawValue)

        listenPlayer.setAppInBackgroundForNowPlaying(true)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String, "听视频内容")

        listenPlayer.restoreVideoSurfaceForAppForegroundIfNeeded()
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        listenPlayer.pause()
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
    }
    @MainActor func testSystemMediaTypeReportsAudioInBackgroundOrDirectHandoff() {
        XCTAssertEqual(
            PlayerSystemMediaPresentationPolicy.mediaType(for: .video, isInBackgroundWithoutPiP: true), .audio)
        XCTAssertEqual(
            PlayerSystemMediaPresentationPolicy.mediaType(for: .video, isInBackgroundWithoutPiP: false), .video)
        XCTAssertEqual(
            PlayerSystemMediaPresentationPolicy.mediaType(
                for: .video, isInBackgroundWithoutPiP: false, usesBackgroundAudioDirectHandoff: true), .audio)
        XCTAssertEqual(
            PlayerSystemMediaPresentationPolicy.mediaType(
                for: .video, isInBackgroundWithoutPiP: false, usesBackgroundAudioDirectHandoff: false), .video)
        XCTAssertEqual(
            PlayerSystemMediaPresentationPolicy.mediaType(for: .audioOnly, isInBackgroundWithoutPiP: false), .audio)
        XCTAssertEqual(
            PlayerSystemMediaPresentationPolicy.mediaType(for: .audioOnly, isInBackgroundWithoutPiP: true), .audio)
    }
    @MainActor func testPrepareForAppResignActiveRefreshesAudioNowPlayingAndHandlesAutoPiP() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        PlayerSystemMediaControls.clear()
        defer {
            coordinator.stopActivePlayback()
            PlayerSystemMediaControls.clear()
        }

        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.mp4"), audioURL: nil, title: "后台视频",
            authorName: "UP主C", referer: "https://www.bilibili.com", durationHint: 120,
            playbackContentMode: .video, engine: engine)
        defer { player.stop() }
        coordinator.activate(player)
        player.setAppInBackgroundForNowPlaying(false)
        player.setPictureInPictureEnabled(false)
        player.setBackgroundPlaybackEnabled(true)
        player.currentTime = 12
        player.setPlaybackIntent(true)
        engine.onPlaybackStateChange?(.playing)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .playing)
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyMediaType] as? UInt,
            MPNowPlayingInfoMediaType.audio.rawValue)
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String, "后台视频")

        // Resign-active refreshes elapsed playback time when transitioning to background and when already in background.
        player.currentTime = 42
        player.prepareForAppResignActiveNowPlaying()
        XCTAssertTrue(player.isAppInBackgroundForNowPlaying)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double,
            42)

        player.currentTime = 55
        player.prepareForAppResignActiveNowPlaying()
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double,
            55)

        // Transient return while still playing (non-PiP) maintains the active session; pausing clears it.
        player.recoverPlaybackAfterTransientInactive()
        XCTAssertFalse(player.isAppInBackgroundForNowPlaying)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        player.pause()
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .stopped)

        // With auto-inline PiP enabled (when supported), foreground stays silent until resign-active and clears on transient return.
        if AVPictureInPictureController.isPictureInPictureSupported() {
            player.setAutomaticPictureInPictureFromInlineAllowed(true)
            player.setPictureInPictureEnabled(true)
            player.setPlaybackIntent(true)
            engine.onPlaybackStateChange?(.playing)
            XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
            XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
            XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)

            player.prepareForAppResignActiveNowPlaying()
            XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
            XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
            XCTAssertEqual(
                MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyMediaType] as? UInt,
                MPNowPlayingInfoMediaType.audio.rawValue)

            player.recoverPlaybackAfterTransientInactive()
            XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
            XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
            XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
            XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .stopped)
        }
    }
    func testAppIdentitySignaturePolicyMatchesAndDetectsExplicitResignMismatch() {
        XCTAssertTrue(
            PlayerAppIdentitySignaturePolicy.isBundleIdentifierMatchingProvisioningAppIdentifier(
                bundleIdentifier: "nsk-1695.v-team.cn",
                provisioningApplicationIdentifier: "G933USCY46.nsk-1695.v-team.cn"))
        XCTAssertTrue(
            PlayerAppIdentitySignaturePolicy.isBundleIdentifierMatchingProvisioningAppIdentifier(
                bundleIdentifier: "com.rayc.cilicili",
                provisioningApplicationIdentifier: "G933USCY46.*"))
        XCTAssertTrue(
            PlayerAppIdentitySignaturePolicy.isBundleIdentifierMatchingProvisioningAppIdentifier(
                bundleIdentifier: "com.rayc.cilicili",
                provisioningApplicationIdentifier: "G933USCY46.com.rayc.*"))
        XCTAssertFalse(
            PlayerAppIdentitySignaturePolicy.isBundleIdentifierMatchingProvisioningAppIdentifier(
                bundleIdentifier: "com.other.app",
                provisioningApplicationIdentifier: "G933USCY46.com.rayc.*"))
        XCTAssertTrue(
            PlayerAppIdentitySignaturePolicy.isBundleIdentifierMatchingProvisioningAppIdentifier(
                bundleIdentifier: "com.rayc.cilicili",
                provisioningApplicationIdentifier: nil))
        XCTAssertFalse(
            PlayerAppIdentitySignaturePolicy.isBundleIdentifierMatchingProvisioningAppIdentifier(
                bundleIdentifier: "nsk-1695.v-team.cn",
                provisioningApplicationIdentifier: "G933USCY46.app.bamboo2779.brussels691"))

        let plistXML = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Entitlements</key>
                <dict>
                    <key>application-identifier</key>
                    <string>G933USCY46.app.bamboo2779.brussels691</string>
                </dict>
            </dict>
            </plist>
            """
        let prefix = Data([0x30, 0x82, 0x01, 0x20, 0x06, 0x09, 0x00, 0xFF])
        let suffix = Data([0xA0, 0x82, 0x00, 0x40, 0xDE, 0xAD, 0xBE, 0xEF])
        let cmsMockData = prefix + Data(plistXML.utf8) + suffix
        XCTAssertEqual(
            PlayerAppIdentitySignaturePolicy.parseProvisioningApplicationIdentifier(from: cmsMockData),
            "G933USCY46.app.bamboo2779.brussels691")

        XCTAssertNil(PlayerAppIdentitySignaturePolicy.parseProvisioningApplicationIdentifier(from: Data()))
        XCTAssertNil(
            PlayerAppIdentitySignaturePolicy.parseProvisioningApplicationIdentifier(
                from: Data("not a provisioning profile".utf8)))
        let emptyAppIDPlist = Data(
            "<plist version=\"1.0\"><dict><key>Entitlements</key><dict><key>application-identifier</key><string>   </string></dict></dict></plist>"
                .utf8)
        XCTAssertNil(
            PlayerAppIdentitySignaturePolicy.parseProvisioningApplicationIdentifier(from: emptyAppIDPlist))
        let missingEntitlementsPlist = Data(
            "<plist version=\"1.0\"><dict><key>TeamName</key><string>Example</string></dict></plist>".utf8)
        XCTAssertNil(
            PlayerAppIdentitySignaturePolicy.parseProvisioningApplicationIdentifier(from: missingEntitlementsPlist))
    }
    @MainActor func testMismatchedResignSignatureDefersNowPlayingUntilBackgroundAndClearsOnForeground() {
        XCTAssertFalse(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: true,
                isAppInBackground: false, allowsAutoInlinePictureInPicture: false, isPictureInPictureActive: false,
                allowsForegroundPrepublication: false))
        XCTAssertTrue(
            PlayerNowPlayingPublicationPolicy.shouldPublish(
                isActive: true, wantsAutoplay: true, isPlaying: true, isTerminated: false, hasPlaybackFailure: false,
                playbackContentMode: .video, isLiveStream: false, backgroundPlaybackEnabled: true,
                isAppInBackground: true, allowsAutoInlinePictureInPicture: false, isPictureInPictureActive: false,
                allowsForegroundPrepublication: false))

        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        PlayerSystemMediaControls.clear()
        defer {
            coordinator.stopActivePlayback()
            PlayerSystemMediaControls.clear()
        }

        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.mp4"), audioURL: nil, title: "重签视频",
            authorName: "UP主D", referer: "https://www.bilibili.com", durationHint: 120,
            playbackContentMode: .video, engine: engine)
        defer { player.stop() }
        player.allowsForegroundNowPlayingPrepublication = false
        coordinator.activate(player)
        player.setAppInBackgroundForNowPlaying(false)
        player.setPictureInPictureEnabled(false)
        player.setBackgroundPlaybackEnabled(true)
        player.setPlaybackIntent(true)
        engine.onPlaybackStateChange?(.playing)

        // Foreground must stay completely silent under mismatched explicit resign signature.
        XCTAssertFalse(player.usesBackgroundAudioDirectHandoffForNowPlaying)
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)

        // Resigning active immediately publishes .audio Now Playing and registers remote commands.
        player.prepareForAppResignActiveNowPlaying()
        XCTAssertTrue(player.isAppInBackgroundForNowPlaying)
        XCTAssertTrue(player.usesBackgroundAudioDirectHandoffForNowPlaying)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .playing)
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyMediaType] as? UInt,
            MPNowPlayingInfoMediaType.audio.rawValue)

        // Returning to foreground via recoverPlaybackAfterTransientInactive immediately clears Now Playing & commands.
        player.recoverPlaybackAfterTransientInactive()
        XCTAssertFalse(player.isAppInBackgroundForNowPlaying)
        XCTAssertFalse(player.usesBackgroundAudioDirectHandoffForNowPlaying)
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .stopped)

        // Direct background/foreground toggle follows the same defer-and-clear contract.
        player.setAppInBackgroundForNowPlaying(true)
        XCTAssertTrue(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertTrue(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertEqual(
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyMediaType] as? UInt,
            MPNowPlayingInfoMediaType.audio.rawValue)

        player.setAppInBackgroundForNowPlaying(false)
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
        XCTAssertEqual(MPNowPlayingInfoCenter.default().playbackState, .stopped)
    }
    @MainActor func testPrepareForAppResignActiveStaysSilentWhenDisabledPausedOrFullscreen() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        PlayerSystemMediaControls.clear()
        defer {
            coordinator.stopActivePlayback()
            PlayerSystemMediaControls.clear()
        }

        // Disabled background playback stays silent.
        let disabledEngine = PlayerLifecycleEngineSpy(isPlaying: true)
        let disabledPlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.mp4"), audioURL: nil, title: "未开后台",
            referer: "https://www.bilibili.com", playbackContentMode: .video, engine: disabledEngine)
        defer { disabledPlayer.stop() }
        coordinator.activate(disabledPlayer)
        disabledPlayer.setAppInBackgroundForNowPlaying(false)
        disabledPlayer.setBackgroundPlaybackEnabled(false)
        disabledPlayer.setPlaybackIntent(true)
        disabledEngine.onPlaybackStateChange?(.playing)
        disabledPlayer.prepareForAppResignActiveNowPlaying()
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)

        // Paused playback stays silent even when background playback is enabled.
        let pausedEngine = PlayerLifecycleEngineSpy(isPlaying: false)
        let pausedPlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.mp4"), audioURL: nil, title: "暂停中",
            referer: "https://www.bilibili.com", playbackContentMode: .video, engine: pausedEngine)
        defer { pausedPlayer.stop() }
        coordinator.activate(pausedPlayer)
        pausedPlayer.setAppInBackgroundForNowPlaying(false)
        pausedPlayer.setBackgroundPlaybackEnabled(true)
        pausedPlayer.setPlaybackIntent(false)
        pausedEngine.onPlaybackStateChange?(.paused)
        pausedPlayer.prepareForAppResignActiveNowPlaying()
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)

        // Native fullscreen presentation skips prepareForAppResignActiveNowPlaying (does not enter background or publish).
        let fullscreenEngine = PlayerLifecycleEngineSpy(isPlaying: true)
        let fullscreenPlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.mp4"), audioURL: nil, title: "全屏中",
            referer: "https://www.bilibili.com", playbackContentMode: .video, engine: fullscreenEngine)
        defer { fullscreenPlayer.stop() }
        coordinator.activate(fullscreenPlayer)
        fullscreenPlayer.setAppInBackgroundForNowPlaying(false)
        fullscreenPlayer.setBackgroundPlaybackEnabled(true)
        fullscreenPlayer.setPlaybackIntent(true)
        fullscreenEngine.onPlaybackStateChange?(.playing)
        fullscreenPlayer.isNativeFullScreenPresented = true
        PlayerSystemMediaControls.clear()
        fullscreenPlayer.prepareForAppResignActiveNowPlaying()
        XCTAssertFalse(fullscreenPlayer.isAppInBackgroundForNowPlaying)
        XCTAssertFalse(PlayerSystemMediaControls.hasActiveNowPlayingSession)
        XCTAssertFalse(PlayerSystemMediaControls.hasRegisteredRemoteCommands)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
    }
    @MainActor func testBackgroundEnabledVideoRespondsToAudioSessionInterruptionAndReset() async {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        PlayerSystemMediaControls.clear()
        defer {
            coordinator.stopActivePlayback()
            PlayerSystemMediaControls.clear()
        }

        // Video without background playback ignores AVAudioSession interruptions.
        let disabledEngine = PlayerLifecycleEngineSpy(isPlaying: true)
        let disabledPlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.mp4"), audioURL: nil, title: "普通前台视频",
            referer: "https://www.bilibili.com", playbackContentMode: .video, engine: disabledEngine)
        defer { disabledPlayer.stop() }
        coordinator.activate(disabledPlayer)
        disabledPlayer.setBackgroundPlaybackEnabled(false)
        disabledPlayer.setPlaybackIntent(true)
        disabledEngine.onPlaybackStateChange?(.playing)
        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        try? await Task.sleep(nanoseconds: 50_000_000)
        await Task.yield()
        XCTAssertEqual(disabledEngine.pauseCallCount, 0)

        // Active video with background playback pauses on interruption began and resumes on shouldResume ended.
        let bgEngine = PlayerLifecycleEngineSpy(isPlaying: false)
        let bgPlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.mp4"), audioURL: nil, title: "后台视频中断恢复",
            referer: "https://www.bilibili.com", playbackContentMode: .video, engine: bgEngine)
        let bgSurface = VideoSurfaceContainerView()
        bgPlayer.attachSurface(bgSurface, prefersNativePlaybackControls: false)
        defer { bgPlayer.stop() }
        bgPlayer.setBackgroundPlaybackEnabled(true)
        bgPlayer.play()
        XCTAssertTrue(bgPlayer.wantsAutoplay)
        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        try? await Task.sleep(nanoseconds: 50_000_000)
        await Task.yield()
        XCTAssertGreaterThanOrEqual(bgEngine.pauseCallCount, 1)
        XCTAssertFalse(bgPlayer.wantsAutoplay)

        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue,
            ])
        try? await Task.sleep(nanoseconds: 50_000_000)
        await Task.yield()
        XCTAssertTrue(bgPlayer.wantsAutoplay)
        XCTAssertGreaterThanOrEqual(bgEngine.playCallCount, 1)

        // mediaServicesWereResetNotification also re-prepares active background-enabled video playback.
        let preparesBeforeReset = bgEngine.prepareCallCount
        NotificationCenter.default.post(
            name: AVAudioSession.mediaServicesWereResetNotification, object: AVAudioSession.sharedInstance())
        try? await Task.sleep(nanoseconds: 100_000_000)
        await Task.yield()
        XCTAssertEqual(bgEngine.prepareCallCount, preparesBeforeReset + 1)
        XCTAssertTrue(bgPlayer.wantsAutoplay)
    }
    @MainActor func testNowPlayingMetadataUsesVideoAuthorWhenAvailable() {
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "播放标题", authorName: "  投稿作者  ", referer: "https://www.bilibili.com")
        defer { player.stop() }
        XCTAssertEqual(player.nowPlayingArtist, "投稿作者")
    }
    @MainActor func testPlayerSettingsRestoresLegacyAV1CodecPreferenceOnlyWhenSupported() {
        let defaults = makeUserDefaults()
        defaults.set("forceAV1", forKey: VideoCodecPreference.storageKey)
        let settings = PlayerSettings(userDefaults: defaults)
        settings.reload()
        let expectedPreference: VideoCodecPreference = PlaybackCodecPolicy.canDecodeAV1 ? .preferAV1 : .auto
        XCTAssertEqual(settings.videoCodecPreference, expectedPreference)
        XCTAssertEqual(defaults.string(forKey: VideoCodecPreference.storageKey), expectedPreference.rawValue)
    }
    @MainActor func testLibraryStorePersistsCodecEnablementAndOrder() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        let preference = VideoCodecPreference(codecOrder: [.h264, .hevc])
        store.setVideoCodecPreference(preference)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).videoCodecPreference, preference)
        XCTAssertEqual(defaults.string(forKey: VideoCodecPreference.storageKey), "h264,hevc")
    }
    @MainActor func testPlayerSettingsPersistsForceHardwareDecode() {
        let defaults = makeUserDefaults()
        let settings = PlayerSettings(userDefaults: defaults)
        settings.setForceHardwareDecodeEnabled(true)
        XCTAssertTrue(settings.forceHardwareDecodeEnabled)
        XCTAssertTrue(PlaybackHardwareDecodePolicy.stored(in: defaults))
    }
    @MainActor func testLibraryStorePersistsVideoCoverDurationBadgeVisibility() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.showsVideoCoverDurationBadges)
        store.setShowsVideoCoverDurationBadges(true)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).showsVideoCoverDurationBadges)
    }
    @MainActor func testVideoCoverStatsDefaultOffAndPersistIndependentlyOfDuration() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(RootRuntimeSettingsSnapshot(libraryStore: store).showsVideoCoverStats)
        store.setShowsVideoCoverStats(true)
        let restored = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(RootRuntimeSettingsSnapshot(libraryStore: restored).showsVideoCoverStats)
        XCTAssertFalse(restored.showsVideoCoverDurationBadges)
        restored.setShowsVideoCoverStats(false)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).showsVideoCoverStats)
    }
    @MainActor func testLibraryStoreDefaultsVideoDetailAutoplayOnAndPersistsSelection() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(store.videoDetailAutoplayEnabled)
        store.setVideoDetailAutoplayEnabled(false)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).videoDetailAutoplayEnabled)
    }
    @MainActor func testLibraryStoreRetiresFormerListenExperimentFlags() {
        let defaults = makeUserDefaults()
        let retiredKeys = [
            "cc.bili.playback.videoListenModeExperimentEnabled.v1",
            "cc.bili.playback.officialListenerPlaylistExperimentEnabled.v1",
        ]
        for key in retiredKeys { defaults.set(false, forKey: key) }
        _ = LibraryStore(userDefaults: defaults)
        for key in retiredKeys { XCTAssertNil(defaults.object(forKey: key)) }
    }
    @MainActor func testPlayerStreamSourceResumeTimePreservesPlaybackConfiguration() {
        let source = PlayerStreamSource(
            metricsID: "audio-only-test", videoURL: nil, audioURL: URL(string: "https://example.com/audio.m4s"),
            videoStream: nil, audioStream: nil, alternateVideoRenditions: [], referer: "https://www.bilibili.com",
            httpHeaders: [:], title: "Test", durationHint: 100, isLiveStream: false, isLiveHLS: false,
            liveHLSFormat: nil, resumeTime: 0, dynamicRange: .sdr, cdnPreference: .automatic,
            playbackContentMode: .audioOnly)
        let resumed = source.withResumeTime(42)
        XCTAssertEqual(resumed.resumeTime, 42)
        XCTAssertEqual(resumed.playbackContentMode, .audioOnly)
    }
    @MainActor func testLibraryStoreRetiresPromotedVideoAndLiveExperimentPreferences() {
        let defaults = makeUserDefaults()
        let videoSurfaceKey = "cc.bili.videoDetail.directUIKitSurfaceExperimentEnabled.v1"
        let liveLayoutKey = "cc.bili.live.simpleLiveRoomLayoutExperimentEnabled.v1"
        defaults.set(false, forKey: videoSurfaceKey)
        defaults.set(false, forKey: liveLayoutKey)
        _ = LibraryStore(userDefaults: defaults)
        XCTAssertNil(defaults.object(forKey: videoSurfaceKey))
        XCTAssertNil(defaults.object(forKey: liveLayoutKey))
    }
    @MainActor func testExplicitPlaybackPromptsDoNotReturnAfterPause() {
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Test", referer: "https://www.bilibili.com")
        defer { player.stop() }
        player.setInitialManualPlaybackPrompt(true)
        player.setRelatedVideoReturnPlaybackPrompt(true)
        XCTAssertTrue(player.isAwaitingInitialManualPlayback)
        XCTAssertTrue(player.isAwaitingRelatedVideoReturnPlayback)
        player.play()
        player.pause()
        XCTAssertFalse(player.isAwaitingInitialManualPlayback)
        XCTAssertFalse(player.isAwaitingRelatedVideoReturnPlayback)
    }
    @MainActor func testPlayerSurfaceSnapshotIncludesDurationAndExplicitPlaybackPrompt() {
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Test", referer: "https://www.bilibili.com")
        defer { player.stop() }
        player.duration = 88
        player.setInitialManualPlaybackPrompt(true)
        let snapshot = PlayerSurfaceSnapshot(viewModel: player)
        XCTAssertEqual(snapshot.duration, 88)
        XCTAssertTrue(snapshot.showsExplicitPlaybackStartControl)
    }
    @MainActor func testPlayerSurfaceStateRebindStopsOldPlayerUpdatesAndTracksNewPlayer() async {
        let playerA = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Player A", referer: "https://www.bilibili.com")
        let playerB = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Player B", referer: "https://www.bilibili.com")
        defer {
            playerA.stop()
            playerB.stop()
        }
        playerA.duration = 10
        playerB.duration = 20
        let surfaceState = PlayerSurfaceStateModel(viewModel: playerA)
        surfaceState.bind(viewModel: playerA)
        XCTAssertEqual(surfaceState.duration, 10)
        surfaceState.bind(viewModel: playerB)
        XCTAssertEqual(surfaceState.duration, 20)
        playerA.duration = 30
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(surfaceState.duration, 20)
        playerB.duration = 40
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(surfaceState.duration, 40)
    }
    @MainActor func testVideoDetailRuntimeSettingsSnapshotTracksPlayerOverlayInputs() async {
        let defaults = makeUserDefaults()
        let libraryStore = LibraryStore(userDefaults: defaults)
        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        runtimeSettings.bind(libraryStore)
        libraryStore.setPictureInPictureEnabled(true)
        libraryStore.setDefaultPlaybackRate(1.5)
        XCTAssertTrue(libraryStore.setAppTintColorHex("#123456"))
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(runtimeSettings.pictureInPictureEnabled)
        XCTAssertEqual(runtimeSettings.defaultPlaybackRate, 1.5)
        XCTAssertEqual(runtimeSettings.snapshot.appTintColorHex, "#123456")
    }
    @MainActor func testVideoDetailDefaultExpandDescriptionDefaultsOffPersistsAndUpdatesSnapshot() async {
        let defaults = makeUserDefaults()
        let libraryStore = LibraryStore(userDefaults: defaults)
        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        runtimeSettings.bind(libraryStore)
        XCTAssertFalse(LibraryStore.defaultVideoDetailDefaultExpandDescriptionEnabled)
        XCTAssertFalse(libraryStore.videoDetailDefaultExpandDescriptionEnabled)
        XCTAssertFalse(runtimeSettings.defaultExpandDescriptionEnabled)
        libraryStore.setVideoDetailDefaultExpandDescriptionEnabled(true)
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertTrue(libraryStore.videoDetailDefaultExpandDescriptionEnabled)
        XCTAssertTrue(runtimeSettings.defaultExpandDescriptionEnabled)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).videoDetailDefaultExpandDescriptionEnabled)
        libraryStore.setVideoDetailDefaultExpandDescriptionEnabled(false)
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertFalse(runtimeSettings.defaultExpandDescriptionEnabled)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).videoDetailDefaultExpandDescriptionEnabled)
    }
    @MainActor func testSponsorBlockEnabledDefaultsOnAndPersists() {
        let defaults = makeUserDefaults()
        let libraryStore = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(LibraryStore.defaultSponsorBlockEnabled)
        XCTAssertTrue(libraryStore.sponsorBlockEnabled)
        libraryStore.setSponsorBlockEnabled(false)
        XCTAssertFalse(libraryStore.sponsorBlockEnabled)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).sponsorBlockEnabled)
        libraryStore.setSponsorBlockEnabled(true)
        XCTAssertTrue(libraryStore.sponsorBlockEnabled)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).sponsorBlockEnabled)
    }
    @MainActor func testLibraryStoreDefaultsAppIconStyleToClassicRefinedAndPersistsSelection() throws {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(AppIconStyle.allCases, [.classicRefined, .playGlass, .kawaii, .legacy])
        XCTAssertEqual(AppIconStyle.defaultStyle, .classicRefined)
        XCTAssertEqual(store.appIconStyle, .classicRefined)

        for style in [AppIconStyle.playGlass, .kawaii, .legacy, .classicRefined] {
            store.setAppIconStyle(style)
            XCTAssertEqual(LibraryStore(userDefaults: defaults).appIconStyle, style)
        }

        store.setAppIconStyle(.playGlass)
        let archive = SettingsBackupService.exportArchive(from: defaults)
        let restoredDefaults = makeUserDefaults()
        try SettingsBackupService.importArchive(archive, into: restoredDefaults)
        XCTAssertEqual(LibraryStore(userDefaults: restoredDefaults).appIconStyle, .playGlass)
    }
    @MainActor func testLibraryStoreHandlesLegacyAppIconPreferenceAndReconcilesRemovedAlternateIcons() {
        for legacyValue in ["light", "dark", "system", "unexpected"] {
            let defaults = makeUserDefaults()
            defaults.set(legacyValue, forKey: "cc.bili.appearance.appIconPreference.v1")
            let store = LibraryStore(userDefaults: defaults)
            XCTAssertEqual(store.appIconStyle, .classicRefined)
            XCTAssertEqual(defaults.string(forKey: "cc.bili.appearance.appIconPreference.v1"), "system")
        }

        let aliasDefaults = makeUserDefaults()
        aliasDefaults.set("kawaiiTV", forKey: "cc.bili.appearance.appIconStyle.v1")
        XCTAssertEqual(LibraryStore(userDefaults: aliasDefaults).appIconStyle, .kawaii)
        aliasDefaults.set("legacyClassic", forKey: "cc.bili.appearance.appIconStyle.v1")
        XCTAssertEqual(LibraryStore(userDefaults: aliasDefaults).appIconStyle, .legacy)

        XCTAssertEqual(AppIconController.reconciledStyle(forRemovedAlternateIconName: "AppIconClassic"), .classicRefined)
        XCTAssertEqual(AppIconController.reconciledStyle(forRemovedAlternateIconName: "AppIconLight"), .classicRefined)
        XCTAssertEqual(AppIconController.reconciledStyle(forRemovedAlternateIconName: "AppIconDark"), .classicRefined)
        XCTAssertNil(AppIconController.reconciledStyle(forRemovedAlternateIconName: "AppIconPlay"))

        XCTAssertTrue(
            AppIconController.shouldUpdateAlternateIcon(
                currentAlternateIconName: "AppIconClassic",
                targetStyle: .classicRefined
            )
        )
        XCTAssertTrue(
            AppIconController.shouldUpdateAlternateIcon(
                currentAlternateIconName: "AppIconLight",
                targetStyle: .classicRefined
            )
        )
        XCTAssertTrue(
            AppIconController.shouldUpdateAlternateIcon(
                currentAlternateIconName: "AppIconDark",
                targetStyle: .classicRefined
            )
        )
        XCTAssertTrue(
            AppIconController.shouldUpdateAlternateIcon(
                currentAlternateIconName: nil,
                targetStyle: .playGlass
            )
        )
        XCTAssertFalse(
            AppIconController.shouldUpdateAlternateIcon(
                currentAlternateIconName: nil,
                targetStyle: .classicRefined
            )
        )
        XCTAssertFalse(
            AppIconController.shouldUpdateAlternateIcon(
                currentAlternateIconName: "AppIconPlay",
                targetStyle: .playGlass
            )
        )
    }
    @MainActor func testAppIconStylesMapAllAlternateIconsPreviewAssetsAndBundleDeclarations() {
        XCTAssertNil(AppIconStyle.classicRefined.alternateIconName)
        XCTAssertEqual(AppIconStyle.playGlass.alternateIconName, "AppIconPlay")
        XCTAssertEqual(AppIconStyle.kawaii.alternateIconName, "AppIconKawaii")
        XCTAssertEqual(AppIconStyle.legacy.alternateIconName, "AppIconLegacy")
        XCTAssertEqual(
            AppIconStyle.declaredAlternateIconNames,
            ["AppIconPlay", "AppIconKawaii", "AppIconLegacy"]
        )

        for style in AppIconStyle.allCases {
            XCTAssertNotNil(
                UIImage(named: style.previewAssetName(isDark: false), in: .main, compatibleWith: nil),
                "Missing light preview asset for \(style.rawValue)"
            )
            XCTAssertNotNil(
                UIImage(named: style.previewAssetName(isDark: true), in: .main, compatibleWith: nil),
                "Missing dark preview asset for \(style.rawValue)"
            )
        }

        let bundleIcons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let declaredAlternates = bundleIcons?["CFBundleAlternateIcons"] as? [String: Any]
        XCTAssertNotNil(declaredAlternates, "Expected CFBundleAlternateIcons in compiled Info.plist")
        XCTAssertEqual(
            Set(declaredAlternates?.keys ?? [:].keys),
            Set(["AppIconPlay", "AppIconKawaii", "AppIconLegacy"])
        )
    }
    @MainActor func testLibraryStoreDefaultsThemeTintToBilibiliPink() {
        let store = LibraryStore(userDefaults: makeUserDefaults())
        XCTAssertEqual(store.appTintColorHex, "#FB7299")
        XCTAssertEqual(LibraryStore.defaultAppTintColorHex, "#FB7299")
    }
    @MainActor func testLibraryStoreMigratesPreviousDefaultThemeTint() {
        let defaults = makeUserDefaults()
        defaults.set("#EE719E", forKey: "cc.bili.appearance.tintColorHex.v1")
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.appTintColorHex, "#FB7299")
        XCTAssertEqual(defaults.string(forKey: "cc.bili.appearance.tintColorHex.v1"), "#FB7299")
    }
    @MainActor func testLibraryStoreDefaultsFontSizeToSystemAndPersistsManualSelection() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(store.followsSystemFontSize)
        XCTAssertEqual(store.manualFontSize, .standard)
        store.setFollowsSystemFontSize(false)
        store.setManualFontSize(.extraLarge)
        let restoredStore = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(restoredStore.followsSystemFontSize)
        XCTAssertEqual(restoredStore.manualFontSize, .extraLarge)
        XCTAssertEqual(restoredStore.manualFontSize.contentSizeCategory, .extraExtraLarge)
    }
    @MainActor func testAppTypographyUsesSemanticVideoTitleRoles() {
        let regular = AppTypography.Role.feedVideoTitle.uiFont(contentSizeCategory: .large)
        let compact = AppTypography.Role.compactVideoTitle.uiFont(contentSizeCategory: .large)
        let accessibility = AppTypography.Role.feedVideoTitle.uiFont(contentSizeCategory: .accessibilityExtraLarge)
        XCTAssertEqual(regular.pointSize, UIFont.preferredFont(forTextStyle: .headline).pointSize, accuracy: 0.001)
        XCTAssertEqual(compact.pointSize, UIFont.preferredFont(forTextStyle: .subheadline).pointSize, accuracy: 0.001)
        XCTAssertGreaterThan(accessibility.pointSize, regular.pointSize)
    }
    @MainActor func testNativeTypographyMapsRolesToSystemStylesAndConservativeWeights() {
        XCTAssertEqual(
            AppTypography.Role.videoDetailTitle.nativeUITextStyle.rawValue, UIFont.TextStyle.headline.rawValue)
        XCTAssertEqual(AppTypography.Role.feedVideoTitle.nativeUITextStyle.rawValue, UIFont.TextStyle.headline.rawValue)
        XCTAssertEqual(AppTypography.Role.dynamicBody.nativeUITextStyle.rawValue, UIFont.TextStyle.body.rawValue)
        XCTAssertEqual(AppTypography.Role.videoDetailTitle.nativeWeight, .semibold)
        XCTAssertEqual(AppTypography.Role.videoDetailMetaAuthor.nativeWeight, .semibold)
        XCTAssertEqual(AppTypography.Role.videoDetailMetaAuthor.pointSize, 13)
        XCTAssertEqual(AppTypography.Role.videoDetailBody.pointSize, 14)
        XCTAssertEqual(AppTypography.Role.videoDetailEntryValue.pointSize, 14)
        XCTAssertEqual(AppTypography.Role.videoDetailEntryValue.nativeWeight, .medium)
        XCTAssertEqual(AppTypography.Role.relatedVideoTitle.pointSize, 14)
        XCTAssertEqual(AppTypography.Role.relatedVideoTitle.nativeWeight, .medium)
        XCTAssertNil(AppTypography.Role.feedVideoTitle.nativeWeight)
        XCTAssertNil(AppTypography.Role.author.nativeWeight)
        XCTAssertEqual(AppTypography.Role.commentAuthor.nativeWeight, .semibold)
        XCTAssertEqual(AppTypography.Role.diagnostic.nativeUITextStyle.rawValue, UIFont.TextStyle.caption1.rawValue)
        XCTAssertEqual(AppTypography.Role.diagnostic.design, .monospaced)
        let bodyLarge = AppTypography.Role.videoDetailBody.uiFont(contentSizeCategory: .large)
        let bodyA11y = AppTypography.Role.videoDetailBody.uiFont(contentSizeCategory: .accessibilityMedium)
        XCTAssertEqual(bodyLarge.pointSize, 14, accuracy: 0.001)
        XCTAssertGreaterThan(bodyA11y.pointSize, bodyLarge.pointSize)
        let entryLarge = AppTypography.Role.videoDetailEntryValue.uiFont(contentSizeCategory: .large)
        let relatedLarge = AppTypography.Role.relatedVideoTitle.uiFont(contentSizeCategory: .large)
        XCTAssertEqual(entryLarge.pointSize, 14, accuracy: 0.001)
        XCTAssertEqual(relatedLarge.pointSize, 14, accuracy: 0.001)
        XCTAssertEqual(AppTypography.Role.homeCardTitle.pointSize, 14)
        XCTAssertEqual(AppTypography.Role.homeCardTitle.nativeWeight, .semibold)
        XCTAssertEqual(AppTypography.Role.homeSingleTitle.pointSize, 16)
        XCTAssertEqual(AppTypography.Role.homeSingleTitle.nativeWeight, .semibold)
        XCTAssertEqual(AppTypography.Role.homeCardAuthor.pointSize, 13)
        XCTAssertEqual(AppTypography.Role.homeCardAuthor.nativeWeight, .medium)
        XCTAssertEqual(AppTypography.Role.homeCardMeta.pointSize, 12)
        XCTAssertNil(AppTypography.Role.homeCardMeta.nativeWeight)
        let homeCardLarge = AppTypography.Role.homeCardTitle.uiFont(contentSizeCategory: .large)
        let homeCardA11y = AppTypography.Role.homeCardTitle.uiFont(contentSizeCategory: .accessibilityMedium)
        XCTAssertEqual(homeCardLarge.pointSize, 14, accuracy: 0.001)
        XCTAssertGreaterThan(homeCardA11y.pointSize, homeCardLarge.pointSize)
        XCTAssertEqual(
            AppTypography.Role.homeCardAuthor.uiFont(contentSizeCategory: .large).pointSize, 13, accuracy: 0.001)
    }
    @MainActor func testNativeTypographyUsesPreferredUIKitFontAndResetsRichTextLineSpacing() {
        let preferred = UIFont.preferredFont(forTextStyle: .body)
        let nativeBody = AppTypography.Role.dynamicBody.uiFont(contentSizeCategory: .large)
        XCTAssertEqual(nativeBody.pointSize, preferred.pointSize, accuracy: 0.001)
        let input = DynamicAttributedTextInput.dynamicFeedBody(
            segments: [.text("正文 [doge]")], emoteSize: 20, maxLines: nil)
        let resolved = input.resolvingTypography(contentSizeCategory: .accessibilityExtraExtraLarge)
        XCTAssertGreaterThan(resolved.emoteSize, input.emoteSize)
        let rendered = resolved.render().attributedString
        let paragraphStyle = rendered.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(paragraphStyle?.lineSpacing ?? -1, 0, accuracy: 0.001)
    }
    @MainActor func testRetiredTypographyKeyDoesNotChangeFormalDynamicBodyTypography() {
        let defaults = makeUserDefaults()
        defaults.set(true, forKey: "cc.bili.display.unifiedAppTypographyExperimentEnabled.v1")
        _ = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(
            AppTypography.Role.dynamicBody.uiFont(contentSizeCategory: .large).pointSize,
            UIFont.preferredFont(forTextStyle: .body).pointSize, accuracy: 0.001)
    }
    @MainActor func testLibraryStoreRemovesRetiredExperimentPreferences() {
        let defaults = makeUserDefaults()
        let retiredKeys = [
            "cc.bili.playback.bilibiliResourceLoaderManifestExperimentEnabled.v1",
            "cc.bili.display.rootNavigationContainerExperimentEnabled.v1",
            "cc.bili.display.rootTabBarTransitionCoordinationExperimentEnabled.v1",
            "cc.bili.display.officialDestinationTabBarVisibilityExperimentEnabled.v1",
            "cc.bili.display.singleOwnerTabBarExperimentEnabled.v1",
            "cc.bili.videoDetail.systemBottomBarExperimentEnabled.v1",
            "cc.bili.display.softPrimaryPageTopEdgeEffectExperimentEnabled.v1",
            "cc.bili.display.scrollEdgeEffectPreference.v1", "cc.bili.videoDetail.segmentedPickerExperimentEnabled.v1",
            "cc.bili.videoDetail.segmentedPickerSelectionFill.v1",
            "cc.bili.experimental.videoDetailToolbarSegmentedPicker.v1",
            "cc.bili.home.navigationModeSwitcherExperimentEnabled.v1",
            "cc.bili.home.navigationToolbarScrollVisibilityExperimentEnabled.v1",
            "cc.bili.home.navigationChromeDelayedReturnExperimentEnabled.v1",
            "cc.bili.home.navigationChromeUnifiedScrollVisibilityExperimentEnabled.v1",
            "cc.bili.home.navigationModeTitleTransitionExperimentEnabled.v1",
            "cc.bili.playback.startupRequestSchedulingExperimentEnabled.v1",
            "cc.bili.live.videoDetailLayoutExperimentEnabled.v1", "cc.bili.live.piliPodLayoutExperimentEnabled.v1",
            "cc.bili.live.parallelStartupExperimentEnabled.v1", "cc.bili.live.adaptiveCDNStartupExperimentEnabled.v1",
            "cc.bili.live.slowStartupRouteSwitchExperimentEnabled.v1", "cc.bili.live.hlsFastStartExperimentEnabled.v1",
            "cc.bili.live.danmakuRenderBatchingExperimentEnabled.v1",
            "cc.bili.live.rotationSurfaceAlignmentExperimentEnabled.v1",
            "cc.bili.display.mineSingleStackNavigationExperimentEnabled.v1",
            "cc.bili.display.fixedVideoTitleTypographyExperimentEnabled.v1",
            "cc.bili.display.unifiedAppTypographyExperimentEnabled.v1",
            "cc.bili.display.nativeTypographyRefinementExperimentEnabled.v1",
            "cc.bili.experimental.dynamicDetailBottomInteractionBarExperimentEnabled.v1",
            "cc.bili.experimental.dynamicDetailComposer.v1", "cc.bili.display.richCommentComposerExperimentEnabled.v1",
            "cc.bili.experimental.dynamicDetailTelegramInputStyle.v1",
            "cc.bili.display.highQualityImageViewerExperimentEnabled.v1",
            "cc.bili.account.messageCenterExperimentEnabled.v1",
            "cc.bili.display.telegramTopEdgeBlurExperimentEnabled.v1",
            "cc.bili.display.uploaderProfileGlassSheetExperimentEnabled.v1",
            "cc.bili.display.uploaderProfileGlassSheetExperimentEnabled.v2",
            "cc.bili.videoDetail.moreControlsSwiftUISheetExperimentEnabled.v1",
            "cc.bili.playback.nativePlayerProgressSliderExperimentEnabled.v1",
            "cc.bili.playback.iosNativePlaybackControlsExperimentEnabled.v1",
            NativePlaybackControlsExperiment.storageKey, NativePlaybackControlsExperiment.primaryDefaultMigrationKey,
            NativePlaybackControlsExperiment.overlayModeStorageKey,
            NativePlaybackControlsExperiment.customOverlayDefaultMigrationKey,
            NativePlaybackControlsExperiment.speedsStorageKey,
            NativePlaybackControlsExperiment.showsPlaybackControlsStorageKey,
            NativePlaybackControlsExperiment.allowsPictureInPicturePlaybackStorageKey,
            "cc.bili.playback.metalDanmakuRendererExperimentEnabled.v1",
            "cc.bili.playback.danmakuSynchronizedLayerRenderer.v1",
            "cc.bili.display.unifiedVideoCoverBorderExperimentEnabled.v1",
            "cc.bili.display.thumbnailLongPressPreviewExperimentEnabled.v1",
            "cc.bili.display.fastScrollImageLoadSuppressionExperimentEnabled.v1",
            "cc.bili.display.remoteImageCDNFailoverExperimentEnabled.v1",
            "cc.bili.home.nativePullRefreshIndicatorExperimentEnabled.v1",
            "cc.bili.videoDetail.rotationOptimizationExperimentEnabled.v1",
            "cc.bili.playback.diagnosticsBackgroundProcessingExperimentEnabled.v1",
            "cc.bili.playback.avPlayerStartupPathOptimizationExperimentEnabled.v1",
            "cc.bili.playback.piliPlusStylePlayURLSelectionExperimentEnabled.v1",
            "cc.bili.resourceLoading.experimentEnabled.v1",
            "cc.bili.resourceLoading.firstScreenPriorityExperimentEnabled.v1",
            "cc.bili.resourceLoading.visibleImagePriorityExperimentEnabled.v1",
            "cc.bili.resourceLoading.readRequestCoalescingExperimentEnabled.v1",
            "cc.bili.resourceLoading.dynamicDiskSnapshotExperimentEnabled.v1",
            "cc.bili.playback.immediatePlayerCreationExperimentEnabled.v1",
            "cc.bili.videoDetail.transitionStabilityExperimentEnabled.v1",
            "cc.bili.videoDetail.backgroundRenderFreezeExperimentEnabled.v1",
            "cc.bili.videoDetail.deferredSecondaryContentExperimentEnabled.v1",
            "cc.bili.videoDetail.fastNavigationExperimentEnabled.v1",
            "cc.bili.videoDetail.shortNavigationTransitionExperimentEnabled.v1",
            "cc.bili.dynamic.commentReadingExperimentEnabled.v1", "cc.bili.dynamic.commentSortPreference.v1",
            "cc.bili.home.navigationBarScrollVisibilityExperimentEnabled.v2",
            "cc.bili.home.navigationTitleHideDistanceExperimentEnabled.v1",
            "cc.bili.home.navigationTitleHideDistance.v1", "cc.bili.search.tabExpansionExperimentEnabled.v1",
            "cc.bili.playback.relatedEarlyPlayURLPrefetchExperimentEnabled.v1",
            "cc.bili.playback.relatedStartupPackageWarmupExperimentEnabled.v1",
            "cc.bili.pullRefresh.unifiedDetailStyleExperimentEnabled.v1",
            "cc.bili.resourceLoading.resumePacketWarmupExperimentEnabled.v1",
            "cc.bili.playback.playableFallbackDeadlineExperimentEnabled.v1",
        ]
        for key in retiredKeys { defaults.set(true, forKey: key) }
        _ = LibraryStore(userDefaults: defaults)
        for key in retiredKeys { XCTAssertNil(defaults.object(forKey: key)) }
    }
    @MainActor func testRemovedSponsoredBadgePreferenceIsCleared() {
        for value in [false, true] {
            let defaults = makeUserDefaults()
            let key = "cc.bili.experimental.videoDetailSponsoredBadge.v1"
            defaults.set(value, forKey: key)
            _ = LibraryStore(userDefaults: defaults)
            XCTAssertNil(defaults.object(forKey: key))
        }
    }
    @MainActor func testLibraryStoreDefaultsImageDiagnosticsOffAndPersistsToggle() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(store.remoteImageDiagnosticsEnabled)
        XCTAssertFalse(RemoteImageDiagnosticsSettings.isEnabled(in: defaults))
        store.setRemoteImageDiagnosticsEnabled(true)
        XCTAssertTrue(LibraryStore(userDefaults: defaults).remoteImageDiagnosticsEnabled)
        store.setRemoteImageDiagnosticsEnabled(false)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).remoteImageDiagnosticsEnabled)
    }
    @MainActor func testPlaybackSessionTracksActivePlayerIdentityAndDetaches() {
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Playback session test", referer: "https://www.bilibili.com")
        let session = PlaybackSession()
        session.replaceActivePlayer(with: player)
        XCTAssertTrue(session.activePlayer === player)
        XCTAssertEqual(session.snapshot.playerID, ObjectIdentifier(player))
        XCTAssertEqual(session.snapshot.phase, .preparing)
        player.isPreparing = false
        player.isPlaying = true
        XCTAssertEqual(session.snapshot.phase, .playing)
        player.isBuffering = true
        XCTAssertEqual(session.snapshot.phase, .buffering)
        player.errorMessage = "Test failure"
        XCTAssertEqual(session.snapshot.phase, .failed)
        session.detach()
        XCTAssertNil(session.activePlayer)
        XCTAssertEqual(session.snapshot, .idle)
        player.stop(reason: .navigation)
    }
    @MainActor func testLibraryStoreRootTabVisibilityPersistsForEveryTab() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        for tab in AppTab.defaultVisibleTabs {
            XCTAssertTrue(tab.canHideFromRootTabBar)
            store.setRootTab(tab, isVisible: false)
            let expected = AppTab.defaultVisibleTabs.filter { $0 != tab }
            XCTAssertEqual(store.visibleRootTabs, expected)
            XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleRootTabs, expected)
            store.setRootTab(tab, isVisible: true)
            XCTAssertEqual(store.visibleRootTabs, AppTab.defaultVisibleTabs)
        }
    }
    @MainActor func testLibraryStoreCannotHideLastRootTabAndCanRestoreAll() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(AppTab.home.canHideFromRootTabBar)
        for tab in AppTab.defaultVisibleTabs where tab != .home { store.setRootTab(tab, isVisible: false) }
        XCTAssertEqual(store.visibleRootTabs, [.home])
        store.setRootTab(.home, isVisible: false)
        XCTAssertEqual(store.visibleRootTabs, [.home])
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleRootTabs, [.home])

        // Home can be hidden when another tab is visible, and the last remaining non-home tab cannot be hidden.
        store.setRootTab(.dynamic, isVisible: true)
        store.setRootTab(.home, isVisible: false)
        XCTAssertEqual(store.visibleRootTabs, [.dynamic])
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleRootTabs, [.dynamic])
        store.setRootTab(.dynamic, isVisible: false)
        XCTAssertEqual(store.visibleRootTabs, [.dynamic])

        // Search alone is also protected as the last remaining tab.
        store.setRootTab(.search, isVisible: true)
        store.setRootTab(.dynamic, isVisible: false)
        XCTAssertEqual(store.visibleRootTabs, [.search])
        store.setRootTab(.search, isVisible: false)
        XCTAssertEqual(store.visibleRootTabs, [.search])

        store.resetVisibleRootTabs()
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleRootTabs, AppTab.defaultVisibleTabs)
    }
    @MainActor func testRootTabVisibilityNormalizesStoredValues() {
        XCTAssertEqual(AppTab.normalizedVisibleTabs([.search, .home, .search]), [.home, .search])
        XCTAssertEqual(AppTab.normalizedVisibleTabs([]), AppTab.defaultVisibleTabs)
        let defaults = makeUserDefaults()
        defaults.set(["search", "unknown", "search", "live"], forKey: "cc.bili.display.visibleRootTabs.v1")
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleRootTabs, [.search])
        XCTAssertEqual(LibraryStore.storedVisibleRootTabs(userDefaults: defaults), [.search])
        defaults.set(["dynamic", "mine", "search"], forKey: "cc.bili.display.visibleRootTabs.v1")
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleRootTabs, [.dynamic, .mine, .search])
        defaults.set(["unknown"], forKey: "cc.bili.display.visibleRootTabs.v1")
        XCTAssertEqual(LibraryStore(userDefaults: defaults).visibleRootTabs, AppTab.defaultVisibleTabs)
    }
    @MainActor func testRootTabDefaultLaunchSelectsFirstVisibleBottomTab() {
        let defaults = makeUserDefaults()
        XCTAssertEqual(
            RootTabView.initialSelectedTab(
                arguments: ["bili"],
                visibleRootTabs: RootTabView.initialVisibleRootTabs(userDefaults: defaults, isPhoneIdiom: true)),
            .home)

        let store = LibraryStore(userDefaults: defaults)
        // Reordering puts dynamic first while keeping home visible: app launches on dynamic.
        store.moveReorderableRootTabs(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        XCTAssertEqual(store.visibleRootTabs, [.dynamic, .home, .mine, .search])
        XCTAssertEqual(
            RootTabView.initialSelectedTab(
                arguments: ["bili"],
                visibleRootTabs: RootTabView.initialVisibleRootTabs(userDefaults: defaults, isPhoneIdiom: true)),
            .dynamic)

        // Hiding home leaves mine first when dynamic is also hidden: app launches on mine.
        store.setRootTab(.home, isVisible: false)
        store.setRootTab(.dynamic, isVisible: false)
        XCTAssertEqual(store.visibleRootTabs, [.mine, .search])
        XCTAssertEqual(
            RootTabView.initialSelectedTab(
                arguments: ["bili"],
                visibleRootTabs: RootTabView.initialVisibleRootTabs(userDefaults: defaults, isPhoneIdiom: true)),
            .mine)

        // Single search tab launches on search.
        store.setRootTab(.mine, isVisible: false)
        XCTAssertEqual(store.visibleRootTabs, [.search])
        XCTAssertEqual(
            RootTabView.initialSelectedTab(
                arguments: ["bili"],
                visibleRootTabs: RootTabView.initialVisibleRootTabs(userDefaults: defaults, isPhoneIdiom: true)),
            .search)

        // Explicit launch arguments still override the default first tab.
        XCTAssertEqual(
            RootTabView.initialSelectedTab(
                arguments: ["bili", "--start-tab", "favorites"],
                visibleRootTabs: [.mine, .search]),
            .favorites)
        XCTAssertEqual(
            RootTabView.initialSelectedTab(
                arguments: ["bili", "--start-live-room", "12345"],
                visibleRootTabs: [.mine, .search]),
            .mine)
        XCTAssertEqual(
            RootTabView.initialSelectedTab(
                arguments: ["bili", "--start-live-room", "12345"],
                visibleRootTabs: [.dynamic, .home, .mine]),
            .home)
    }
    @MainActor func testRootTabOptionalPagesRespectFiveTabLimitAndCustomOrder() {
        let defaults = makeUserDefaults()
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.visibleRootTabs, [.home, .dynamic, .mine, .search])

        store.setRootTab(.favorites, isVisible: true)
        XCTAssertEqual(store.visibleRootTabs, [.home, .dynamic, .favorites, .mine, .search])

        // At 5-tab maximum, enabling another optional page is rejected.
        store.setRootTab(.messages, isVisible: true)
        store.setRootTab(.watchLater, isVisible: true)
        store.setRootTab(.history, isVisible: true)
        XCTAssertEqual(store.visibleRootTabs, [.home, .dynamic, .favorites, .mine, .search])

        // Replacing one tab and reordering middle tabs persists across reload.
        store.setRootTab(.dynamic, isVisible: false)
        store.setRootTab(.watchLater, isVisible: true)
        XCTAssertEqual(store.visibleRootTabs, [.home, .favorites, .watchLater, .mine, .search])

        XCTAssertTrue(AppTab.home.canReorderInRootTabBar)
        store.moveReorderableRootTabs(fromOffsets: IndexSet(integer: 3), toOffset: 1)
        XCTAssertEqual(store.visibleRootTabs, [.home, .mine, .favorites, .watchLater, .search])
        XCTAssertEqual(
            LibraryStore(userDefaults: defaults).visibleRootTabs,
            [.home, .mine, .favorites, .watchLater, .search])

        // Reordering home off the first slot persists across reload.
        store.moveReorderableRootTabs(fromOffsets: IndexSet(integer: 0), toOffset: 2)
        XCTAssertEqual(store.visibleRootTabs, [.mine, .home, .favorites, .watchLater, .search])
        XCTAssertEqual(
            LibraryStore(userDefaults: defaults).visibleRootTabs,
            [.mine, .home, .favorites, .watchLater, .search])

        // Without search, up to 5 non-search tabs are allowed (including home in any slot) and a 6th is rejected.
        store.setRootTab(.search, isVisible: false)
        store.setRootTab(.history, isVisible: true)
        XCTAssertEqual(store.visibleRootTabs, [.mine, .home, .favorites, .watchLater, .history])
        store.setRootTab(.messages, isVisible: true)
        XCTAssertEqual(store.visibleRootTabs, [.mine, .home, .favorites, .watchLater, .history])
    }
    @MainActor func testRootTabNormalizationCapsAtFiveHiddenMenuAndBackupRoundTrip() throws {
        XCTAssertEqual(
            AppTab.normalizedVisibleTabs([.home, .watchLater, .favorites, .messages, .history, .mine, .search]),
            [.home, .watchLater, .favorites, .messages, .search])
        XCTAssertEqual(
            AppTab.normalizedVisibleTabs([.watchLater, .favorites, .messages, .history, .mine, .dynamic]),
            [.watchLater, .favorites, .messages, .history, .mine])
        XCTAssertEqual(
            AppTab.normalizedVisibleTabs([.dynamic, .home, .mine, .search]),
            [.dynamic, .home, .mine, .search])
        XCTAssertEqual(
            AppTab.normalizedVisibleTabs([.dynamic, .mine, .home]),
            [.dynamic, .mine, .home])
        XCTAssertEqual(
            AppTab.normalizedVisibleTabs([.watchLater, .favorites, .messages, .history, .home, .search]),
            [.watchLater, .favorites, .messages, .history, .search])
        XCTAssertEqual(AppTab.hiddenDefaultRootPages(visibleTabs: AppTab.defaultVisibleTabs), [])
        XCTAssertEqual(
            AppTab.hiddenDefaultRootPages(visibleTabs: [.home, .favorites, .messages, .watchLater, .history]),
            [.dynamic, .mine, .search])
        XCTAssertEqual(
            AppTab.hiddenDefaultRootPages(visibleTabs: [.dynamic, .mine, .search]),
            [.home])
        XCTAssertEqual(
            AppTab.hiddenDefaultRootPages(visibleTabs: [.favorites, .watchLater]),
            [.home, .dynamic, .mine, .search])

        let sourceDefaults = makeUserDefaults()
        let sourceStore = LibraryStore(userDefaults: sourceDefaults)
        sourceStore.setRootTab(.home, isVisible: false)
        sourceStore.setRootTab(.dynamic, isVisible: false)
        sourceStore.setRootTab(.mine, isVisible: false)
        sourceStore.setRootTab(.favorites, isVisible: true)
        sourceStore.setRootTab(.messages, isVisible: true)
        sourceStore.setRootTab(.watchLater, isVisible: true)
        sourceStore.moveReorderableRootTabs(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        let expected: [AppTab] = [.watchLater, .favorites, .messages, .search]
        XCTAssertEqual(sourceStore.visibleRootTabs, expected)

        let data = try SettingsBackupService.encodeJSON(SettingsBackupService.exportArchive(from: sourceDefaults))
        let targetDefaults = makeUserDefaults()
        try SettingsBackupService.importArchive(try SettingsBackupService.decodeJSON(data), into: targetDefaults)
        XCTAssertEqual(LibraryStore(userDefaults: targetDefaults).visibleRootTabs, expected)
    }
    @MainActor func testDolbyVisionQualityUsesAutomaticCodecNegotiation() {
        XCTAssertTrue(BiliAPIClient.requiresAutomaticCodecNegotiation(requestedQuality: 125))
        XCTAssertTrue(BiliAPIClient.requiresAutomaticCodecNegotiation(requestedQuality: 126))
        XCTAssertTrue(BiliAPIClient.requiresAutomaticCodecNegotiation(requestedQuality: 129))
        XCTAssertFalse(BiliAPIClient.requiresAutomaticCodecNegotiation(requestedQuality: 120))
    }
    @MainActor func testHDRPlaybackRecoveryWatchdogAllowsSlowerFirstFrame() {
        let wifi = PlaybackEnvironment(
            networkClass: .wifi, isLowPowerModeEnabled: false, isThermallyConstrained: false, thermalPressure: .nominal)
        let cellular = PlaybackEnvironment(
            networkClass: .cellular, isLowPowerModeEnabled: false, isThermallyConstrained: false,
            thermalPressure: .nominal)
        XCTAssertEqual(PlaybackRecoveryWatchdogReason.firstFrame.delay(for: .sdr, environment: wifi), 3_500_000_000)
        XCTAssertEqual(PlaybackRecoveryWatchdogReason.firstFrame.delay(for: .sdr, environment: cellular), 5_000_000_000)
        XCTAssertLessThan(
            PlaybackRecoveryWatchdogReason.firstFrame.delay(for: .sdr),
            PlaybackRecoveryWatchdogReason.firstFrame.delay(for: .dolbyVision))
        XCTAssertLessThan(
            PlaybackRecoveryWatchdogReason.firstFrame.delay(for: .sdr, environment: cellular),
            PlaybackRecoveryWatchdogReason.firstFrame.delay(for: .dolbyVision, environment: cellular))
        XCTAssertGreaterThanOrEqual(PlaybackRecoveryWatchdogReason.firstFrame.delay(for: .dolbyVision), 11_000_000_000)
        XCTAssertLessThan(
            PlaybackRecoveryWatchdogReason.stall.delay(for: .sdr),
            PlaybackRecoveryWatchdogReason.stall.delay(for: .hdr10))
        XCTAssertGreaterThan(
            PlaybackRecoveryWatchdogReason.stall.delay(for: .sdr, environment: cellular),
            PlaybackRecoveryWatchdogReason.stall.delay(for: .sdr, environment: wifi))
    }
    @MainActor
    func testSystemBackgroundKeepsRecordedVideoPlayingWhenBackgroundPlaybackIsEnabledAndPictureInPictureIsInactive() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "系统后台续播测试", referer: "https://www.bilibili.com", engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPictureInPictureEnabled(true)
        player.setBackgroundPlaybackEnabled(true)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        XCTAssertFalse(player.isPictureInPictureActive)
        XCTAssertFalse(player.pauseForAppBackground())
        XCTAssertTrue(player.wantsAutoplay)
        XCTAssertEqual(engine.backgroundPauseCallCount, 0)
        XCTAssertFalse(player.isAwaitingAppBackgroundSurfaceRecovery)
        XCTAssertFalse(player.resumePlaybackAfterAppBackgroundIfNeeded())
        XCTAssertFalse(player.prepareStoppedPlaybackAfterAppBackgroundIfNeeded())
        XCTAssertEqual(engine.backgroundPauseCallCount, 0)
    }
    @MainActor func testForegroundPictureInPictureRecoveryReusesCurrentPlaybackPage() async {
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.supportsPictureInPicture = true
        engine.isPictureInPictureActive = true
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "画中画返回测试", referer: "https://www.bilibili.com", engine: engine)
        var restoreRequestCount = 0
        player.restoreUserInterfaceForPictureInPictureStop = {
            restoreRequestCount += 1
            return true
        }
        defer { player.stop() }
        let didRestore = await player.restoreInlinePlaybackFromPictureInPictureIfNeeded()
        XCTAssertTrue(didRestore)
        XCTAssertEqual(restoreRequestCount, 0)
        XCTAssertEqual(engine.stopPictureInPictureCallCount, 1)
        XCTAssertFalse(player.isPictureInPictureActive)
    }
    @MainActor func testPictureInPictureRestoreCoordinatorCoalescesDuplicateRequests() async {
        let coordinator = PictureInPictureRestoreCoordinator.shared
        let previousHandler = coordinator.restoreHandler
        let video = VideoItem(
            bvid: "BV1PiPRestoreTest", aid: nil, title: "画中画恢复合并测试", pic: nil, desc: nil, duration: nil, pubdate: nil,
            owner: nil, stat: nil, cid: nil, pages: nil, dimension: nil)
        var restoreRequestCount = 0
        coordinator.restoreHandler = { _ in
            restoreRequestCount += 1
            try? await Task.sleep(nanoseconds: 20_000_000)
            return true
        }
        defer { coordinator.restoreHandler = previousHandler }
        async let firstRestore = coordinator.restorePlaybackUI(for: video)
        await Task.yield()
        async let secondRestore = coordinator.restorePlaybackUI(for: video)
        let results = await (firstRestore, secondRestore)
        XCTAssertTrue(results.0)
        XCTAssertTrue(results.1)
        XCTAssertEqual(restoreRequestCount, 1)
    }
    @MainActor func testAudioOnlyPlaybackContinuesWhenApplicationEntersBackground() throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let audioURL = try XCTUnwrap(URL(string: "https://example.com/audio.m4s"))
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: audioURL, title: "听视频后台播放测试", referer: "https://www.bilibili.com",
            playbackContentMode: .audioOnly, engine: engine)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        XCTAssertFalse(player.pauseForAppBackground())
        XCTAssertEqual(engine.backgroundPauseCallCount, 0)
        XCTAssertTrue(player.wantsAutoplay)
    }
    @MainActor func testDelayedStartupResumeCorrectionDoesNotRewindAdvancedAudioPlayback() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.snapshotTime = 30
        let audioURL = try XCTUnwrap(URL(string: "https://example.com/audio.m4s"))
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: audioURL, title: "听视频前台进度测试", referer: "https://www.bilibili.com", resumeTime: 12,
            startupResumePolicy: .immediate, playbackContentMode: .audioOnly, engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        player.play()
        try await Task.sleep(nanoseconds: 220_000_000)
        XCTAssertEqual(engine.seekCallCount, 0)
        XCTAssertEqual(engine.snapshotTime, 30)
    }
    @MainActor func testSeamlessPlaybackHandoffKeepsOldAudioUntilNewPlaybackStarts() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let oldEngine = PlayerLifecycleEngineSpy(isPlaying: true)
        oldEngine.snapshotTime = 18
        let oldPlayer = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/video.m4s"),
            audioURL: URL(string: "https://example.com/video-audio.m4s"), title: "原视频播放器",
            referer: "https://www.bilibili.com", engine: oldEngine)
        let newEngine = PlayerLifecycleEngineSpy(isPlaying: false)
        let newPlayer = PlayerStateViewModel(
            videoURL: nil, audioURL: URL(string: "https://example.com/audio-only.m4s"), title: "听视频播放器",
            referer: "https://www.bilibili.com", playbackContentMode: .audioOnly, engine: newEngine)
        let surface = VideoSurfaceContainerView()
        newPlayer.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(oldPlayer)
        defer {
            newPlayer.stop()
            oldPlayer.stop()
            coordinator.stopActivePlayback()
        }
        newPlayer.startSeamlessPlaybackHandoff(from: oldPlayer)
        XCTAssertTrue(coordinator.currentActivePlayer() === oldPlayer)
        XCTAssertEqual(oldEngine.pauseCallCount, 0)
        XCTAssertEqual(newEngine.lastSeekTime, 18)
        XCTAssertEqual(newEngine.temporaryAudioSuppressionValues.last, true)
        newEngine.onFirstFrame?(18)
        XCTAssertTrue(coordinator.currentActivePlayer() === newPlayer)
        XCTAssertGreaterThanOrEqual(oldEngine.pauseCallCount, 1)
        XCTAssertEqual(newEngine.temporaryAudioSuppressionValues.last, false)
    }
    @MainActor func testExplicitPauseCancelsPendingAppBackgroundPlaybackResume() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "系统后台手动暂停测试", referer: "https://www.bilibili.com", isLiveStream: true,
            engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        player.pauseForAppBackground()
        player.pause()
        XCTAssertFalse(player.resumePlaybackAfterAppBackgroundIfNeeded())
        XCTAssertEqual(engine.playCallCount, 0)
    }
    @MainActor func testExplicitPlayClearsStaleBackgroundIntentSoNextLockPausesAgain() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "连续锁屏暂停测试", referer: "https://www.bilibili.com", isLiveStream: true,
            engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        XCTAssertTrue(player.pauseForAppBackground())
        XCTAssertEqual(engine.backgroundPauseCallCount, 1)
        player.play()
        XCTAssertTrue(player.wantsAutoplay)
        XCTAssertTrue(player.pauseForAppBackground())
        XCTAssertEqual(engine.backgroundPauseCallCount, 2)
        XCTAssertFalse(player.wantsAutoplay)
    }
    @MainActor func testAppBackgroundRecoveryWaitsForFreshRenderedVideoFrame() {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "后台画面恢复测试", referer: "https://www.bilibili.com", isLiveStream: true,
            engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        XCTAssertTrue(player.isCurrentPlaybackSurfaceReadyForDisplay)
        XCTAssertTrue(player.pauseForAppBackground())
        XCTAssertFalse(player.isCurrentPlaybackSurfaceReadyForDisplay)
        XCTAssertTrue(player.resumePlaybackAfterAppBackgroundIfNeeded())
        XCTAssertFalse(player.isCurrentPlaybackSurfaceReadyForDisplay)
        // A stale AVPlayerLayer readiness callback must not remove the held frame
        // before the video output proves that fresh media is advancing.
        engine.onFirstFrame?(12)
        XCTAssertTrue(player.isAwaitingAppBackgroundSurfaceRecovery)
        XCTAssertFalse(player.isCurrentPlaybackSurfaceReadyForDisplay)
        engine.renderedVideoTime = 12
        XCTAssertFalse(player.isAppBackgroundSurfaceRecoveryReadyForReveal())
        engine.renderedVideoTime = 12.04
        XCTAssertTrue(player.isAppBackgroundSurfaceRecoveryReadyForReveal())
        player.finishAppBackgroundSurfaceRecoveryReveal()
        XCTAssertTrue(player.isCurrentPlaybackSurfaceReadyForDisplay)
    }
    @MainActor func testAppBackgroundRecoveryRefreshesVideoOutputBeforeMediaRebuild() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.playerItemRecoveryResult = nil
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "后台分阶段恢复测试", referer: "https://www.bilibili.com", isLiveStream: true,
            engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        XCTAssertTrue(player.pauseForAppBackground())
        XCTAssertTrue(player.resumePlaybackAfterAppBackgroundIfNeeded())
        try await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertEqual(engine.videoOutputRefreshCallCount, 1)
        XCTAssertEqual(engine.playerItemRecoveryCallCount, 0)
        XCTAssertEqual(engine.prepareCallCount, 0)
        try await Task.sleep(nanoseconds: 1_350_000_000)
        XCTAssertEqual(engine.videoOutputRefreshCallCount, 1)
        XCTAssertEqual(engine.playerItemRecoveryCallCount, 1)
        XCTAssertEqual(engine.prepareCallCount, 1)
    }
    @MainActor func testFreshRenderedFramesAfterVideoOutputRefreshAvoidMediaRebuild() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "后台软恢复成功测试", referer: "https://www.bilibili.com", isLiveStream: true,
            engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        XCTAssertTrue(player.pauseForAppBackground())
        XCTAssertTrue(player.resumePlaybackAfterAppBackgroundIfNeeded())
        try await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertEqual(engine.videoOutputRefreshCallCount, 1)
        XCTAssertEqual(engine.prepareCallCount, 0)
        engine.renderedVideoTime = 12
        XCTAssertFalse(player.isAppBackgroundSurfaceRecoveryReadyForReveal())
        engine.renderedVideoTime = 12.04
        XCTAssertTrue(player.isAppBackgroundSurfaceRecoveryReadyForReveal())
        try await Task.sleep(nanoseconds: 1_350_000_000)
        XCTAssertEqual(engine.videoOutputRefreshCallCount, 1)
        XCTAssertEqual(engine.playerItemRecoveryCallCount, 0)
        XCTAssertEqual(engine.prepareCallCount, 0)
    }
    @MainActor func testFreshRenderedFramesAfterPlayerItemRecoveryAvoidMediaRebuild() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "后台 PlayerItem 恢复成功测试", referer: "https://www.bilibili.com",
            isLiveStream: true, engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        XCTAssertTrue(player.pauseForAppBackground())
        XCTAssertTrue(player.resumePlaybackAfterAppBackgroundIfNeeded())
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertEqual(engine.videoOutputRefreshCallCount, 1)
        XCTAssertEqual(engine.playerItemRecoveryCallCount, 1)
        XCTAssertEqual(engine.prepareCallCount, 0)
        engine.renderedVideoTime = 12
        XCTAssertFalse(player.isAppBackgroundSurfaceRecoveryReadyForReveal())
        engine.renderedVideoTime = 12.04
        XCTAssertTrue(player.isAppBackgroundSurfaceRecoveryReadyForReveal())
        try await Task.sleep(nanoseconds: 1_650_000_000)
        XCTAssertEqual(engine.playerItemRecoveryCallCount, 1)
        XCTAssertEqual(engine.prepareCallCount, 0)
    }
    @MainActor func testPlayerItemRecoveryWithoutFreshFramesFallsBackToMediaRebuild() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "后台 PlayerItem 兜底测试", referer: "https://www.bilibili.com",
            isLiveStream: true, engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        XCTAssertTrue(player.pauseForAppBackground())
        XCTAssertTrue(player.resumePlaybackAfterAppBackgroundIfNeeded())
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertEqual(engine.playerItemRecoveryCallCount, 1)
        XCTAssertEqual(engine.prepareCallCount, 0)
        try await Task.sleep(nanoseconds: 1_650_000_000)
        XCTAssertEqual(engine.playerItemRecoveryCallCount, 1)
        XCTAssertEqual(engine.prepareCallCount, 1)
    }
    @MainActor func testPictureInPictureFeatureControlsAutomaticInlinePictureInPicture() {
        let surface = VideoSurfaceContainerView()
        let isSupported = AVPictureInPictureController.isPictureInPictureSupported()
        surface.setPictureInPictureEnabled(true)
        XCTAssertEqual(surface.nativePlayerViewController.allowsPictureInPicturePlayback, isSupported)
        XCTAssertEqual(surface.nativePlayerViewController.canStartPictureInPictureAutomaticallyFromInline, isSupported)
        surface.setPictureInPictureEnabled(false)
        XCTAssertFalse(surface.nativePlayerViewController.allowsPictureInPicturePlayback)
        XCTAssertFalse(surface.nativePlayerViewController.canStartPictureInPictureAutomaticallyFromInline)
    }
    @MainActor func testDisablingPictureInPictureLeavesNoCustomControllerAndRemainsDisabled() {
        let isSupported = AVPictureInPictureController.isPictureInPictureSupported()
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "画中画开关测试", referer: "https://www.bilibili.com")
        let surface = VideoSurfaceContainerView()
        defer {
            surface.detachPlayerSurface()
            player.stop()
        }
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        player.setPictureInPictureEnabled(true)
        XCTAssertEqual(player.hasConfiguredPictureInPictureControllerForTesting, isSupported)
        player.setPictureInPictureEnabled(false)
        player.setPictureInPictureEnabled(false)
        XCTAssertFalse(player.isPictureInPictureEnabled)
        XCTAssertFalse(player.hasConfiguredPictureInPictureControllerForTesting)
        XCTAssertFalse(surface.nativePlayerViewController.allowsPictureInPicturePlayback)
        XCTAssertFalse(surface.nativePlayerViewController.canStartPictureInPictureAutomaticallyFromInline)
    }
    @MainActor func testRepeatedPictureInPictureDisableStillStopsEngine() {
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.supportsPictureInPicture = true
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "画中画重复关闭测试", referer: "https://www.bilibili.com", engine: engine)
        defer { player.stop() }
        player.setPictureInPictureEnabled(true)
        player.setPictureInPictureEnabled(false)
        player.stopPictureInPictureIfNeeded()
        XCTAssertEqual(engine.pictureInPictureEnabledValues, [true, false])
        XCTAssertEqual(engine.stopPictureInPictureCallCount, 2)
        XCTAssertFalse(player.isPictureInPictureEnabled)
    }
    @MainActor func testBackgroundPlaybackToggleConfiguresAVPlayerBeforeBackgroundEntry() throws {
        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "后台策略测试", referer: "https://www.bilibili.com", engine: engine)
        let controller = AVPlayerViewController()
        engine.attachNativePlaybackController(controller)
        let avPlayer = try XCTUnwrap(controller.player)
        defer {
            engine.detachNativePlaybackController(controller)
            player.stop()
        }
        XCTAssertEqual(avPlayer.audiovisualBackgroundPlaybackPolicy, .automatic)
        for _ in 0..<2 {
            player.setBackgroundPlaybackEnabled(true)
            XCTAssertEqual(avPlayer.audiovisualBackgroundPlaybackPolicy, .continuesIfPossible)
            XCTAssertTrue(controller.player === avPlayer)
            player.setBackgroundPlaybackEnabled(false)
            XCTAssertEqual(avPlayer.audiovisualBackgroundPlaybackPolicy, .automatic)
        }
    }
    @MainActor func testAudioOnlyAVPlayerContinuesInBackgroundWithoutVideoOptIn() throws {
        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: URL(string: "https://example.com/audio.m4s"), title: "听视频后台策略测试",
            referer: "https://www.bilibili.com", playbackContentMode: .audioOnly, engine: engine)
        let controller = AVPlayerViewController()
        engine.attachNativePlaybackController(controller)
        defer {
            engine.detachNativePlaybackController(controller)
            player.stop()
        }
        let avPlayer = try XCTUnwrap(controller.player)
        XCTAssertEqual(avPlayer.audiovisualBackgroundPlaybackPolicy, .continuesIfPossible)
        player.setBackgroundPlaybackEnabled(false)
        XCTAssertEqual(avPlayer.audiovisualBackgroundPlaybackPolicy, .continuesIfPossible)
    }
    @MainActor func testBackgroundPlaybackDetachesVisualSinksOnBackgroundAndRestoresOnForeground() throws {
        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/v.m4s"), audioURL: URL(string: "https://example.com/a.m4s"),
            title: "后台音轨无感切换测试", referer: "https://www.bilibili.com", engine: engine)
        let surface = VideoSurfaceContainerView()
        surface.setPlayerViewModel(player, prefersNativePlaybackControls: true)
        player.attachSurface(surface, prefersNativePlaybackControls: true)
        let controller = surface.nativePlayerViewController
        let avPlayer = try XCTUnwrap(controller.player)
        defer {
            surface.detachPlayerSurface()
            ActivePlaybackCoordinator.shared.unregister(player)
            player.stop()
        }
        ActivePlaybackCoordinator.shared.activate(player)
        player.setBackgroundPlaybackEnabled(true)
        player.setAutomaticPictureInPictureFromInlineAllowed(false)
        XCTAssertFalse(ActivePlaybackCoordinator.shared.pauseActivePlaybackForAppBackground())
        XCTAssertEqual(avPlayer.audiovisualBackgroundPlaybackPolicy, .continuesIfPossible)
        XCTAssertNil(controller.player)
        ActivePlaybackCoordinator.shared.restoreActivePlaybackForAppForeground()
        XCTAssertTrue(controller.player === avPlayer)
    }
    @MainActor func testVideoSurfaceContainerCanShowSystemPlaybackControls() {
        let surface = VideoSurfaceContainerView()
        XCTAssertFalse(surface.nativePlayerViewController.showsPlaybackControls)
        surface.setShowsSystemPlaybackControls(true)
        XCTAssertTrue(surface.nativePlayerViewController.showsPlaybackControls)
        XCTAssertTrue(surface.nativePlayerViewController.speeds.isEmpty)
        XCTAssertFalse(surface.nativePlayerViewController.allowsVideoFrameAnalysis)
        let engine = AVPlayerHLSBridgeEngine()
        engine.attachNativePlaybackController(surface.nativePlayerViewController)
        XCTAssertTrue(surface.nativePlayerViewController.showsPlaybackControls)
        XCTAssertTrue(surface.nativePlayerViewController.speeds.isEmpty)
        XCTAssertFalse(surface.nativePlayerViewController.allowsVideoFrameAnalysis)
        engine.detachNativePlaybackController(surface.nativePlayerViewController)
    }
    @MainActor func testNativePlaybackControlsInstallNonCancellingSurfaceGestures() {
        let surface = VideoSurfaceContainerView()
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "原生手势测试", referer: "https://www.bilibili.com")
        defer {
            surface.detachPlayerSurface()
            player.stop()
        }
        surface.setPlayerViewModel(player, prefersNativePlaybackControls: true)
        surface.setShowsSystemPlaybackControls(true)
        surface.setNativePlaybackControllerEnabled(true)
        let gestureRecognizers =
            surface.nativePlayerViewController.contentOverlayView?.subviews.flatMap { $0.gestureRecognizers ?? [] }
            ?? []
        let doubleTapGesture = gestureRecognizers.compactMap { $0 as? UITapGestureRecognizer }.first {
            $0.numberOfTapsRequired == 2
        }
        let panGesture = gestureRecognizers.first { $0 is UIPanGestureRecognizer }
        let longPressGesture = gestureRecognizers.compactMap { $0 as? UILongPressGestureRecognizer }.first
        XCTAssertNotNil(doubleTapGesture)
        XCTAssertNotNil(panGesture)
        XCTAssertNotNil(longPressGesture)
        XCTAssertFalse(doubleTapGesture?.cancelsTouchesInView ?? true)
        XCTAssertFalse(doubleTapGesture?.delaysTouchesBegan ?? true)
        XCTAssertTrue(panGesture?.cancelsTouchesInView ?? false)
        XCTAssertFalse(panGesture?.delaysTouchesBegan ?? true)
        XCTAssertTrue(longPressGesture?.cancelsTouchesInView ?? false)
        XCTAssertFalse(longPressGesture?.delaysTouchesBegan ?? true)
        XCTAssertTrue(longPressGesture?.delaysTouchesEnded ?? false)
        XCTAssertEqual(longPressGesture?.minimumPressDuration ?? 0, 0.28, accuracy: 0.001)
        XCTAssertTrue(surface.nativePlayerViewController.contentOverlayView?.isUserInteractionEnabled == true)
        surface.setShowsSystemPlaybackControls(false)
        let recognizersWhenControlsHidden =
            surface.nativePlayerViewController.contentOverlayView?.subviews.flatMap { $0.gestureRecognizers ?? [] }
            ?? []
        XCTAssertTrue(recognizersWhenControlsHidden.contains { $0 is UIPanGestureRecognizer })
        XCTAssertTrue(
            recognizersWhenControlsHidden.contains { ($0 as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 })
        XCTAssertTrue(
            recognizersWhenControlsHidden.contains {
                ($0 as? UILongPressGestureRecognizer)?.minimumPressDuration == 0.28
            })
        XCTAssertTrue(surface.nativePlayerViewController.contentOverlayView?.isUserInteractionEnabled == true)
    }
    @MainActor func testNativePlaybackControlsLongPressSpeedBoostTogglesTemporaryTwoXRateAndResetsSafely() async throws
    {
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.usesNativePlaybackControls = true
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "原生控件长按二倍速测试", referer: "https://www.bilibili.com", engine: engine)
        let surface = VideoSurfaceContainerView()
        let hostVC = UIViewController()
        hostVC.view.frame = CGRect(x: 0, y: 0, width: 390, height: 220)
        surface.frame = hostVC.view.bounds
        hostVC.view.addSubview(surface)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .light
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 220)
        window.rootViewController = hostVC
        window.makeKeyAndVisible()
        defer {
            surface.detachPlayerSurface()
            player.stop()
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        surface.setPlayerViewModel(player, prefersNativePlaybackControls: true)
        surface.setShowsSystemPlaybackControls(true)
        player.attachSurface(surface, prefersNativePlaybackControls: true)
        engine.onPlaybackStateChange?(.playing)
        hostVC.view.layoutIfNeeded()
        let controller = surface.debugNativeSurfaceGestureController
        XCTAssertEqual(controller.debugLongPressGesture.minimumPressDuration, 0.28, accuracy: 0.001)
        XCTAssertEqual(controller.debugHostingViewController.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(player.playbackRate, .x10)
        XCTAssertEqual(controller.debugSpeedBoostPhase, .idle)
        XCTAssertFalse(controller.debugIsSpeedBoostIndicatorVisible)
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 220)
        XCTAssertFalse(
            controller.debugShouldBeginLongPress(at: CGPoint(x: 12, y: 110), in: bounds, showsPlaybackControls: true))
        XCTAssertFalse(
            controller.debugShouldBeginLongPress(at: CGPoint(x: 378, y: 110), in: bounds, showsPlaybackControls: true))
        XCTAssertFalse(
            controller.debugShouldBeginLongPress(at: CGPoint(x: 195, y: 185), in: bounds, showsPlaybackControls: true))
        XCTAssertTrue(
            controller.debugShouldBeginLongPress(at: CGPoint(x: 195, y: 185), in: bounds, showsPlaybackControls: false))
        XCTAssertTrue(
            controller.debugShouldBeginLongPress(at: CGPoint(x: 195, y: 110), in: bounds, showsPlaybackControls: true))
        // Active pan/seek must prevent long-press speed boost from starting.
        controller.debugSimulatePanActive(isSeeking: true)
        XCTAssertFalse(
            controller.debugShouldBeginLongPress(at: CGPoint(x: 195, y: 110), in: bounds, showsPlaybackControls: true))
        controller.debugTriggerLongPress(state: .began)
        XCTAssertEqual(player.playbackRate, .x10)
        XCTAssertEqual(controller.debugSpeedBoostPhase, .idle)
        controller.debugSimulatePanActive(isSeeking: false)
        // Begin long-press -> temporary 1.5x default boost & top capsule HUD visible, pan blocked.
        controller.debugTriggerLongPress(state: .began, location: CGPoint(x: 195, y: 110), containerWidth: bounds.width)
        XCTAssertEqual(player.playbackRate, .x15)
        XCTAssertEqual(controller.debugSpeedBoostPhase, .boosting)
        XCTAssertEqual(controller.debugSpeedBoostDisplayedRate, .x15)
        XCTAssertTrue(controller.debugIsSpeedBoostIndicatorVisible)
        XCTAssertFalse(controller.gestureRecognizerShouldBegin(controller.debugPanGesture))
        // Slide right -> 2.0x; slide left -> 1.25x.
        controller.debugTriggerLongPress(
            state: .changed, location: CGPoint(x: 255, y: 110), containerWidth: bounds.width)
        XCTAssertEqual(player.playbackRate, .x20)
        XCTAssertEqual(controller.debugSpeedBoostDisplayedRate, .x20)
        controller.debugTriggerLongPress(
            state: .changed, location: CGPoint(x: 135, y: 110), containerWidth: bounds.width)
        XCTAssertEqual(player.playbackRate, .x125)
        XCTAssertEqual(controller.debugSpeedBoostDisplayedRate, .x125)
        // End long-press -> restores 1.0x immediately and transitions restoring -> idle.
        controller.debugTriggerLongPress(state: .ended)
        XCTAssertEqual(player.playbackRate, .x10)
        XCTAssertEqual(controller.debugSpeedBoostPhase, .restoring)
        XCTAssertEqual(controller.debugSpeedBoostDisplayedRate, .x10)
        for _ in 0..<25 where controller.debugSpeedBoostPhase != .idle { try await Task.sleep(for: .milliseconds(40)) }
        XCTAssertEqual(controller.debugSpeedBoostPhase, .idle)
        XCTAssertFalse(controller.debugIsSpeedBoostIndicatorVisible)
        // Slide up to lock, then verify detaching while locked still restores original rate (1.5x).
        player.setPlaybackRate(.x15)
        controller.debugTriggerLongPress(state: .began, location: CGPoint(x: 195, y: 110), containerWidth: bounds.width)
        XCTAssertEqual(player.playbackRate, .x20)
        XCTAssertEqual(controller.debugSpeedBoostPhase, .boosting)
        controller.debugTriggerLongPress(
            state: .changed, location: CGPoint(x: 195, y: 50), containerWidth: bounds.width)
        controller.debugTriggerLongPress(state: .ended)
        XCTAssertEqual(controller.debugSpeedBoostPhase, .locked)
        XCTAssertEqual(player.playbackRate, .x20)
        // A rejected edge long-press ending must not disrupt the locked boost.
        controller.debugTriggerLongPress(state: .began, location: CGPoint(x: 8, y: 110), containerWidth: bounds.width)
        controller.debugTriggerLongPress(state: .ended)
        XCTAssertEqual(controller.debugSpeedBoostPhase, .locked)
        XCTAssertEqual(player.playbackRate, .x20)
        surface.detachPlayerSurface()
        XCTAssertEqual(player.playbackRate, .x15)
        XCTAssertNotEqual(controller.debugSpeedBoostPhase, .boosting)
        XCTAssertNotEqual(controller.debugSpeedBoostPhase, .locked)
    }
    @MainActor func testCoreVideoPlayerManagerUsesAVPlayer() {
        let manager = CoreVideoPlayerManager()
        XCTAssertTrue(manager.makeRenderingEngine() is AVPlayerHLSBridgeEngine)
        XCTAssertTrue(manager.makePlayer() is AVPlayerAdapter)
    }
    @MainActor func testUserSeekKeepsAudioSuppressedUntilTargetVideoAdvancesAndUIReveals() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let metricsID = UUID().uuidString
        engine.snapshotBufferObservationAvailable = true
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Seek moving-frame reveal", referer: "https://www.bilibili.com",
            metricsID: metricsID, engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        engine.snapshotTime = 30
        engine.renderedVideoTime = 30
        engine.requiresRenderedVideoTimeForRecovery = true
        player.beginUserScrubInteraction()
        player.seekAfterSliderCommit(to: 0.5)
        for _ in 0..<100 where engine.playCallCount == 0 { await Task.yield() }
        XCTAssertGreaterThan(engine.playCallCount, 0)
        let suppressionStart = try XCTUnwrap(engine.temporaryAudioSuppressionValues.lastIndex(of: true))
        try await Task.sleep(nanoseconds: 200_000_000)
        engine.onPlaybackStateChange?(.playing)
        player.finishUserSeekVisualReveal()
        XCTAssertTrue(player.isUserSeeking, "A static target frame must not release audio/video")
        XCTAssertFalse(engine.temporaryAudioSuppressionValues.dropFirst(suppressionStart).contains(false))
        engine.renderedVideoTime = 30.04
        engine.snapshotTime = 30.04
        engine.onPlaybackStateChange?(.playing)
        try await Task.sleep(nanoseconds: 180_000_000)
        engine.onPlaybackStateChange?(.playing)
        XCTAssertFalse(player.isUserSeeking)
        player.finishUserSeekVisualReveal()
        XCTAssertEqual(engine.temporaryAudioSuppressionValues.last, false)
        let session = try XCTUnwrap(PlayerPerformanceStore.shared.session(for: metricsID))
        let transition = try XCTUnwrap(session.seekMessage)
        let recovery = try XCTUnwrap(session.seekRecoveryMessage)
        let sampleID = try XCTUnwrap(
            transition.components(separatedBy: "sampleID=").last?.components(separatedBy: " ").first)
        XCTAssertFalse(sampleID.isEmpty)
        XCTAssertTrue(recovery.contains("sampleID=\(sampleID)"))
        XCTAssertTrue(recovery.contains("mode=seekPlaying"))
        XCTAssertTrue(recovery.contains("targetLoadedRange=covered"))
    }
    @MainActor func testUserSeekRevealsWhenVerifiedVideoNaturallyLeavesTargetWindow() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Seek advancing beyond target window",
            referer: "https://www.bilibili.com", engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        engine.snapshotTime = 30.2667
        engine.renderedVideoTime = 30.2667
        engine.requiresRenderedVideoTimeForRecovery = true
        player.beginUserScrubInteraction()
        player.seekAfterSliderCommit(to: 0.5)
        for _ in 0..<100 where engine.playCallCount == 0 { await Task.yield() }
        XCTAssertGreaterThan(engine.playCallCount, 0)
        engine.snapshotTime = 30.3
        engine.renderedVideoTime = 30.3
        engine.onPlaybackStateChange?(.playing)
        XCTAssertTrue(player.isUserSeeking)
        // Normal forward motion crosses +0.5s before the settle timer is checked.
        engine.snapshotTime = 30.5602
        engine.renderedVideoTime = 30.5333
        engine.onPlaybackStateChange?(.playing)
        try await Task.sleep(nanoseconds: 180_000_000)
        engine.onPlaybackStateChange?(.playing)
        XCTAssertFalse(player.isUserSeeking, "Verified moving video must not wait for the 2.4s fallback")
        player.finishUserSeekVisualReveal()
        XCTAssertEqual(engine.temporaryAudioSuppressionValues.last, false)
    }
    @MainActor func testSeekDeadlineRechecksFreshSnapshotWithoutPeriodicOrEngineCallbacks() async throws {
        let (player, engine, surface) = try await makePlayerWithPendingSeekDeadline()
        defer {
            withExtendedLifetime(surface) { player.stop() }
            ActivePlaybackCoordinator.shared.stopActivePlayback()
        }
        try await waitForSeekDeadlineCondition { engine.recoveryEvents.contains("uiRevealDeadlineCheck") }
        XCTAssertFalse(player.isUserSeeking)
        XCTAssertFalse(player.debugHasPendingUserSeekRevealDeadline)
        XCTAssertEqual(
            engine.temporaryAudioSuppressionValues.last, true,
            "Deadline reveal must still wait for the visual release callback before restoring audio")
        player.finishUserSeekVisualReveal()
        XCTAssertEqual(engine.temporaryAudioSuppressionValues.last, false)
    }
    @MainActor func testSeekDeadlineRejectsFreshInvalidFrame() async throws {
        let (player, engine, surface) = try await makePlayerWithPendingSeekDeadline()
        defer {
            withExtendedLifetime(surface) { player.stop() }
            ActivePlaybackCoordinator.shared.stopActivePlayback()
        }
        engine.renderedVideoTime = 5
        try await waitForSeekDeadlineCondition { engine.recoveryEvents.contains("uiRevealDeadlineCheck") }
        XCTAssertTrue(player.isUserSeeking, "The timer itself must never authorize reveal")
        XCTAssertFalse(player.debugHasPendingUserSeekRevealDeadline)
        XCTAssertEqual(engine.temporaryAudioSuppressionValues.last, true)
    }
    @MainActor func testPauseCancelsPendingSeekDeadline() async throws {
        let (player, engine, surface) = try await makePlayerWithPendingSeekDeadline()
        defer {
            withExtendedLifetime(surface) { player.stop() }
            ActivePlaybackCoordinator.shared.stopActivePlayback()
        }
        player.pause()
        XCTAssertFalse(player.debugHasPendingUserSeekRevealDeadline)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(engine.recoveryEvents.contains("uiRevealDeadlineCheck"))
        XCTAssertFalse(player.wantsAutoplay)
    }
    @MainActor func testNewSeekToSameTargetCannotConsumeOldDeadline() async throws {
        let (player, engine, surface) = try await makePlayerWithPendingSeekDeadline()
        defer {
            withExtendedLifetime(surface) { player.stop() }
            ActivePlaybackCoordinator.shared.stopActivePlayback()
        }
        let previousPlayCount = engine.playCallCount
        player.beginUserScrubInteraction()
        player.seekAfterSliderCommit(to: 0.5)
        XCTAssertFalse(player.debugHasPendingUserSeekRevealDeadline)
        try await waitForSeekDeadlineCondition { engine.playCallCount > previousPlayCount }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(engine.recoveryEvents.contains("uiRevealDeadlineCheck"))
        XCTAssertTrue(player.isUserSeeking, "The replacement seek still has only a static frame")
        XCTAssertEqual(engine.temporaryAudioSuppressionValues.last, true)
    }
    @MainActor func testSurfaceDetachCancelsPendingSeekDeadline() async throws {
        let (player, engine, surface) = try await makePlayerWithPendingSeekDeadline()
        defer {
            player.stop()
            ActivePlaybackCoordinator.shared.stopActivePlayback()
        }
        player.detachSurface(surface)
        XCTAssertFalse(player.debugHasPendingUserSeekRevealDeadline)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(engine.recoveryEvents.contains("uiRevealDeadlineCheck"))
    }
    @MainActor func testStopCancelsPendingSeekDeadline() async throws {
        let (player, engine, surface) = try await makePlayerWithPendingSeekDeadline()
        defer {
            withExtendedLifetime(surface) {}
            ActivePlaybackCoordinator.shared.stopActivePlayback()
        }
        player.stop()
        XCTAssertFalse(player.debugHasPendingUserSeekRevealDeadline)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(engine.recoveryEvents.contains("uiRevealDeadlineCheck"))
        XCTAssertFalse(engine.hasMedia)
    }
    @MainActor private func makePlayerWithPendingSeekDeadline() async throws -> (
        PlayerStateViewModel, PlayerLifecycleEngineSpy, VideoSurfaceContainerView
    ) {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Seek deadline recheck", referer: "https://www.bilibili.com",
            engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        engine.snapshotTime = 30
        engine.renderedVideoTime = 30
        engine.requiresRenderedVideoTimeForRecovery = true
        player.beginUserScrubInteraction()
        player.seekAfterSliderCommit(to: 0.5)
        try await waitForSeekDeadlineCondition { engine.playCallCount > 0 }
        engine.snapshotTime = 30.04
        engine.renderedVideoTime = 30.04
        engine.onPlaybackStateChange?(.playing)
        try await waitForSeekDeadlineCondition { player.debugHasPendingUserSeekRevealDeadline }
        // Exclude the periodic fallback so this scenario proves the one-shot callback.
        player.debugSuspendPeriodicPlaybackRefresh()
        return (player, engine, surface)
    }
    @MainActor private func waitForSeekDeadlineCondition(_ predicate: () -> Bool) async throws {
        let timeout = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < timeout {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Seek deadline condition did not become true")
        throw NSError(domain: "SeekDeadlineTest", code: 1)
    }
    @MainActor func testSeekResumeUsesNonDestructiveSurfaceRecoveryWithoutRebind() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.usesNativePlaybackControls = true
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Seek resume without rebind", referer: "https://www.bilibili.com",
            engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: true)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        engine.snapshotTime = 30
        engine.renderedVideoTime = 30
        player.beginUserScrubInteraction()
        player.seekAfterSliderCommit(to: 0.5)
        try await waitForSeekDeadlineCondition { engine.playCallCount > 0 }
        XCTAssertGreaterThan(engine.recoverSurfaceForSeekResumeCallCount, 0)
        XCTAssertEqual(engine.recoverSurfaceCallCount, 0)
        XCTAssertFalse(player.isUserSeeking)
        XCTAssertFalse(player.isBuffering)
        XCTAssertEqual(engine.temporaryAudioSuppressionValues.last, false)
    }
    @MainActor func testNativeSurfaceWatchdogDoesNotReseekWhenPlaybackAdvancesPastTargetWindow() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.usesNativePlaybackControls = true
        let metricsID = UUID().uuidString
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Native surface watchdog progression",
            referer: "https://www.bilibili.com", durationHint: 600, metricsID: metricsID, engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: true)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        engine.onPlaybackStateChange?(.playing)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        engine.snapshotTime = 12
        player.beginUserScrubInteraction()
        player.seekAfterSliderCommit(to: 0.5)
        try await waitForSeekDeadlineCondition { engine.playCallCount > 0 }
        // Simulate real 1.2s timer tick beyond the old +/-0.5s reveal window
        // without a UIKit surface snapshot image on AVPlayerViewController.
        engine.surfaceSnapshotImage = nil
        engine.renderedVideoTime = nil
        engine.snapshotTime = 301.2
        engine.onPlaybackStateChange?(.playing)
        try await waitForSeekDeadlineCondition {
            PlayerPerformanceStore.shared.session(for: metricsID)?.seekRecoveryMessage?.contains("recovered=true")
                == true
        }
        XCTAssertEqual(engine.seekCallCount, 0)
        XCTAssertEqual(engine.recoverSurfaceCallCount, 0)
    }
    @MainActor func testLiveScrubPreviewDispatchesBufferedKeyframesAndCancelsOnCommit() async throws {
        let coordinator = ActivePlaybackCoordinator.shared
        coordinator.stopActivePlayback()
        let engine = PlayerLifecycleEngineSpy(isPlaying: true)
        engine.usesNativePlaybackControls = true
        engine.bufferedTimeCheckHandler = { $0 < 30 }
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Live keyframe scrub", referer: "https://www.bilibili.com",
            engine: engine)
        let surface = VideoSurfaceContainerView()
        player.attachSurface(surface, prefersNativePlaybackControls: true)
        coordinator.activate(player)
        player.setPlaybackIntent(true)
        engine.onFirstFrame?(12)
        engine.onPlaybackStateChange?(.playing)
        defer {
            player.stop()
            coordinator.stopActivePlayback()
        }
        player.beginUserScrubInteraction()
        player.updateLiveScrubPreview(toProgress: 0.25, horizontalVelocity: 120)
        XCTAssertEqual(engine.liveScrubPreviewProgresses, [0.25])
        player.updateLiveScrubPreview(toProgress: 0.85, horizontalVelocity: 320)
        player.seekAfterSliderCommit(to: 0.85)
        try await Task.sleep(nanoseconds: 140_000_000)
        XCTAssertEqual(engine.liveScrubPreviewProgresses, [0.25])
    }
    private func makeUserDefaults() -> UserDefaults {
        let suiteName = "cc.bili.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        addTeardownBlock { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }
        return defaults
    }
}

@MainActor final class PlayerLifecycleEngineSpy: PlayerRenderingEngine {
    var hasMedia = true
    var needsMediaRecovery = false
    var isVideoSurfaceSuspendedForBackgroundPlayback = false
    var isCurrentVideoSurfaceHealthyForDisplay = true
    var playbackErrorMessage: String?
    var lastFailureReason: HLSBridgeFailureReason?
    var supportsPictureInPicture = false
    var isPictureInPictureActive = false
    var isExternalPlaybackActive = false
    var usesNativePlaybackControls = false
    var diagnostics = PlayerEngineDiagnostics.empty
    var presentationSize = CGSize(width: 1920, height: 1080)
    var volume: Float = 1
    var isMuted = false
    var onPlaybackStateChange: (@MainActor (PlayerEnginePlaybackState) -> Void)?
    var onPlaybackIntentChange: (@MainActor (Bool) -> Void)?
    var onLoadingProgressChange: (@MainActor (Double) -> Void)?
    var onFirstFrame: (@MainActor (TimeInterval) -> Void)?
    var onExternalPlaybackActiveChange: (@MainActor (Bool) -> Void)?
    #if DEBUG
        private(set) var recoveryEvents: [String] = []
        func debugRecoveryEvent(_ name: String, fields: [String: String]) { recoveryEvents.append(name) }
    #endif
    private var isPlaying: Bool
    var snapshotTime: TimeInterval = 12
    var snapshotBufferObservationAvailable = false
    var snapshotBufferedRanges = [PlayerBufferedRange(start: 0, end: 60)]
    var bufferedRangesAfterSeek: [PlayerBufferedRange]?
    var renderedVideoTime: TimeInterval?
    var requiresRenderedVideoTimeForRecovery = false
    var videoOutputRefreshResult = true
    var pausedPlaybackWarmResult = true
    var playerItemRecoveryResult: TimeInterval? = 12
    var videoFrameImage, surfaceSnapshotImage: UIImage?
    private(set) var videoFrameImageReadCount = 0
    private(set) var surfaceSnapshotImageReadCount = 0
    private(set) var pauseCallCount = 0
    private(set) var stopCallCount = 0
    private(set) var scrubPauseCallCount = 0
    var interactiveSeekHandler: (@MainActor (Double, TimeInterval?) async -> TimeInterval?)?
    private(set) var backgroundPauseCallCount = 0
    private(set) var playCallCount = 0
    private(set) var recoverSurfaceCallCount = 0
    private(set) var recoverSurfaceForSeekResumeCallCount = 0
    private(set) var liveScrubPreviewProgresses: [Double] = []
    var bufferedTimeCheckHandler: ((TimeInterval) -> Bool)?
    private(set) var videoOutputRefreshCallCount = 0
    private(set) var pausedPlaybackWarmCallCount = 0
    private(set) var playerItemRecoveryCallCount = 0
    private(set) var lastPlayerItemRecoveryTime: TimeInterval?
    private(set) var prepareCallCount = 0
    private(set) var seekCallCount = 0
    private(set) var lastSeekTime: TimeInterval?
    private(set) var temporaryAudioSuppressionValues: [Bool] = []
    private(set) var pictureInPictureEnabledValues: [Bool] = []
    private(set) var backgroundPlaybackEnabledValues: [Bool] = []
    private(set) var stopPictureInPictureCallCount = 0
    var switchToExternalDirectStreamResult = true
    private(set) var switchedExternalDirectStreamURLs: [URL] = []
    private(set) var switchedExternalDirectStreamHeaders: [[String: String]] = []
    private(set) var externalPlaybackAllowedValues: [Bool] = []
    init(isPlaying: Bool) { self.isPlaying = isPlaying }
    func attachSurface(_: UIView) {}
    func detachSurface(_: UIView) {}
    func refreshSurfaceLayout() {}
    func recoverSurface() { recoverSurfaceCallCount += 1 }
    func recoverSurfaceForSeekResume() { recoverSurfaceForSeekResumeCallCount += 1 }
    func scrubLivePreview(toProgress progress: Double, duration _: TimeInterval?) {
        liveScrubPreviewProgresses.append(progress)
    }
    func isTimeBuffered(_ time: TimeInterval) -> Bool {
        if let bufferedTimeCheckHandler { return bufferedTimeCheckHandler(time) }
        return snapshotBufferedRanges.contains { time >= $0.start && time <= $0.end }
    }
    func refreshVideoOutputForPlaybackRecovery() -> Bool {
        videoOutputRefreshCallCount += 1
        recoverSurface()
        return videoOutputRefreshResult
    }
    func rebuildPlayerItemForPlaybackRecovery(at time: TimeInterval) -> TimeInterval? {
        playerItemRecoveryCallCount += 1
        lastPlayerItemRecoveryTime = time
        return playerItemRecoveryResult
    }
    func warmPausedPlaybackForRecovery() -> Bool {
        pausedPlaybackWarmCallCount += 1
        return pausedPlaybackWarmResult
    }
    func setViewModel(_: PlayerStateViewModel?) {}
    func setVideoGravity(_: AVLayerVideoGravity) {}
    func setContentOverlay(_: AnyView?) {}
    func setDanmakuControls(isEnabled _: Bool, onToggle _: (() -> Void)?, onShowSettings _: (() -> Void)?) {}
    func setQualityControls(_: PlayerQualityControls?) {}
    func setExternalPlaybackAllowed(_ allowed: Bool) {
        externalPlaybackAllowedValues.append(allowed)
        if !allowed {
            isExternalPlaybackActive = false
            onExternalPlaybackActiveChange?(false)
        }
    }
    @discardableResult func switchToExternalDirectStream(url: URL, headers: [String: String]) -> Bool {
        switchedExternalDirectStreamURLs.append(url)
        switchedExternalDirectStreamHeaders.append(headers)
        return switchToExternalDirectStreamResult
    }
    func attachNativePlaybackController(_: AVPlayerViewController) {}
    func detachNativePlaybackController(_: AVPlayerViewController) {}
    func prepare(source _: PlayerStreamSource) async throws {
        prepareCallCount += 1
        hasMedia = true
    }
    func play() {
        playCallCount += 1
        isPlaying = true
        onPlaybackIntentChange?(true)
        onPlaybackStateChange?(.playing)
    }
    func pause() {
        pauseCallCount += 1
        isPlaying = false
        onPlaybackIntentChange?(false)
        onPlaybackStateChange?(.paused)
    }
    func pauseForUserScrub() {
        scrubPauseCallCount += 1
        isPlaying = false
    }
    func pauseForAppBackground() {
        backgroundPauseCallCount += 1
        isPlaying = false
        onPlaybackIntentChange?(false)
        onPlaybackStateChange?(.paused)
    }
    func pauseForNavigation() { pause() }
    func suspendForNavigation() { pause() }
    func stop() {
        stopCallCount += 1
        hasMedia = false
        isPlaying = false
    }
    func setPlaybackRate(_: Double) {}
    func setPreferredPeakBitRate(_: Double?) {}
    func setVolume(_ volume: Float) { self.volume = volume }
    func setMuted(_ isMuted: Bool) { self.isMuted = isMuted }
    func setTemporaryAudioSuppressed(_ isSuppressed: Bool) { temporaryAudioSuppressionValues.append(isSuppressed) }
    func setPictureInPictureEnabled(_ isEnabled: Bool) { pictureInPictureEnabledValues.append(isEnabled) }
    func setBackgroundPlaybackEnabled(_ isEnabled: Bool) { backgroundPlaybackEnabledValues.append(isEnabled) }
    func seek(toTime time: TimeInterval) -> TimeInterval? {
        seekCallCount += 1
        lastSeekTime = time
        return time
    }
    func seekToLiveEdge() -> TimeInterval? { nil }
    func seek(toProgress progress: Double, duration: TimeInterval?) -> TimeInterval? {
        guard let duration else { return nil }
        if let bufferedRangesAfterSeek { snapshotBufferedRanges = bufferedRangesAfterSeek }
        return min(max(progress, 0), 1) * duration
    }
    func seek(by interval: TimeInterval, from currentTime: TimeInterval, duration _: TimeInterval?) -> TimeInterval? {
        max(currentTime + interval, 0)
    }
    func seekAfterUserScrub(toProgress progress: Double, duration: TimeInterval?) async -> TimeInterval? {
        if let interactiveSeekHandler { return await interactiveSeekHandler(progress, duration) }
        return seek(toProgress: progress, duration: duration)
    }
    func snapshot(durationHint: TimeInterval?) -> PlayerPlaybackSnapshot {
        PlayerPlaybackSnapshot(
            currentTime: snapshotTime, renderedVideoTime: renderedVideoTime,
            requiresRenderedVideoTimeForRecovery: requiresRenderedVideoTimeForRecovery, duration: durationHint ?? 60,
            isPlaying: isPlaying, isSeekable: true, bufferedRanges: snapshotBufferedRanges,
            bufferObservationAvailable: snapshotBufferObservationAvailable)
    }
    func recoveryBufferSnapshot() -> PlayerPlaybackSnapshot? { snapshot(durationHint: nil) }
    func currentVideoFrameImage() -> UIImage? {
        videoFrameImageReadCount += 1
        return videoFrameImage
    }
    func currentRenderedVideoTime() -> TimeInterval? { renderedVideoTime }
    func currentSurfaceSnapshotImage() -> UIImage? {
        surfaceSnapshotImageReadCount += 1
        return surfaceSnapshotImage
    }
    func pictureInPictureContentSource() -> AVPictureInPictureController.ContentSource? { nil }
    func togglePictureInPicture() {}
    func stopPictureInPictureIfNeeded() {
        stopPictureInPictureCallCount += 1
        isPictureInPictureActive = false
    }
    func invalidatePictureInPicturePlaybackState() {}
}

private struct ScrubButtonRowUIKitProbe: UIViewRepresentable {
    let identifier: String
    func makeUIView(context _: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.accessibilityIdentifier = identifier
        return button
    }
    func updateUIView(_ uiView: UIButton, context _: Context) { uiView.accessibilityIdentifier = identifier }
}
