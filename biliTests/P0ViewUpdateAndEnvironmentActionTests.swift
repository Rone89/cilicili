import AVKit
import Combine
import SwiftUI
import UIKit
import XCTest

@testable import bili

final class P0ViewUpdateAndEnvironmentActionTests: XCTestCase {
    @MainActor func testEnvironmentActionSlotKeepsEquatableIdentityAndRunsLatestClosure() {
        var calls: [String] = []
        let slot = EnvironmentActionSlot<String, Void> { calls.append("v1:\($0)") }
        let handle1 = slot.handle
        handle1("a")
        XCTAssertEqual(calls, ["v1:a"])

        slot.update { calls.append("v2:\($0)") }
        let handle2 = slot.handle
        XCTAssertEqual(handle1, handle2)
        handle1("b")
        XCTAssertEqual(calls, ["v1:a", "v2:b"])
    }

    @MainActor func testEnvironmentActionSlotDeallocationIsSafeForVoidOutput() {
        var executed = false
        var slot: EnvironmentActionSlot<Int, Void>? = EnvironmentActionSlot { _ in executed = true }
        weak let weakSlot = slot
        let handle = slot!.handle
        slot = nil
        XCTAssertNil(weakSlot)
        handle(42)
        XCTAssertFalse(executed)
    }

    @MainActor func testAdHocEnvironmentHandlersAreDistinctAndWrapOptionals() {
        let first = EnvironmentAction<Int> { _ in }
        let second = EnvironmentAction<Int> { _ in }
        XCTAssertNotEqual(first, second)

        let nilAction: EnvironmentAction<Int>? = EnvironmentHandler.wrapping(nil as ((Int) -> Void)?)
        XCTAssertNil(nilAction)

        var captured = 0
        let wrapped: EnvironmentAction<Int>? = EnvironmentHandler.wrapping { value in captured = value }
        wrapped?(7)
        XCTAssertEqual(captured, 7)

        var voidCalls = 0
        let voidHandler = EnvironmentVoidAction { voidCalls += 1 }
        voidHandler()
        let voidClosure = voidHandler.action
        voidClosure()
        XCTAssertEqual(voidCalls, 2)

        var allowTap = false
        let query = EnvironmentQuery<Bool> { allowTap }
        XCTAssertFalse(query())
        allowTap = true
        XCTAssertTrue(query.action())
    }

    @MainActor func testUnmountingRootRoutingEnvironmentReleasesRegistry() async throws {
        weak var registry: RootRoutingActionRegistry?
        var retainedHandle: EnvironmentAction<URL>?
        do {
            let root = RootTabView()
            let host = Color.clear.modifier(RootRoutingEnvironment { actions in
                root.configureRoutingActions(actions)
                registry = actions
                retainedHandle = actions.openAppURL
            })
            let (window, tearDown) = try makeHostedWindow(rootView: host)
            XCTAssertNotNil(window.rootViewController)
            XCTAssertNotNil(registry)
            tearDown()
        }
        for _ in 0..<20 where registry != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotNil(retainedHandle)
        XCTAssertNil(registry)
    }

