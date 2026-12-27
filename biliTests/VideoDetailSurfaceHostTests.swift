import AVFoundation
import AVKit
import Combine
import QuartzCore
import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class VideoDetailSurfaceHostTests: XCTestCase {
    // A deterministic local-media probe. This measures layout work, not the
    // duration of a system rotation animation or visible black-frame duration.
    func testProductionSurfaceAcrossTwentyGeometryCycles() async throws {
        let mediaURL = try await makeLocalVideo()
        defer { try? FileManager.default.removeItem(at: mediaURL) }
        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: mediaURL, audioURL: nil, title: "Surface probe", referer: "https://www.bilibili.com",
            engine: engine)
        try await engine.prepare(
            source: PlayerStreamSource(
                metricsID: UUID().uuidString, videoURL: mediaURL, audioURL: nil, videoStream: nil, audioStream: nil,
                alternateVideoRenditions: [], referer: "https://www.bilibili.com", httpHeaders: [:],
                title: "Surface probe", durationHint: 20, isLiveStream: false, isLiveHLS: false, liveHLSFormat: nil,
                resumeTime: 0, dynamicRange: .sdr, cdnPreference: .automatic))
        var attaches = 0
        var detaches = 0
        player.onVideoDetailPlaybackDiagnosticSurfaceEvent = { event in
            switch event {
            case .attached: attaches += 1
            case .detached: detaches += 1
            }
        }
        let host = DirectUIKitPlayerSurfaceHostView(
            viewModel: player, isPictureInPictureEnabled: false, prefersNativePlaybackSurface: false)
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let previousWindow = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .first { $0.isKeyWindow }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = parent
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        parent.view.addSubview(host)
        host.frame = CGRect(x: 0, y: 0, width: 402, height: 226)
        host.refreshLayoutImmediately()
        try await Task.sleep(for: .milliseconds(100))
        let surface = try XCTUnwrap(findSurface(in: host))
        let surfaceID = ObjectIdentifier(surface)
        let playerID = try XCTUnwrap(player.debugAVPlayerIdentity)
        let itemID = try XCTUnwrap(player.debugAVPlayerItemIdentity)
        let initialAttaches = attaches
        let initialDetaches = detaches
        var immediateCorrect = 0
        var passiveImmediateCorrect = 0
        var elapsed = 0.0
        for cycle in 0..<20 {
            if cycle == 0 { engine.play() }
            if cycle == 7 { _ = engine.seek(toTime: 5) }
            if cycle == 10 { engine.pause() }
            for size in [CGSize(width: 874, height: 402), CGSize(width: 402, height: 226)] {
                let start = CACurrentMediaTime()
                host.frame.size = size
                host.layoutIfNeeded()
                if layerMatchesSurface(surface, size: size) { passiveImmediateCorrect += 1 }
                host.refreshLayoutImmediately()
                elapsed += (CACurrentMediaTime() - start) * 1_000
                if layerMatchesSurface(surface, size: size) { immediateCorrect += 1 }
                // Bound the wait so any delayed layout regression is reported.
                let layoutDeadline = ContinuousClock.now + .milliseconds(500)
                while !layerMatchesSurface(surface, size: size), ContinuousClock.now < layoutDeadline {
                    try await Task.sleep(for: .milliseconds(5))
                }
                XCTAssertTrue(
                    layerMatchesSurface(surface, size: size),
                    "expected=\(size) surface=\(surface.bounds) drawable=\(surface.drawableView.bounds) layers=\(surface.drawableView.layer.sublayers ?? [])"
                )
                XCTAssertEqual(ObjectIdentifier(try XCTUnwrap(findSurface(in: host))), surfaceID)
                XCTAssertEqual(player.debugAVPlayerIdentity, playerID)
                XCTAssertEqual(player.debugAVPlayerItemIdentity, itemID)
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        XCTAssertEqual(passiveImmediateCorrect, 40)
        XCTAssertEqual(attaches, initialAttaches)
        XCTAssertEqual(detaches, initialDetaches)
        XCTAssertEqual(parent.children.count, 0)
        let result =
            "SurfaceHostProbe geometryUpdates=40 immediateCorrect=\(immediateCorrect) passiveImmediateCorrect=\(passiveImmediateCorrect) synchronousLayoutTotalMs=\(elapsed) children=\(parent.children.count) rotationAttach=\(attaches - initialAttaches) rotationDetach=\(detaches - initialDetaches) itemStable=true decodedFrames=unavailable"
        print(result)
        let attachment = XCTAttachment(string: result)
        attachment.name = "Production surface probe"
        attachment.lifetime = .keepAlways
        add(attachment)
        host.tearDown()
        host.tearDown()
        XCTAssertNil(findSurface(in: host))
        XCTAssertTrue(parent.children.isEmpty)
        player.stop()
    }
    func testPortraitSwipeKeepsTheNextVideoBoundAfterOldPlayerCleanup() async throws {
        let url = try await makeLocalVideo()
        defer { try? FileManager.default.removeItem(at: url) }
        let oldEngine = AVPlayerHLSBridgeEngine()
        let old = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "A", referer: "https://www.bilibili.com", engine: oldEngine)
        let nextEngine = AVPlayerHLSBridgeEngine()
        let next = PlayerStateViewModel(
            videoURL: url, audioURL: nil, title: "B", referer: "https://www.bilibili.com", engine: nextEngine)
        let host = DirectUIKitPlayerSurfaceHostView(
            viewModel: old, isPictureInPictureEnabled: false, prefersNativePlaybackSurface: true)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let parent = UIViewController()
        window.rootViewController = parent
        window.makeKeyAndVisible()
        parent.view.addSubview(host)
        host.frame = parent.view.bounds
        host.layoutIfNeeded()
        defer {
            host.tearDown()
            old.stop()
            next.stop()
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        let controller = host.nativePlayerViewController
        let previous = try XCTUnwrap(controller.player)
        // A portrait switch stops the old model before the new stream finishes loading.
        old.stop()
        XCTAssertNil(controller.player)
        try await nextEngine.prepare(
            source: PlayerStreamSource(
                metricsID: UUID().uuidString, videoURL: url, audioURL: nil, videoStream: nil, audioStream: nil,
                alternateVideoRenditions: [], referer: "https://www.bilibili.com", httpHeaders: [:],
                title: "B", durationHint: 20, isLiveStream: false, isLiveHLS: false, liveHLSFormat: nil,
                resumeTime: 0, dynamicRange: .sdr, cdnPreference: .automatic))
        host.setPlayerViewModel(next)
        XCTAssertTrue(controller === host.nativePlayerViewController)
        let replacement = try XCTUnwrap(controller.player)
        let item = try XCTUnwrap(replacement.currentItem)
        XCTAssertFalse(previous === replacement)
        // Deterministically replay the main-actor stop queued by PlayerStateViewModel.deinit.
        await Task { @MainActor in oldEngine.stop() }.value
        XCTAssertTrue(controller.player === replacement)
        XCTAssertTrue(controller.player?.currentItem === item)
        let surface = try XCTUnwrap(findSurface(in: host))
        XCTAssertTrue(surface.isBound(to: next))
        let deadline = ContinuousClock.now + .seconds(15)
        while !controller.isReadyForDisplay && controller.player === replacement && item.status != .failed
            && ContinuousClock.now < deadline
        {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(controller.view.window === window)
        XCTAssertTrue(controller.player === replacement)
        XCTAssertTrue(controller.isReadyForDisplay, "AVKit should have a frame ready from the new local video")
        next.stop()
        XCTAssertNil(controller.player)
    }

    func testNativeSurfaceIgnoresStaleDetachStopAndMigration() throws {
        let controller = AVPlayerViewController()
        let active = AVPlayerHLSBridgeEngine()
        defer { active.stop() }
        enum Cleanup: CaseIterable { case detach, stop, move }
        for phase in Cleanup.allCases {
            let old = AVPlayerHLSBridgeEngine()
            old.attachNativePlaybackController(controller)
            active.attachNativePlaybackController(controller)
            let expected = try XCTUnwrap(controller.player)
            switch phase {
            case .detach: old.detachNativePlaybackController(controller)
            case .stop: old.stop()
            case .move: old.attachNativePlaybackController(AVPlayerViewController())
            }
            XCTAssertTrue(controller.player === expected, "Stale cleanup phase \(phase)")
            old.stop()
            XCTAssertTrue(controller.player === expected)
        }
        active.detachNativePlaybackController(controller)
        XCTAssertNil(controller.player)
    }

    func testDirectSurfaceRebindAndIdempotentTeardown() throws {
        let first = makePlayer()
        let second = makePlayer()
        let host = DirectUIKitPlayerSurfaceHostView(viewModel: first, isPictureInPictureEnabled: false)
        let original = try XCTUnwrap(findSurface(in: host))
        host.setPlayerViewModel(first)
        XCTAssertTrue(original.isBound(to: first))
        host.setPlayerViewModel(second)
        XCTAssertTrue(original.isBound(to: second))
        XCTAssertTrue(findSurface(in: host) === original)
        host.tearDown()
        host.tearDown()
        host.setPlayerViewModel(first)
        XCTAssertNil(findSurface(in: host))
        first.stop()
        second.stop()
    }
    func testSynchronousBoundsRefreshCancelsPendingDeferredRefresh() async throws {
        let player = makePlayer()
        let host = DirectUIKitPlayerSurfaceHostView(viewModel: player, isPictureInPictureEnabled: false)
        defer {
            host.tearDown()
            player.stop()
        }
        host.frame = CGRect(x: 0, y: 0, width: 402, height: 226)
        host.setNeedsLayout()
        host.layoutIfNeeded()
        let surface = try XCTUnwrap(findSurface(in: host))
        let refreshCountAfterSynchronousLayout = surface.debugBoundSurfaceLayoutRefreshCount
        XCTAssertGreaterThan(refreshCountAfterSynchronousLayout, 0)
        try await Task.sleep(for: .milliseconds(25))
        XCTAssertEqual(
            surface.debugBoundSurfaceLayoutRefreshCount, refreshCountAfterSynchronousLayout,
            "A synchronous bounds refresh should satisfy and cancel the pending deferred refresh.")
    }
    func testShellKeepsOverlayIdentityAndReleasesProductionHost() async throws {
        let dependencies = AppDependencies()
        let store = dependencies.libraryStore
        let video = try JSONDecoder.bili.decode(
            VideoItem.self, from: Data(#"{"bvid":"BVSurfaceProbe","title":"Surface probe","cid":1}"#.utf8))
        let detail = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: store, sessionStore: dependencies.sessionStore,
            sponsorBlockService: dependencies.sponsorBlockService)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(store)
        let player = makePlayer()
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        weak var releasedHost: VideoDetailShellSurfaceHost?
        do {
            let host = VideoDetailShellSurfaceHost(
                playerViewModel: player, detailViewModel: detail, dependencies: dependencies, runtimeSettings: runtime,
                rotationCoordinator: PlaybackRotationCoordinator(), onShowMoreControls: { _ in },
                onDismissMoreControls: {}, onRequestFullscreen: {}, onExitFullscreen: {}, onToggleDanmaku: {},
                onShowDanmakuSettings: {})
            releasedHost = host
            parent.view.addSubview(host)
            host.attach(to: parent)
            XCTAssertEqual(parent.children.count, 1)
            let overlay = try XCTUnwrap(parent.children.last)
            for size in [
                CGSize(width: 402, height: 226), CGSize(width: 874, height: 402), CGSize(width: 402, height: 54),
            ] {
                host.frame.size = size
                host.refreshLayoutImmediately()
                XCTAssertTrue(parent.children.contains { $0 === overlay })
                XCTAssertEqual(overlay.view.frame, host.bounds)
            }
            host.tearDown()
            host.tearDown()
            host.removeFromSuperview()
            XCTAssertTrue(parent.children.isEmpty)
        }
        await Task.yield()
        XCTAssertNil(releasedHost)
        player.stop()
    }
    func testQualityTransitionFrameCoversRebindAndTracksGeometry() async throws {
        let dependencies = AppDependencies()
        let store = dependencies.libraryStore
        let detail = try makeDetail(dependencies: dependencies)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(store)
        let first = makePlayer()
        let second = makePlayer()
        first.setPlaybackIntent(false)
        second.setPlaybackIntent(false)
        let host = makeShellHost(player: first, detail: detail, dependencies: dependencies, runtime: runtime)
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = parent
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        parent.view.addSubview(host)
        host.attach(to: parent)
        defer {
            host.tearDown()
            host.removeFromSuperview()
            first.stop()
            second.stop()
        }
        host.frame.size = CGSize(width: 402, height: 226)
        host.refreshLayoutImmediately()
        let surfaceDeadline = ContinuousClock.now + .seconds(2)
        while findSurface(in: host)?.isBound(to: first) != true, ContinuousClock.now < surfaceDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let surface = try XCTUnwrap(findSurface(in: host))
        XCTAssertTrue(surface.isBound(to: first))
        let content = host.pausedHeaderContentContainerForTesting
        let imageView = try XCTUnwrap(content.subviews.compactMap { $0 as? UIImageView }.first)
        XCTAssertTrue(imageView.isHidden)
        let snapshot = makeTransitionSnapshot(color: .red)
        detail.playerIdentityRenderStore.update(
            .init(playerViewModel: second, transitionSnapshot: snapshot, transitionPlayerOpacity: 1))
        // A synchronous publication must cover the old drawable BEFORE rebind.
        XCTAssertFalse(imageView.isHidden)
        XCTAssertTrue(imageView.image === snapshot.image)
        XCTAssertTrue(surface.isBound(to: first))
        XCTAssertTrue(content.subviews[1] === imageView)
        XCTAssertFalse(imageView.isUserInteractionEnabled)
        XCTAssertTrue(imageView.accessibilityElementsHidden)
        host.setPlayerViewModel(second)
        for size in [CGSize(width: 874, height: 402), CGSize(width: 402, height: 54)] {
            host.frame.size = size
            host.refreshLayoutImmediately()
            XCTAssertEqual(imageView.frame, host.bounds)
            XCTAssertFalse(imageView.isHidden)
            XCTAssertTrue(imageView.image === snapshot.image)
        }
        host.setVideoGravity(.resizeAspectFill)
        XCTAssertEqual(imageView.contentMode, .scaleAspectFill)
        host.setVideoGravity(.resizeAspect)
        XCTAssertEqual(imageView.contentMode, .scaleAspectFit)
        let nextSnapshot = makeTransitionSnapshot(color: .blue)
        detail.playerIdentityRenderStore.update(
            .init(playerViewModel: second, transitionSnapshot: nextSnapshot, transitionPlayerOpacity: 1))
        XCTAssertTrue(imageView.image === nextSnapshot.image)
        detail.playerIdentityRenderStore.update(.init(playerViewModel: second))
        XCTAssertTrue(imageView.isHidden)
        XCTAssertNil(imageView.image)
        // An unavailable image must never introduce an opaque black mask.
        detail.playerIdentityRenderStore.update(.init(playerViewModel: second, transitionPlayerOpacity: 1))
        XCTAssertTrue(imageView.isHidden)
        host.tearDown()
        detail.playerIdentityRenderStore.update(
            .init(playerViewModel: second, transitionSnapshot: nextSnapshot, transitionPlayerOpacity: 1))
        XCTAssertNil(imageView.image)
        XCTAssertNil(imageView.superview)
        detail.playerIdentityRenderStore.update(.init())
    }
    func testQualityTransitionReleaseIgnoresStaleFirstFrameDuringRapidReplacement() async throws {
        let dependencies = AppDependencies()
        let detail = try makeDetail(dependencies: dependencies)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        let first = makePlayer()
        let second = makePlayer()
        let third = makePlayer()
        for player in [first, second, third] {
            player.setPlaybackIntent(false)
            detail.configureStablePlayerStartupCallbacks(player)
        }
        let host = makeShellHost(player: first, detail: detail, dependencies: dependencies, runtime: runtime)
        defer {
            host.tearDown()
            detail.clearPlaybackTransitionPlayer()
            first.stop()
            second.stop()
            third.stop()
        }
        let imageView = try XCTUnwrap(
            host.pausedHeaderContentContainerForTesting.subviews.compactMap { $0 as? UIImageView }.first)
        // Inject the captured-frame stage without mutating the player's private
        // decoder readiness. This test covers release callbacks and cancellation.
        detail.playbackTransitionPlayerViewModel = first
        detail.playbackTransitionSnapshot = makeTransitionSnapshot(color: .red)
        detail.playbackTransitionOpacity = 1
        detail.stablePlayerViewModel = second
        detail.syncPlayerIdentityRenderStore()
        detail.releasePlaybackTransitionPlayer(after: VideoDetailViewModel.playbackTransitionMaximumRetainNanoseconds)
        host.setPlayerViewModel(second)
        first.onFirstFramePresented?()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(imageView.isHidden, "The outgoing player's callback must not release the new transition.")
        second.onFirstFramePresented?()
        // Replace again while that first-frame release is still pending.
        detail.clearPlaybackTransitionPlayer()
        detail.playbackTransitionPlayerViewModel = second
        let blueSnapshot = makeTransitionSnapshot(color: .blue)
        detail.playbackTransitionSnapshot = blueSnapshot
        detail.playbackTransitionOpacity = 1
        detail.stablePlayerViewModel = third
        detail.syncPlayerIdentityRenderStore()
        detail.releasePlaybackTransitionPlayer(after: VideoDetailViewModel.playbackTransitionMaximumRetainNanoseconds)
        host.setPlayerViewModel(third)
        second.onFirstFramePresented?()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(imageView.isHidden)
        XCTAssertTrue(imageView.image === blueSnapshot.image)
        third.onFirstFramePresented?()
        let releaseDeadline = ContinuousClock.now + .seconds(2)
        while detail.playbackTransitionPlayerViewModel != nil, ContinuousClock.now < releaseDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(detail.playbackTransitionPlayerViewModel)
        XCTAssertTrue(imageView.isHidden)
        XCTAssertNil(imageView.image)
        XCTAssertTrue(second.isTerminated)
        XCTAssertFalse(third.isTerminated)
    }
    func testPlayerLayerFrameResyncsAfterStaleCoordinatorWrite() async throws {
        let player = makePlayer()
        let surface = VideoSurfaceContainerView()
        surface.configureBoundsRefresh(for: player)
        surface.setPlayerViewModel(player, prefersNativePlaybackControls: false)
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        defer {
            surface.detachPlayerSurface()
            player.stop()
        }
        surface.frame = CGRect(x: 0, y: 0, width: 402, height: 226)
        surface.setNeedsLayout()
        surface.layoutIfNeeded()
        let layer = try XCTUnwrap(surface.drawableView.layer.sublayers?.compactMap { $0 as? AVPlayerLayer }.first)
        XCTAssertEqual(layer.frame.size, CGSize(width: 402, height: 226))
        surface.frame.size = CGSize(width: 874, height: 402)
        surface.setNeedsLayout()
        surface.layoutIfNeeded()
        let resizeDeadline = ContinuousClock.now + .seconds(2)
        while layer.frame.size != surface.drawableView.bounds.size, ContinuousClock.now < resizeDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(layer.frame.size, CGSize(width: 874, height: 402))
        // Let any pending deferred refresh drain before injecting the stale frame.
        try await Task.sleep(for: .milliseconds(30))
        // Simulate a coordinator write that landed on the pre-rotation geometry:
        // bounds are already final, so no bounds-change callback will fire again.
        layer.frame = CGRect(x: 0, y: 0, width: 402, height: 226)
        surface.setNeedsLayout()
        surface.layoutIfNeeded()
        XCTAssertEqual(
            layer.frame, CGRect(origin: .zero, size: surface.drawableView.bounds.size),
            "Every surface layout pass must resync stale AVPlayerLayer frames without waiting for a coordinator callback."
        )
    }
    func testShellHostReconcilesSwappedFullscreenBoundsOnlyAfterTransition() async throws {
        let dependencies = AppDependencies()
        let detail = try makeDetail(dependencies: dependencies)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        let player = makePlayer()
        let coordinator = PlaybackRotationCoordinator()
        let host = makeShellHost(
            player: player, detail: detail, dependencies: dependencies, runtime: runtime,
            rotationCoordinator: coordinator)
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = parent
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        parent.view.addSubview(host)
        host.attach(to: parent)
        defer {
            host.tearDown()
            host.removeFromSuperview()
            player.stop()
        }
        let windowSize = window.bounds.size
        XCTAssertNotEqual(windowSize.width, windowSize.height, "Probe needs a non-square window.")
        let staleSize = CGSize(width: windowSize.height, height: windowSize.width)
        // SwiftUI proposal lagged behind the rotation: host keeps the swapped size.
        host.frame = CGRect(origin: .zero, size: staleSize)
        coordinator.beginSystemTransition(toLandscape: true)
        host.setNeedsLayout()
        host.layoutIfNeeded()
        XCTAssertEqual(
            host.bounds.size, staleSize, "Reconciliation must not interrupt an in-flight rotation transition.")
        _ = coordinator.finishSystemTransition(toLandscape: true, currentOrientation: .landscapeRight)
        let reconcileDeadline = ContinuousClock.now + .seconds(2)
        while host.bounds.size != windowSize, ContinuousClock.now < reconcileDeadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(
            host.frame, CGRect(origin: .zero, size: windowSize),
            "After the transition ends the host must reconcile to the real window bounds.")
        // A stale proposal re-applied after the transition is corrected by the
        // next layout pass alone, without another transition event.
        host.frame.size = staleSize
        host.setNeedsLayout()
        host.layoutIfNeeded()
        XCTAssertEqual(host.bounds.size, windowSize)
        // Inline player sizes never satisfy the swapped-size criterion.
        let inlineSize = CGSize(width: windowSize.width, height: 226)
        host.frame.size = inlineSize
        host.setNeedsLayout()
        host.layoutIfNeeded()
        XCTAssertEqual(
            host.bounds.size, inlineSize, "Inline layout must not be rewritten by the fullscreen reconciliation.")
        host.frame.size = windowSize
        host.setNeedsLayout()
        host.layoutIfNeeded()
        XCTAssertEqual(host.bounds.size, windowSize)
    }
    func testPortraitFullscreenConstrainsControlsAndDanmakuToCenteredNineSixteenArea() async throws {
        // Use a fixed canvas for the picture and danmaku bounds independently of the
        // simulator's window size (the runner may be on a Duo cover display).
        let portraitBounds = CGRect(x: 0, y: 0, width: 440, height: 956)
        let pictureHeight = portraitBounds.width * 16.0 / 9.0
        let pictureMinY = (portraitBounds.height - pictureHeight) / 2
        let pictureMaxY = portraitBounds.height - pictureMinY
        let fixedPicture = DanmakuVideoViewport.aspectFit(in: portraitBounds, aspectRatio: 9.0 / 16.0)
        XCTAssertEqual(fixedPicture.minY, pictureMinY, accuracy: 0.01)
        XCTAssertEqual(fixedPicture.maxY, pictureMaxY, accuracy: 0.01)
        let fixedInsets = DanmakuVideoViewport.fullscreenContentInsets(
            in: portraitBounds.size, videoAspectRatio: 9.0 / 16.0, isPortraitFullscreen: true)
        XCTAssertEqual(fixedInsets.top, pictureMinY, accuracy: 0.01)
        XCTAssertEqual(fixedInsets.bottom, portraitBounds.height - pictureMaxY, accuracy: 0.01)
        let fixedRenderer = DanmakuSynchronizedLayerView(frame: portraitBounds)
        fixedRenderer.apply(configuration: DanmakuOverlayConfiguration(
            items: [], itemsRevision: 1, currentTime: 0, isPlaying: false, playbackRate: 1,
            isEnabled: true, hasPresentedPlayback: true, isLoadShedding: false,
            settings: DanmakuSettings(
                hidesInPortrait: false,
                danmakuKit: DanmakuKitRenderSettings(displayArea: .full, allowsDanmakuOverlap: true)),
            topInset: 8, bottomInset: 84, videoAspectRatio: 9.0 / 16.0))
        let fixedDanmaku = try XCTUnwrap(fixedRenderer.debugContentFrame)
        XCTAssertGreaterThanOrEqual(fixedDanmaku.minY, pictureMinY + 7.5)
        XCTAssertLessThanOrEqual(fixedDanmaku.maxY, pictureMaxY - 83.5)
        XCTAssertEqual(fixedDanmaku.height, pictureHeight - 92, accuracy: 0.5)

        let dependencies = AppDependencies()
        let detail = try makeDetail(dependencies: dependencies)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        let player = makePlayer()
        let coordinator = PlaybackRotationCoordinator()
        coordinator.activate(isLandscape: false)
        let host = makeShellHost(
            player: player, detail: detail, dependencies: dependencies, runtime: runtime,
            rotationCoordinator: coordinator)
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = parent
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        parent.view.frame = window.bounds
        parent.view.addSubview(host)
        host.attach(to: parent)
        defer {
            host.tearDown()
            host.removeFromSuperview()
            player.stop()
        }
        host.frame = window.bounds
        host.setVideoAspectRatio(9.0 / 16.0)
        coordinator.setPortraitFullscreen(true)
        host.setNeedsLayout()
        host.layoutIfNeeded()
        // Rotation hides controls before the new layout is ready. Reveal the current controls
        // after that asynchronous rotation update has been delivered.
        try await Task.sleep(for: .milliseconds(100))
        host.revealPlaybackControlsForTesting()
        let picture = DanmakuVideoViewport.aspectFit(in: host.bounds, aspectRatio: 9.0 / 16.0)
        XCTAssertGreaterThan(picture.width, 1)
        XCTAssertGreaterThan(picture.height, 1)
        let deadline = ContinuousClock.now + .seconds(3)
        var sendButtonFrame, danmakuContentFrame: CGRect?
        while ContinuousClock.now < deadline {
            host.setNeedsLayout()
            host.layoutIfNeeded()
            if let sendButton = findView(withIdentifier: "ui.player.danmaku.send", in: host) {
                let converted = sendButton.convert(sendButton.bounds, to: host)
                if converted.height > 1 { sendButtonFrame = converted }
            }
            if let danmakuHost = findDanmakuHost(in: host) {
                if let syncView = danmakuHost.subviews.first as? DanmakuSynchronizedLayerView,
                    let contentFrame = syncView.debugContentFrame, contentFrame.height > 1
                {
                    danmakuContentFrame = syncView.convert(contentFrame, to: host)
                }
            }
            if sendButtonFrame != nil, danmakuContentFrame != nil { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        let buttonFrame = try XCTUnwrap(
            sendButtonFrame, "The portrait fullscreen bottom control must be mounted."
        )
        XCTAssertTrue(picture.contains(buttonFrame), "Controls must remain inside the picture, clear of the letterbox.")
        XCTAssertGreaterThan(buttonFrame.midY, picture.midY)
        let danmakuFrame = try XCTUnwrap(
            danmakuContentFrame, "Portrait fullscreen danmaku must have a laid-out canvas."
        )
        XCTAssertGreaterThanOrEqual(danmakuFrame.minY, picture.minY + 7.5)
        XCTAssertLessThanOrEqual(danmakuFrame.maxY, picture.maxY - 83.5)
    }
    func testShellHostReconcilesShiftedAndInlineResidueBoundsInLandscapeFullscreen() async throws {
        let dependencies = AppDependencies()
        let detail = try makeDetail(dependencies: dependencies)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        let player = makePlayer()
        let coordinator = PlaybackRotationCoordinator()
        let host = makeShellHost(
            player: player, detail: detail, dependencies: dependencies, runtime: runtime,
            rotationCoordinator: coordinator)
        let parent = UIViewController()
        parent.loadViewIfNeeded()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        let landscapeSize = CGSize(width: 874, height: 402)
        window.frame = CGRect(origin: .zero, size: landscapeSize)
        window.rootViewController = parent
        window.makeKeyAndVisible()
        window.frame = CGRect(origin: .zero, size: landscapeSize)
        XCTAssertEqual(window.bounds.size, landscapeSize)
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        parent.view.frame = window.bounds
        parent.view.addSubview(host)
        host.attach(to: parent)
        defer {
            host.tearDown()
            host.removeFromSuperview()
            player.stop()
        }
        coordinator.beginSystemTransition(toLandscape: true)
        _ = coordinator.finishSystemTransition(toLandscape: true, currentOrientation: .landscapeRight)
        // 1) Inline portrait residue caused by pre-rotation chrome/safe-area update.
        host.frame = CGRect(x: 0, y: 59, width: 402, height: 226)
        host.setNeedsLayout()
        host.layoutIfNeeded()
        XCTAssertEqual(host.frame, CGRect(origin: .zero, size: landscapeSize))
        // 2) Safe-area cropped or origin-drifted frame after rotation completes.
        host.frame = CGRect(x: 0, y: 44, width: 874, height: 358)
        host.setNeedsLayout()
        host.layoutIfNeeded()
        XCTAssertEqual(host.frame, CGRect(origin: .zero, size: landscapeSize))
        // 3) Stale CoreAnimation animation left on host layer.
        let staleAnim = CABasicAnimation(keyPath: "position")
        staleAnim.duration = 0.35
        host.layer.add(staleAnim, forKey: "position")
        host.frame = CGRect(x: -100, y: 200, width: 402, height: 874)
        host.setNeedsLayout()
        host.layoutIfNeeded()
        XCTAssertEqual(host.frame, CGRect(origin: .zero, size: landscapeSize))
        XCTAssertTrue(host.layer.animationKeys()?.isEmpty ?? true)
    }
    func testSurfaceContainerStripsLayerAnimationsWhenResyncingPlayerLayerFrame() async throws {
        let player = makePlayer()
        let surface = VideoSurfaceContainerView()
        surface.disablesImplicitLayoutAnimations = true
        surface.configureBoundsRefresh(for: player, synchronously: true)
        surface.setPlayerViewModel(player, prefersNativePlaybackControls: false)
        player.attachSurface(surface, prefersNativePlaybackControls: false)
        defer {
            surface.detachPlayerSurface()
            player.stop()
        }
        let targetSize = CGSize(width: 874, height: 402)
        surface.frame = CGRect(origin: .zero, size: targetSize)
        surface.setNeedsLayout()
        surface.layoutIfNeeded()
        let layer = try XCTUnwrap(surface.drawableView.layer.sublayers?.compactMap { $0 as? AVPlayerLayer }.first)
        let staleAnimation = CABasicAnimation(keyPath: "position")
        staleAnimation.duration = 0.5
        layer.add(staleAnimation, forKey: "position")
        layer.frame = CGRect(x: 0, y: 120, width: 402, height: 226)
        surface.setNeedsLayout()
        surface.layoutIfNeeded()
        XCTAssertEqual(layer.frame, CGRect(origin: .zero, size: targetSize))
        XCTAssertTrue(layer.animationKeys()?.isEmpty ?? true)
    }
    func testPausedHeaderFadeCoverTracksSlidingPlayerBoundsAndResolvesLightPageColorScheme() throws {
        let dependencies = AppDependencies()
        let runtime = VideoDetailRuntimeSettingsStore()
        let detail = try makeDetail(dependencies: dependencies)
        let player = PlayerStateViewModel(
            videoURL: URL(string: "https://example.com/fade-probe.mp4")!, audioURL: nil, title: "Fade probe",
            referer: "https://www.bilibili.com")
        let host = makeShellHost(player: player, detail: detail, dependencies: dependencies, runtime: runtime)
        host.frame = CGRect(x: 0, y: 0, width: 440, height: 248)
        // Simulate `.environment(\.colorScheme, .dark)` applied around `VideoDetailShellSurfaceRepresentable`.
        host.overrideUserInterfaceStyle = .dark
        host.setPageColorScheme(.light)
        host.layoutIfNeeded()
        let expectedLightBg = UIColor(VideoDetailTheme.background).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .light))
        let expectedDarkBg = UIColor(VideoDetailTheme.background).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .dark))
        XCTAssertEqual(host.pausedHeaderFadeCoverForTesting.backgroundColor, expectedLightBg)
        host.setPageColorScheme(.dark)
        XCTAssertEqual(host.pausedHeaderFadeCoverForTesting.backgroundColor, expectedDarkBg)
        host.setPageColorScheme(.light)
        XCTAssertEqual(host.pausedHeaderFadeCoverForTesting.backgroundColor, expectedLightBg)
        let config = VideoDetailContentSheetConfiguration(
            restingTopY: 248, minimumTopY: 54, standardPlayerHeight: 248, topSafeArea: 62, isPausedCoverMode: true,
            isCompactStacked: true)
        // Ratio 0.90 (slide = 174.6pt): fade cover moves 1:1 with sliding player and never extends over content below.
        let offset90 = config.maxTravel * 0.90
        host.applyPausedHeaderState(outerOffset: offset90, configuration: config)
        XCTAssertFalse(host.pausedHeaderClipContainerForTesting.isHidden)
        XCTAssertFalse(host.pausedHeaderFadeCoverForTesting.isHidden)
        XCTAssertGreaterThan(host.pausedHeaderFadeCoverForTesting.alpha, 0.5)
        XCTAssertLessThan(host.pausedHeaderFadeCoverForTesting.alpha, 0.99)
        XCTAssertEqual(
            host.pausedHeaderFadeCoverForTesting.frame.maxY, host.pausedHeaderContentContainerForTesting.frame.maxY,
            accuracy: 0.5,
            "fade cover must track playerContentContainerView so it never dims or flashes content rows below the sliding video"
        )
        XCTAssertEqual(host.pausedHeaderFadeCoverForTesting.frame.maxY, 248 - offset90, accuracy: 0.5)
        // Ratio 0.98: the fully opaque cover takes over and the live surface is hidden.
        let offset98 = config.maxTravel * 0.98
        host.applyPausedHeaderState(outerOffset: offset98, configuration: config)
        XCTAssertTrue(host.pausedHeaderClipContainerForTesting.isHidden)
        XCTAssertFalse(host.pausedHeaderFadeCoverForTesting.isHidden)
        XCTAssertEqual(host.pausedHeaderFadeCoverForTesting.alpha, 1, accuracy: 0.001)
        XCTAssertEqual(
            host.pausedHeaderFadeCoverForTesting.frame.maxY, host.pausedHeaderContentContainerForTesting.frame.maxY,
            accuracy: 0.5)
        // Ratio 1.00 (live scroll): clip container hides cleanly while fade cover stays primed at alpha 1 for pull-down.
        host.applyPausedHeaderState(outerOffset: config.maxTravel, configuration: config)
        XCTAssertTrue(host.pausedHeaderClipContainerForTesting.isHidden)
        XCTAssertFalse(host.pausedHeaderFadeCoverForTesting.isHidden)
        XCTAssertEqual(host.pausedHeaderFadeCoverForTesting.alpha, 1, accuracy: 0.001)
        // Animated collapse step must not snap clip container hidden on animation frame 0.
        host.applyPausedHeaderState(outerOffset: offset90, configuration: config)
        host.animatePausedHeaderStep(outerOffset: config.maxTravel, configuration: config)
        XCTAssertFalse(host.pausedHeaderClipContainerForTesting.isHidden)
        XCTAssertEqual(host.pausedHeaderFadeCoverForTesting.alpha, 1, accuracy: 0.001)
    }
    func testDismantlingDuringChromePrewarmDefersPublishedCleanup() async throws {
        let dependencies = AppDependencies()
        let detail = try makeDetail(dependencies: dependencies)
        let player = makePlayer()
        defer { player.stop() }
        let rotation = PlaybackRotationCoordinator()
        let host = makeShellHost(player: player, detail: detail, dependencies: dependencies,
            runtime: VideoDetailRuntimeSettingsStore(), rotationCoordinator: rotation)
        host.prewarmRotationChrome()
        XCTAssertEqual(rotation.prewarmLandscape, true)
        var publishes = 0
        let subscription = rotation.objectWillChange.merge(with: host.surfaceStateForTesting.objectWillChange)
            .sink { publishes += 1 }
        defer { subscription.cancel() }
        VideoDetailShellSurfaceRepresentable.dismantleUIView(host, coordinator: .init())
        XCTAssertEqual(publishes, 0)
        await drainMainQueue()
        XCTAssertNil(rotation.prewarmLandscape)
        XCTAssertFalse(host.isRotationChromePrewarmed)
    }

    func testDismantledHostCannotCancelReplacementChromePrewarm() async throws {
        let dependencies = AppDependencies()
        let detail = try makeDetail(dependencies: dependencies)
        let player = makePlayer()
        defer { player.stop() }
        let rotation = PlaybackRotationCoordinator()
        let host = makeShellHost(player: player, detail: detail, dependencies: dependencies,
            runtime: VideoDetailRuntimeSettingsStore(), rotationCoordinator: rotation)
        host.prewarmRotationChrome()
        host.tearDown()
        let replacement = UUID()
        rotation.beginChromePrewarm(for: true, id: replacement)
        await drainMainQueue()
        XCTAssertEqual(rotation.prewarmLandscape, true)
        rotation.endChromePrewarm(id: replacement)
        XCTAssertNil(rotation.prewarmLandscape)
    }

    private func makeDetail(dependencies: AppDependencies) throws -> VideoDetailViewModel {
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"BVQualityTransitionProbe","title":"Quality transition probe","cid":1}"#.utf8))
        return VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
    }
    private func makeShellHost(
        player: PlayerStateViewModel, detail: VideoDetailViewModel, dependencies: AppDependencies,
        runtime: VideoDetailRuntimeSettingsStore,
        rotationCoordinator: PlaybackRotationCoordinator = PlaybackRotationCoordinator()
    ) -> VideoDetailShellSurfaceHost {
        VideoDetailShellSurfaceHost(
            playerViewModel: player, detailViewModel: detail, dependencies: dependencies, runtimeSettings: runtime,
            rotationCoordinator: rotationCoordinator, onShowMoreControls: { _ in }, onDismissMoreControls: {},
            onRequestFullscreen: {}, onExitFullscreen: {}, onToggleDanmaku: {}, onShowDanmakuSettings: {})
    }
    private func makeTransitionSnapshot(color: UIColor) -> PlaybackTransitionSnapshot {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 18)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 18))
        }
        return PlaybackTransitionSnapshot(image: image)
    }
    private func makeLocalVideo() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180,
            ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0...20 {
            let deadline = ContinuousClock.now + .seconds(5)
            while !input.isReadyForMoreMediaData {
                guard ContinuousClock.now < deadline else {
                    throw NSError(
                        domain: "SurfaceProbeVideoWriter", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Timed out waiting for video writer"])
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            XCTAssertEqual(
                CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer),
                kCVReturnSuccess)
            let pixelBuffer = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer)).assumingMemoryBound(to: UInt8.self)
            let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
            for y in 0..<180 {
                for x in 0..<320 {
                    let offset = y * stride + x * 4
                    bytes[offset] = 255
                    bytes[offset + 1] = x < 160 ? 240 : 20
                    bytes[offset + 2] = x < 160 ? 20 : 240
                    bytes[offset + 3] = 40
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(index), timescale: 1)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    func testDeferredAppearanceCannotRebindOrStartPreviousPlayer() async {
        let first = makePlayer()
        let second = makePlayer()
        defer { first.stop(); second.stop() }
        first.duration = 10
        second.duration = 20
        let state = PlayerSurfaceStateModel()
        state.scheduleAppearance(for: first) { _ in XCTFail("Stale playback activation") }
        state.bind(viewModel: second)
        await drainMainQueue()
        XCTAssertEqual(state.duration, 20)
    }

    func testDeferredAppearanceHonorsDisappearanceAndActivationPolicy() async {
        let player = makePlayer()
        defer { player.stop() }
        let state = PlayerSurfaceStateModel()
        state.scheduleAppearance(for: player) { _ in XCTFail("Disappeared") }
        state.cancelPendingAppearance()
        await drainMainQueue()
        state.scheduleAppearance(for: player, allowsActivation: { false }) { _ in XCTFail("Activation blocked") }
        await drainMainQueue()
        state.scheduleAppearance(for: player) { _ in XCTFail("Superseded") }
        var activations = 0
        state.scheduleAppearance(for: player) { _ in activations += 1 }
        await drainMainQueue()
        XCTAssertEqual(activations, 1)
    }

    func testDeferredPiPReversalsKeepLatestSetting() async {
        for initial in [false, true] {
            let player = makePlayer()
            player.setPictureInPictureEnabled(initial)
            let host = DirectUIKitPlayerSurfaceHostView(
                viewModel: player, isPictureInPictureEnabled: initial, prefersNativePlaybackSurface: false,
                defersPublishedStateUpdates: true)
            defer { host.tearDown(); player.stop() }
            host.setPictureInPictureEnabled(!initial)
            host.setPictureInPictureEnabled(initial)
            await drainMainQueue()
            XCTAssertEqual(player.isPictureInPictureEnabled, initial)
            host.setPictureInPictureEnabled(!initial)
            XCTAssertEqual(player.isPictureInPictureEnabled, initial)
            await drainMainQueue()
            XCTAssertEqual(player.isPictureInPictureEnabled, !initial)
        }
    }

    func testDeferredPiPDoesNotSurvivePlayerReplacementOrTeardown() async {
        let first = makePlayer()
        let second = makePlayer()
        second.wantsAutoplay = false
        defer { first.stop(); second.stop() }
        let host = DirectUIKitPlayerSurfaceHostView(
            viewModel: first, isPictureInPictureEnabled: true, prefersNativePlaybackSurface: false,
            defersPublishedStateUpdates: true)
        host.setPlayerViewModel(second)
        host.tearDown()
        await drainMainQueue()
        XCTAssertFalse(first.isPictureInPictureEnabled)
        XCTAssertFalse(second.isPictureInPictureEnabled)
    }

    func testDeferredPiPRespectsNewerImmediateSetting() async {
        let player = makePlayer()
        let host = DirectUIKitPlayerSurfaceHostView(
            viewModel: player, isPictureInPictureEnabled: true, prefersNativePlaybackSurface: false,
            defersPublishedStateUpdates: true)
        defer { host.tearDown(); player.stop() }
        player.setPictureInPictureEnabled(false)
        await drainMainQueue()
        XCTAssertFalse(player.isPictureInPictureEnabled)
    }

    private func makePlayer() -> PlayerStateViewModel {
        PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Surface geometry probe", referer: "https://www.bilibili.com",
            engine: AVPlayerHLSBridgeEngine())
    }
    private func findSurface(in view: UIView) -> VideoSurfaceContainerView? {
        if let surface = view as? VideoSurfaceContainerView { return surface }
        return view.subviews.lazy.compactMap { self.findSurface(in: $0) }.first
    }
    private func findDanmakuHost(in view: UIView) -> DanmakuRendererHostView? {
        if let host = view as? DanmakuRendererHostView { return host }
        return view.subviews.lazy.compactMap { self.findDanmakuHost(in: $0) }.first
    }
    private func findView(withIdentifier identifier: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        return view.subviews.lazy.compactMap { self.findView(withIdentifier: identifier, in: $0) }.first
    }
    private func layerMatchesSurface(_ surface: VideoSurfaceContainerView, size: CGSize) -> Bool {
        let layer = surface.drawableView.layer.sublayers?.compactMap { $0 as? AVPlayerLayer }.first
        return surface.bounds.size == size && surface.drawableView.bounds.size == size && layer?.frame.size == size
            && layer?.videoGravity == .resizeAspect
    }
}
