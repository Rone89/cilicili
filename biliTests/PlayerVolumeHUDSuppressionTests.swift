import AVKit
import MediaPlayer
import UIKit
import XCTest

@testable import bili

@MainActor final class PlayerVolumeHUDSuppressionTests: XCTestCase {
    func testWindowVolumeCoordinatorMountsUnclippedAtBackAndSurvivesFullscreenOverlayFadeAndReparenting() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let coordinator = PlayerWindowVolumeHostCoordinator()
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 852, height: 393)
        let rootVC = UIViewController()
        rootVC.view.backgroundColor = .black
        window.rootViewController = rootVC
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }

        let inlineHome = UIView(frame: window.bounds)
        let overlayContainer = UIView(frame: window.bounds)
        let anchor = PlayerSystemControlsAnchorView(coordinator: coordinator)
        let controller = PlayerSystemControlsController()
        anchor.onAttachmentChange = { [weak controller] volumeView, hostWindow, screen in
            controller?.attach(volumeView: volumeView, window: hostWindow, screen: screen)
        }
        overlayContainer.addSubview(anchor)
        inlineHome.addSubview(overlayContainer)
        rootVC.view.addSubview(inlineHome)

        let host = try XCTUnwrap(coordinator.activeHostView(in: window))
        XCTAssertTrue(window.subviews.first === host)
        XCTAssertEqual(host.frame, PlayerSystemControlsHostView.hiddenVolumeViewFrame)
        XCTAssertFalse(host.clipsToBounds)
        XCTAssertFalse(host.isHidden)
        XCTAssertEqual(host.alpha, 1.0, accuracy: 0.001)
        XCTAssertTrue(host.volumeView.window === window)
        XCTAssertFalse(host.volumeView.clipsToBounds)
        XCTAssertFalse(host.volumeView.isHidden)
        XCTAssertEqual(host.volumeView.alpha, 1.0, accuracy: 0.001)

        // Simulate landscape fullscreen stage reparenting + transition chrome fade to alpha 0 and back to 1.
        let stageView = UIView(frame: window.bounds)
        rootVC.view.addSubview(stageView)
        overlayContainer.alpha = 0
        overlayContainer.removeFromSuperview()
        stageView.addSubview(overlayContainer)
        overlayContainer.alpha = 1

        XCTAssertTrue(window.subviews.first === host)
        XCTAssertEqual(host.alpha, 1.0, accuracy: 0.001)
        XCTAssertFalse(host.isHidden)
        XCTAssertFalse(host.clipsToBounds)
        XCTAssertTrue(host.volumeView.window === window)

        let extraWindowSubview = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        window.insertSubview(extraWindowSubview, at: 0)
        XCTAssertFalse(window.subviews.first === host)

        let ensured = coordinator.ensureMountedAndLaidOut(in: window)
        XCTAssertTrue(ensured === host)
        XCTAssertTrue(window.subviews.first === host)
        XCTAssertEqual(controller.displayBrightness ?? 0, Float(scene.screen.brightness), accuracy: 0.01)

        anchor.detachFromCoordinator()
        XCTAssertNil(coordinator.activeHostView(in: window))
        XCTAssertNil(host.superview)
    }

    func testWindowVolumeCoordinatorRefCountsMultipleAnchorsAndCleansUpOnLastDetach() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let coordinator = PlayerWindowVolumeHostCoordinator()
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        let rootVC = UIViewController()
        window.rootViewController = rootVC
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }

        let anchor1 = PlayerSystemControlsAnchorView(coordinator: coordinator)
        let anchor2 = PlayerSystemControlsAnchorView(coordinator: coordinator)
        rootVC.view.addSubview(anchor1)
        rootVC.view.addSubview(anchor2)

        let mountedHosts = window.subviews.compactMap { $0 as? PlayerSystemControlsHostView }
        XCTAssertEqual(mountedHosts.count, 1)

        anchor1.removeFromSuperview()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertNotNil(coordinator.activeHostView(in: window))

        anchor2.removeFromSuperview()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertNil(coordinator.activeHostView(in: window))
        XCTAssertEqual(window.subviews.compactMap { $0 as? PlayerSystemControlsHostView }.count, 0)
    }

    func testWindowVolumeCoordinatorTransfersCleanlyAcrossWindows() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let coordinator = PlayerWindowVolumeHostCoordinator()
        let windowA = UIWindow(windowScene: scene)
        let windowB = UIWindow(windowScene: scene)
        windowA.rootViewController = UIViewController()
        windowB.rootViewController = UIViewController()
        windowA.makeKeyAndVisible()
        windowB.makeKeyAndVisible()
        defer {
            windowA.isHidden = true
            windowA.rootViewController = nil
            windowB.isHidden = true
            windowB.rootViewController = nil
            previousWindow?.makeKey()
        }

        let anchor = PlayerSystemControlsAnchorView(coordinator: coordinator)
        windowA.rootViewController?.view.addSubview(anchor)
        XCTAssertNotNil(coordinator.activeHostView(in: windowA))
        XCTAssertNil(coordinator.activeHostView(in: windowB))

        anchor.removeFromSuperview()
        windowB.rootViewController?.view.addSubview(anchor)
        XCTAssertNil(coordinator.activeHostView(in: windowA))
        let hostB = try XCTUnwrap(coordinator.activeHostView(in: windowB))
        XCTAssertTrue(windowB.subviews.first === hostB)

        anchor.detachFromCoordinator()
        XCTAssertNil(coordinator.activeHostView(in: windowB))
    }

    func testNativePlayerSurfaceGestureControllerDetachesWindowVolumeHostCleanly() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 852, height: 393)
        let rootVC = UIViewController()
        let playerVC = AVPlayerViewController()
        rootVC.addChild(playerVC)
        rootVC.view.addSubview(playerVC.view)
        playerVC.view.frame = rootVC.view.bounds
        playerVC.didMove(toParent: rootVC)
        window.rootViewController = rootVC
        window.makeKeyAndVisible()
        playerVC.view.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }

        let controller = NativePlayerSurfaceGestureController()
        let viewModel = PlayerStateViewModel(
            videoURL: nil,
            audioURL: nil,
            title: "音量宿主测试",
            referer: "https://www.bilibili.com"
        )
        controller.attach(to: playerVC, viewModel: viewModel)

        let host = try XCTUnwrap(PlayerWindowVolumeHostCoordinator.shared.activeHostView(in: window))
        XCTAssertTrue(window.subviews.first === host)
        XCTAssertFalse(host.clipsToBounds)

        controller.detach()
        XCTAssertNil(PlayerWindowVolumeHostCoordinator.shared.activeHostView(in: window))
    }
}