    @MainActor func testRootRoutingActionRegistryPreservesHandleIdentityAcrossUpdates() {
        let registry = RootRoutingActionRegistry()
        let openVideoHandle = registry.openVideo
        let openLiveHandle = registry.openLiveRoom
        let prewarmLiveHandle = registry.prewarmLiveRoom
        let prewarmVideoHandle = registry.prewarmVideoRoute
        let openSeasonHandle = registry.openPgcSeasonRoute
        let openOwnerHandle = registry.openVideoOwnerRoute
        let openURLHandle = registry.openAppURL
        let openSearchHandle = registry.openSearchKeyword

        var lastEvent = ""
        registry.update(
            openVideo: { _ in lastEvent = "v1:video" },
            openLiveRoom: { _ in lastEvent = "v1:live" },
            prewarmLiveRoom: { _ in lastEvent = "v1:prewarmLive" },
            prewarmVideoRoute: { _ in lastEvent = "v1:prewarmVideo" },
            openPgcSeasonRoute: { _ in lastEvent = "v1:season" },
            openVideoOwnerRoute: { _ in lastEvent = "v1:owner" },
            openAppURL: { _ in lastEvent = "v1:url" },
            openSearchKeyword: { _ in lastEvent = "v1:search" }
        )

        var gen2Hits = 0
        registry.update(
            openVideo: { _ in gen2Hits += 1; lastEvent = "v2:video" },
            openLiveRoom: { _ in gen2Hits += 1; lastEvent = "v2:live" },
            prewarmLiveRoom: { _ in gen2Hits += 1; lastEvent = "v2:prewarmLive" },
            prewarmVideoRoute: { _ in gen2Hits += 1; lastEvent = "v2:prewarmVideo" },
            openPgcSeasonRoute: { _ in gen2Hits += 1; lastEvent = "v2:season" },
            openVideoOwnerRoute: { _ in gen2Hits += 1; lastEvent = "v2:owner" },
            openAppURL: { _ in gen2Hits += 1; lastEvent = "v2:url" },
            openSearchKeyword: { keyword in gen2Hits += 1; lastEvent = "v2:search:\(keyword)" }
        )

        XCTAssertEqual(openVideoHandle, registry.openVideo)
        XCTAssertEqual(openLiveHandle, registry.openLiveRoom)
        XCTAssertEqual(prewarmLiveHandle, registry.prewarmLiveRoom)
        XCTAssertEqual(prewarmVideoHandle, registry.prewarmVideoRoute)
        XCTAssertEqual(openSeasonHandle, registry.openPgcSeasonRoute)
        XCTAssertEqual(openOwnerHandle, registry.openVideoOwnerRoute)
        XCTAssertEqual(openURLHandle, registry.openAppURL)
        XCTAssertEqual(openSearchHandle, registry.openSearchKeyword)

        let url = URL(string: "https://www.bilibili.com/video/BV1xx411c7mD")!
        openURLHandle(url)
        XCTAssertEqual(lastEvent, "v2:url")
        XCTAssertEqual(gen2Hits, 1)

        openOwnerHandle(VideoOwner(mid: 1, name: "UP", face: nil))
        XCTAssertEqual(lastEvent, "v2:owner")
        XCTAssertEqual(gen2Hits, 2)

        openSearchHandle("SwiftUI")
        XCTAssertEqual(lastEvent, "v2:search:SwiftUI")
        XCTAssertEqual(gen2Hits, 3)
    }

    @MainActor func testNavigationHistoryControllerSkipsNoOpPublishAndDefersScheduleRefresh() async {
        let root = UIViewController()
        let second = UIViewController()
        let third = UIViewController()
        let nav = UINavigationController()
        nav.setViewControllers([root, second], animated: false)

        let history = NavigationHistoryController()
        history.register(title: "首页", controller: root, in: nav)
        history.register(title: "视频A", controller: second, in: nav)
        history.register(title: "视频B", controller: third, in: nav)
        history.refresh(pathDepth: 1, rootTitle: "首页")
        XCTAssertEqual(history.entries.map(\.title), ["首页"])

        var publishCount = 0
        let cancellable = history.objectWillChange.sink { _ in publishCount += 1 }
        defer { cancellable.cancel() }

        history.refresh(pathDepth: 1, rootTitle: "首页")
        XCTAssertEqual(publishCount, 0)

        nav.setViewControllers([root, second, third], animated: false)
        history.scheduleRefresh(pathDepth: 2, rootTitle: "首页")
        XCTAssertEqual(publishCount, 0)

        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(publishCount, 1)
        XCTAssertEqual(history.entries.map(\.title), ["视频A", "首页"])
    }

    @MainActor func testAttachSurfaceDeferredModeAvoidsSynchronousObjectWillChange() async {
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Deferred Surface Test", referer: "https://www.bilibili.com")
        player.isCurrentPlaybackSurfaceReadyForDisplay = true

        var publishCount = 0
        let cancellable = player.objectWillChange.sink { _ in publishCount += 1 }
        defer { cancellable.cancel() }

        let surface = VideoSurfaceContainerView()
        player.attachSurface(
            surface,
            prefersNativePlaybackControls: false,
            preservesReadinessDuringSurfaceHandoff: false,
            defersPublishedStateUpdates: true)
        XCTAssertEqual(publishCount, 0)
        XCTAssertTrue(player.isCurrentPlaybackSurfaceReadyForDisplay)

        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(publishCount, 1)
        XCTAssertFalse(player.isCurrentPlaybackSurfaceReadyForDisplay)
    }

    @MainActor func testAttachSurfaceDefaultModeUpdatesSynchronously() {
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "Sync Surface Test", referer: "https://www.bilibili.com")
        player.isCurrentPlaybackSurfaceReadyForDisplay = true

        var publishCount = 0
        let cancellable = player.objectWillChange.sink { _ in publishCount += 1 }
        defer { cancellable.cancel() }

