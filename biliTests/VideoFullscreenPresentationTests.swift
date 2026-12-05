import AVFoundation
import AVKit
import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class VideoFullscreenPresentationTests: XCTestCase {
    func testScaleFactorMatchesDisplayedVideoAspectRatio() {
        let inline16x9 = CGRect(x: 0, y: 0, width: 402, height: 226)
        let fullscreen16x9 = CGRect(x: 0, y: 0, width: 874, height: 402)
        let scale16x9 = VideoFullscreenTransitionGeometry.scaleFactor(
            inlineBounds: inline16x9,
            fullscreenBounds: fullscreen16x9,
            videoAspectRatio: 16.0 / 9.0,
            videoGravity: .resizeAspect
        )
        // Fullscreen 16:9 height=402 -> width=714.67; 402 / 714.67 ≈ 0.5625
        XCTAssertEqual(scale16x9, 402.0 / (402.0 * 16.0 / 9.0), accuracy: 0.005)

        let scaleFill = VideoFullscreenTransitionGeometry.scaleFactor(
            inlineBounds: inline16x9,
            fullscreenBounds: fullscreen16x9,
            videoAspectRatio: 16.0 / 9.0,
            videoGravity: .resizeAspectFill
        )
        XCTAssertEqual(scaleFill, 226.0 / 402.0, accuracy: 0.005)

        let inlinePortrait = CGRect(x: 0, y: 0, width: 402, height: 536)
        let fullscreenPortrait = CGRect(x: 0, y: 0, width: 402, height: 874)
        let scalePortrait = VideoFullscreenTransitionGeometry.scaleFactor(
            inlineBounds: inlinePortrait,
            fullscreenBounds: fullscreenPortrait,
            videoAspectRatio: 9.0 / 16.0,
            videoGravity: .resizeAspect
        )
        // Inline 9:16 width = 536 * 9/16 = 301.5; fullscreen 9:16 width = 402 -> 301.5 / 402 = 0.75
        XCTAssertEqual(scalePortrait, 0.75, accuracy: 0.005)
    }

    func testInteractiveDragMetricsAndDismissZonePolicy() {
        let resting = VideoFullscreenTransitionGeometry.interactiveDragState(
            translation: .zero,
            velocity: .zero,
            containerSize: CGSize(width: 874, height: 402),
            isLandscape: true
        )
        XCTAssertEqual(resting.scale, 1.0, accuracy: 0.0001)
        XCTAssertEqual(resting.backdropAlpha, 1.0, accuracy: 0.0001)
        XCTAssertFalse(resting.shouldCommit)

        let dragged = VideoFullscreenTransitionGeometry.interactiveDragState(
            translation: CGSize(width: 20, height: 140),
            velocity: CGPoint(x: 0, y: 300),
            containerSize: CGSize(width: 874, height: 402),
            isLandscape: false
        )
        XCTAssertLessThan(dragged.scale, 1.0)
        XCTAssertGreaterThan(dragged.cornerRadius, 0)
        XCTAssertLessThan(dragged.backdropAlpha, 1.0)
        XCTAssertTrue(dragged.shouldCommit)

        let bounds = CGRect(x: 0, y: 0, width: 874, height: 402)
        // Left/right brightness & volume zones outside top 88pt should NOT be hijacked:
        XCTAssertFalse(
            VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                startLocation: CGPoint(x: 80, y: 220),
                velocity: CGPoint(x: 0, y: 400),
                bounds: bounds,
                threeZoneEnabled: true
            )
        )
        XCTAssertFalse(
            VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                startLocation: CGPoint(x: 780, y: 220),
                velocity: CGPoint(x: 0, y: 400),
                bounds: bounds,
                threeZoneEnabled: true
            )
        )
        // Top 88pt strip & center 1/3 (when threeZoneEnabled) allow swipe-down dismiss:
        XCTAssertTrue(
            VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                startLocation: CGPoint(x: 80, y: 44),
                velocity: CGPoint(x: 0, y: 400),
                bounds: bounds,
                threeZoneEnabled: false
            )
        )
        XCTAssertTrue(
            VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                startLocation: CGPoint(x: 437, y: 220),
                velocity: CGPoint(x: 0, y: 400),
                bounds: bounds,
                threeZoneEnabled: true
            )
        )
    }

    func testOrientationLeaseMaskAndExitRestoration() {
        XCTAssertEqual(VideoFullscreenOrientationLease.mask(for: .landscapeRight), .landscapeRight)
        XCTAssertEqual(VideoFullscreenOrientationLease.mask(for: .landscapeLeft), .landscapeLeft)
        XCTAssertEqual(VideoFullscreenOrientationLease.mask(for: .portrait), .portrait)
        XCTAssertEqual(
            VideoFullscreenOrientationLease.exitOrientation(entry: .portrait, fullscreen: .landscapeLeft),
            .portrait
        )
        XCTAssertEqual(
            VideoFullscreenOrientationLease.exitOrientation(entry: .landscapeRight, fullscreen: .landscapeLeft),
            .landscapeLeft
        )
        XCTAssertEqual(
            VideoFullscreenOrientationLease.interfaceOrientation(for: .landscapeLeft),
            .landscapeRight
        )
        XCTAssertEqual(
            VideoFullscreenOrientationLease.interfaceOrientation(for: .landscapeRight),
            .landscapeLeft
        )
    }

    func testSurfaceHostLoanAndReclaimInSameWindowProducesZeroDetach() async throws {
        let mediaURL = try await makeLocalTestVideo()
        defer { try? FileManager.default.removeItem(at: mediaURL) }

        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: mediaURL,
            audioURL: nil,
            title: "Loan probe",
            referer: "https://www.bilibili.com",
            engine: engine
        )
        try await engine.prepare(
            source: PlayerStreamSource(
                metricsID: UUID().uuidString,
                videoURL: mediaURL,
                audioURL: nil,
                videoStream: nil,
                audioStream: nil,
                alternateVideoRenditions: [],
                referer: "https://www.bilibili.com",
                httpHeaders: [:],
                title: "Loan probe",
                durationHint: 10,
                isLiveStream: false,
                isLiveHLS: false,
                liveHLSFormat: nil,
                resumeTime: 0,
                dynamicRange: .sdr,
                cdnPreference: .automatic
            )
        )

        var attaches = 0
        var detaches = 0
        player.onVideoDetailPlaybackDiagnosticSurfaceEvent = { event in
            switch event {
            case .attached: attaches += 1
            case .detached: detaches += 1
            }
        }

        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(#"{"bvid":"BV1TESTLOAN1","aid":1001,"cid":2002,"title":"Loan probe","duration":10,"dimension":{"width":1920,"height":1080}}"#.utf8)
        )
        let detailVM = VideoDetailViewModel(
            seedVideo: video,
            api: dependencies.api,
            libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore,
            sponsorBlockService: dependencies.sponsorBlockService
        )
        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        let coordinator = PlaybackRotationCoordinator()
        let host = VideoDetailShellSurfaceHost(
            playerViewModel: player,
            detailViewModel: detailVM,
            dependencies: dependencies,
            runtimeSettings: runtimeSettings,
            rotationCoordinator: coordinator,
            onShowMoreControls: { $0() },
            onDismissMoreControls: {},
            onRequestFullscreen: {},
            onExitFullscreen: {},
            onToggleDanmaku: {},
            onShowDanmakuSettings: {}
        )

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let rootVC = UIViewController()
        rootVC.loadViewIfNeeded()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = rootVC
        window.makeKeyAndVisible()
        defer {
            host.tearDown()
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
        }

        host.frame = CGRect(x: 0, y: 0, width: 402, height: 226)
        rootVC.view.addSubview(host)
        host.attach(to: rootVC)
        host.refreshLayoutImmediately()
        try await Task.sleep(for: .milliseconds(100))

        let initialPlayerID = try XCTUnwrap(player.debugAVPlayerIdentity)
        let initialItemID = try XCTUnwrap(player.debugAVPlayerItemIdentity)
        let attachesBeforeLoan = attaches
        let detachesBeforeLoan = detaches

        let stageView = UIView(frame: CGRect(x: 0, y: 0, width: 874, height: 402))
        rootVC.view.addSubview(stageView)

        let loaned = try XCTUnwrap(host.loanContentContainerForFullscreenStage())
        XCTAssertTrue(host.isContentLoanedToFullscreenStage)
        stageView.addSubview(loaned)
        XCTAssertTrue(loaned.window === window)
        loaned.frame = stageView.bounds
        loaned.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(60))

        XCTAssertEqual(attaches, attachesBeforeLoan)
        XCTAssertEqual(detaches, detachesBeforeLoan)
        XCTAssertEqual(player.debugAVPlayerIdentity, initialPlayerID)
        XCTAssertEqual(player.debugAVPlayerItemIdentity, initialItemID)

        host.reclaimContentContainerFromFullscreenStage()
        XCTAssertTrue(loaned.window === window)
        XCTAssertFalse(host.isContentLoanedToFullscreenStage)
        XCTAssertEqual(attaches, attachesBeforeLoan)
        XCTAssertEqual(detaches, detachesBeforeLoan)
        XCTAssertEqual(loaned.bounds.size, host.bounds.size)
        stageView.removeFromSuperview()
    }

    func testLoaningContentIntoNavigationControllerViewPreservesAVPlayerParentWithoutCorruptingNavigationStack()
        async throws
    {
        let mediaURL = try await makeLocalTestVideo()
        defer { try? FileManager.default.removeItem(at: mediaURL) }

        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: mediaURL,
            audioURL: nil,
            title: "Nav stack loan probe",
            referer: "https://www.bilibili.com",
            engine: engine
        )
        try await engine.prepare(
            source: PlayerStreamSource(
                metricsID: UUID().uuidString,
                videoURL: mediaURL,
                audioURL: nil,
                videoStream: nil,
                audioStream: nil,
                alternateVideoRenditions: [],
                referer: "https://www.bilibili.com",
                httpHeaders: [:],
                title: "Nav stack loan probe",
                durationHint: 10,
                isLiveStream: false,
                isLiveHLS: false,
                liveHLSFormat: nil,
                resumeTime: 0,
                dynamicRange: .sdr,
                cdnPreference: .automatic
            )
        )

        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                #"{"bvid":"BV1TESTNAV1","aid":1002,"cid":2003,"title":"Nav stack loan probe","duration":10,"dimension":{"width":1920,"height":1080}}"#
                    .utf8)
        )
        let detailVM = VideoDetailViewModel(
            seedVideo: video,
            api: dependencies.api,
            libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore,
            sponsorBlockService: dependencies.sponsorBlockService
        )
        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        let coordinator = PlaybackRotationCoordinator()
        let host = VideoDetailShellSurfaceHost(
            playerViewModel: player,
            detailViewModel: detailVM,
            dependencies: dependencies,
            runtimeSettings: runtimeSettings,
            rotationCoordinator: coordinator,
            onShowMoreControls: { $0() },
            onDismissMoreControls: {},
            onRequestFullscreen: {},
            onExitFullscreen: {},
            onToggleDanmaku: {},
            onShowDanmakuSettings: {}
        )

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let contentVC = UIViewController()
        contentVC.loadViewIfNeeded()
        let nav = UINavigationController(rootViewController: contentVC)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        defer {
            host.tearDown()
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
        }

        host.frame = CGRect(x: 0, y: 0, width: 402, height: 226)
        contentVC.view.addSubview(host)
        host.attach(to: contentVC)
        host.refreshLayoutImmediately()
        try await Task.sleep(for: .milliseconds(120))

        let playerVC = try XCTUnwrap(findAVPlayerViewController(in: host))
        XCTAssertTrue(playerVC.parent === contentVC)
        XCTAssertEqual(nav.children.count, 1)

        let stageRootView = UIView(frame: nav.view.bounds)
        let stageView = UIView(frame: stageRootView.bounds)
        stageRootView.addSubview(stageView)
        nav.view.addSubview(stageRootView)

        let loaned = try XCTUnwrap(host.loanContentContainerForFullscreenStage())
        stageView.addSubview(loaned)
        XCTAssertTrue(loaned.window === window)
        loaned.frame = stageView.bounds
        loaned.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        XCTAssertEqual(nav.children.count, 1, "AVPlayerViewController must never be added to UINavigationController.children")
        XCTAssertTrue(playerVC.parent === contentVC)

        host.reclaimContentContainerFromFullscreenStage()
        XCTAssertTrue(loaned.window === window)
        XCTAssertEqual(nav.children.count, 1)
        XCTAssertTrue(playerVC.parent === contentVC)
        stageRootView.removeFromSuperview()
    }

    private func findAVPlayerViewController(in view: UIView) -> AVPlayerViewController? {
        for subview in view.subviews {
            if let controller = subview.next as? AVPlayerViewController { return controller }
            if let found = findAVPlayerViewController(in: subview) { return found }
        }
        return nil
    }

    private func makeLocalTestVideo() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loan-probe-\(UUID().uuidString).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 320,
            AVVideoHeightKey: 180,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 320,
                kCVPixelBufferHeightKey as String: 180,
            ]
        )
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 320, 180, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        if let pixelBuffer {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            adaptor.append(pixelBuffer, withPresentationTime: .zero)
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }
}