        let surface = VideoSurfaceContainerView()
        player.attachSurface(
            surface,
            prefersNativePlaybackControls: false,
            preservesReadinessDuringSurfaceHandoff: false)
        XCTAssertEqual(publishCount, 1)
        XCTAssertFalse(player.isCurrentPlaybackSurfaceReadyForDisplay)
    }

    @MainActor private func makeHostedWindow<Content: View>(rootView: Content) throws -> (UIWindow, () -> Void) {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        window.rootViewController = UIHostingController(rootView: rootView)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return (
            window,
            {
                window.isHidden = true
                window.rootViewController = nil
                previousWindow?.makeKey()
            }
        )
    }

    @MainActor func testVideoSurfaceViewReversesPendingPiPChange() async throws {
        for initial in [false, true] {
            let player = PlayerStateViewModel(
                videoURL: nil, audioURL: nil, title: "PiP reversal", referer: "https://www.bilibili.com")
            player.setPictureInPictureEnabled(initial)
            func surface(_ enabled: Bool) -> VideoSurfaceView {
                VideoSurfaceView(viewModel: player, prefersNativePlaybackControls: false,
                    isPictureInPictureEnabled: enabled)
            }
            let (window, tearDown) = try makeHostedWindow(rootView: surface(!initial))
            defer { tearDown(); player.stop() }
            let controller = try XCTUnwrap(window.rootViewController as? UIHostingController<VideoSurfaceView>)
            controller.rootView = surface(initial)
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            XCTAssertEqual(player.isPictureInPictureEnabled, initial)
        }
    }

    @MainActor func testVideoSurfaceViewHostingDefersPiPStatePublish() async throws {
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "VideoSurfaceView Test", referer: "https://www.bilibili.com")
        player.isCurrentPlaybackSurfaceReadyForDisplay = true

        var publishCount = 0
        let cancellable = player.objectWillChange.sink { _ in publishCount += 1 }
        defer { cancellable.cancel() }

        let (window, tearDown) = try makeHostedWindow(
            rootView: VideoSurfaceView(
                viewModel: player,
                prefersNativePlaybackControls: false,
                isPictureInPictureEnabled: true))
        defer { tearDown() }
        XCTAssertEqual(publishCount, 0)

        func findSurfaceContainer(in root: UIView) -> VideoSurfaceContainerView? {
            if let match = root as? VideoSurfaceContainerView { return match }
            for subview in root.subviews {
                if let match = findSurfaceContainer(in: subview) { return match }
            }
            return nil
        }
        XCTAssertNotNil(findSurfaceContainer(in: window))

        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(player.isPictureInPictureEnabled)
        XCTAssertFalse(player.isCurrentPlaybackSurfaceReadyForDisplay)
        XCTAssertGreaterThan(publishCount, 0)
    }

    @MainActor func testVideoSurfaceViewAudioOnlyKeepsPiPDisabledWithoutSyncPublish() async throws {
        let player = PlayerStateViewModel(
            videoURL: nil, audioURL: nil, title: "AudioOnly PiP Test", referer: "https://www.bilibili.com",
            playbackContentMode: .audioOnly)

        var publishCount = 0
        let cancellable = player.objectWillChange.sink { _ in publishCount += 1 }
        defer { cancellable.cancel() }

        let (window, tearDown) = try makeHostedWindow(
            rootView: VideoSurfaceView(
                viewModel: player,
                prefersNativePlaybackControls: true,
                isPictureInPictureEnabled: true))
        defer { tearDown() }
        XCTAssertEqual(publishCount, 0)
        XCTAssertFalse(player.isPictureInPictureEnabled)

        func findSurfaceContainer(in root: UIView) -> VideoSurfaceContainerView? {
            if let match = root as? VideoSurfaceContainerView { return match }
            for subview in root.subviews {
                if let match = findSurfaceContainer(in: subview) { return match }
            }
            return nil
        }

        let container = findSurfaceContainer(in: window)
        XCTAssertNotNil(container)
        XCTAssertFalse(container?.nativePlayerViewController.allowsPictureInPicturePlayback ?? true)
        XCTAssertFalse(
            container?.nativePlayerViewController.canStartPictureInPictureAutomaticallyFromInline ?? true)

        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(publishCount, 0)
        XCTAssertFalse(player.isPictureInPictureEnabled)
        XCTAssertFalse(container?.nativePlayerViewController.allowsPictureInPicturePlayback ?? true)
    }
}
