import AVFoundation
import AVKit
import Combine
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
        // Top system edge (Notification/Control Center) must NEVER be hijacked across left/center/right:
        for startX: CGFloat in [80, 437, 780] {
            XCTAssertFalse(
                VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                    startLocation: CGPoint(x: startX, y: 10),
                    velocity: CGPoint(x: 0, y: 400),
                    bounds: bounds,
                    threeZoneEnabled: true
                )
            )
            XCTAssertFalse(
                VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                    startLocation: CGPoint(x: startX, y: 44),
                    velocity: CGPoint(x: 0, y: 400),
                    bounds: bounds,
                    threeZoneEnabled: false
                )
            )
        }
        // Portrait fullscreen with top safeArea=62 excludes y <= 78:
        XCTAssertFalse(
            VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                startLocation: CGPoint(x: 220, y: 70),
                velocity: CGPoint(x: 0, y: 400),
                bounds: CGRect(x: 0, y: 0, width: 440, height: 956),
                safeAreaInsets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0),
                threeZoneEnabled: true
            )
        )
        // Left/right brightness & volume zones should NOT be hijacked even in upper band:
        XCTAssertFalse(
            VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                startLocation: CGPoint(x: 80, y: 70),
                velocity: CGPoint(x: 0, y: 400),
                bounds: bounds,
                threeZoneEnabled: false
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
        // Center upper band below top exclusion allows swipe-down dismiss even when threeZoneEnabled=false;
        // center mid-screen allows swipe-down dismiss when threeZoneEnabled=true:
        XCTAssertTrue(
            VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                startLocation: CGPoint(x: 437, y: 72),
                velocity: CGPoint(x: 0, y: 400),
                bounds: bounds,
                threeZoneEnabled: false
            )
        )
        XCTAssertFalse(
            VideoFullscreenTransitionGeometry.shouldBeginInteractiveDismiss(
                startLocation: CGPoint(x: 437, y: 220),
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

    func testPortraitVideoLocksOrientationAndRefusesLandscapeRotation() throws {
        let rotatedDimension = VideoDimension(width: 1920, height: 1080, rotate: 1)
        let rotatedRatio = try XCTUnwrap(rotatedDimension.aspectRatio)
        XCTAssertEqual(rotatedRatio, 1080.0 / 1920.0, accuracy: 0.001)
        XCTAssertLessThan(rotatedRatio, 0.9)

        let dependencies = AppDependencies()
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        let portraitVideo = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                #"{"bvid":"BVPortraitLockProbe","title":"竖屏禁止横屏","dimension":{"width":1920,"height":1080,"rotate":1}}"#
                    .utf8)
        )
        let detailModel = VideoDetailViewModel(
            seedVideo: portraitVideo,
            api: dependencies.api,
            libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore,
            sponsorBlockService: dependencies.sponsorBlockService
        )
        var chromeChanges = [Bool]()
        let bridge = VideoDetailRotationBridgeViewController(
            initialVideo: portraitVideo,
            viewModel: detailModel,
            runtimeSettings: runtime,
            dependencies: dependencies,
            openVideoOwnerRoute: nil,
            selectedContentTab: .constant(.detail),
            onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {},
            onShowCoinPicker: {},
            onOpenCommentComposer: { _ in },
            onShowDanmakuSettings: {},
            onPresentPlayerMoreControls: { _, _ in },
            onDismissPlayerMoreControls: {},
            onReply: { _ in },
            onSystemChromeVisibilityChange: { chromeChanges.append($0) },
            onNavigateBack: {}
        )
        defer {
            bridge.prepareForDismantle()
            detailModel.stopPlaybackForNavigation()
        }
        bridge.traitOverrides.userInterfaceIdiom = .phone
        bridge.traitOverrides.horizontalSizeClass = .compact
        bridge.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        bridge.loadViewIfNeeded()

        XCTAssertEqual(bridge.supportedInterfaceOrientations, .portrait)
        XCTAssertEqual(bridge.preferredStatusBarUpdateAnimation, .fade)
        XCTAssertEqual(bridge.preferredScreenEdgesDeferringSystemGestures, [])

        // Simulate physical rotation attempt to landscape: portrait video must refuse entering landscape fullscreen.
        let coordinator = NoopTransitionCoordinator()
        bridge.viewWillTransition(to: CGSize(width: 874, height: 402), with: coordinator)
        XCTAssertFalse(bridge.prefersStatusBarHidden)
        XCTAssertTrue(chromeChanges.isEmpty)

        // Entering portrait in-place fullscreen defers only .bottom edge (never .top Notification/Control Center).
        bridge.requestVideoDetailFullscreen()
        XCTAssertTrue(bridge.prefersStatusBarHidden)
        XCTAssertEqual(bridge.preferredScreenEdgesDeferringSystemGestures, .bottom)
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

    func testAdaptiveVideoSheetWideModeTogglePreservesHostedControllerIdentity() async throws {
        @MainActor final class SheetContextHolder: ObservableObject {
            @Published var context = AppVideoSheetContext(
                adaptiveMode: .compactStacked,
                horizontalSizeClassIsRegular: false,
                usesDuoFoldedHorizontalBounds: false,
                usesFullscreenLayout: false,
                containerWidth: 440,
                containerHeight: 956,
                playerBottomY: 310,
                playerCenterX: 220,
                videoAspectRatio: 16.0 / 9.0
            )
        }
        struct ProbeItem: Identifiable { let id = UUID() }
        final class Counter {
            var makeCount = 0
            var dismantleCount = 0
        }
        struct ProbeRepresentable: UIViewControllerRepresentable {
            let counter: Counter
            func makeCoordinator() -> Counter { counter }
            func makeUIViewController(context _: Context) -> UIViewController {
                counter.makeCount += 1
                return UIViewController()
            }
            func updateUIViewController(_: UIViewController, context _: Context) {}
            static func dismantleUIViewController(_: UIViewController, coordinator: Counter) {
                coordinator.dismantleCount += 1
            }
        }
        struct ProbeHostView: View {
            @ObservedObject var holder: SheetContextHolder
            let counter: Counter
            var body: some View {
                ProbeRepresentable(counter: counter)
                    .appAdaptiveVideoSheet(
                        isPresented: .constant(false),
                        context: holder.context,
                        kind: .mediumOrLarge,
                        handlesInspector: false
                    ) {
                        EmptyView()
                    }
                    .appAdaptiveVideoSheet(
                        item: .constant(nil as ProbeItem?),
                        context: holder.context,
                        kind: .mediumOrLarge,
                        handlesInspector: false
                    ) { _ in
                        EmptyView()
                    }
            }
        }

        let holder = SheetContextHolder()
        let counter = Counter()
        let hosting = UIHostingController(rootView: ProbeHostView(holder: holder, counter: counter))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = hosting
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(counter.makeCount, 1)
        XCTAssertEqual(counter.dismantleCount, 0)

        let sheetContext = holder.context
        let popoverContext = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 956,
            containerHeight: 440,
            playerBottomY: 440,
            playerCenterX: 478,
            videoAspectRatio: 16.0 / 9.0
        )
        let inspectorContext = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 951,
            containerHeight: 669,
            playerBottomY: 495,
            playerCenterX: 285.5,
            videoAspectRatio: 16.0 / 9.0
        )
        XCTAssertEqual(sheetContext.wideMode, .sheet)
        XCTAssertEqual(popoverContext.wideMode, .popover)
        XCTAssertEqual(inspectorContext.wideMode, .inspector)

        let cycle = [popoverContext, inspectorContext, sheetContext]
        for index in 0..<12 {
            holder.context = cycle[index % cycle.count]
            try await Task.sleep(for: .milliseconds(30))
        }

        XCTAssertEqual(counter.makeCount, 1)
        XCTAssertEqual(counter.dismantleCount, 0)
    }

    func testAdaptiveVideoSheetWithInspectorEnabledPreservesIdentityAcrossWideModeChanges() async throws {
        final class SheetContextHolder: ObservableObject {
            @Published var context: AppVideoSheetContext = .defaultCompact
        }
        final class Counter {
            var makeCount = 0
            var dismantleCount = 0
        }
        struct ProbeRepresentable: UIViewControllerRepresentable {
            let counter: Counter
            func makeCoordinator() -> Counter { counter }
            func makeUIViewController(context _: Context) -> UIViewController {
                counter.makeCount += 1
                return UIViewController()
            }
            func updateUIViewController(_: UIViewController, context _: Context) {}
            static func dismantleUIViewController(_: UIViewController, coordinator: Counter) {
                coordinator.dismantleCount += 1
            }
        }
        struct ProbeHostView: View {
            @ObservedObject var holder: SheetContextHolder
            let counter: Counter
            var body: some View {
                ProbeRepresentable(counter: counter)
                    .appAdaptiveVideoSheet(
                        isPresented: .constant(false),
                        context: holder.context,
                        kind: .mediumOrLarge,
                        handlesInspector: true
                    ) {
                        EmptyView()
                    }
            }
        }

        let holder = SheetContextHolder()
        let counter = Counter()
        let hosting = UIHostingController(rootView: ProbeHostView(holder: holder, counter: counter))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = hosting
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(counter.makeCount, 1)
        XCTAssertEqual(counter.dismantleCount, 0)

        let inspectorContext = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 951,
            containerHeight: 669,
            playerBottomY: 495,
            playerCenterX: 285.5,
            videoAspectRatio: 16.0 / 9.0
        )
        for index in 0..<8 {
            holder.context = (index % 2 == 0) ? inspectorContext : .defaultCompact
            try await Task.sleep(for: .milliseconds(30))
        }

        XCTAssertEqual(counter.makeCount, 1)
        XCTAssertEqual(counter.dismantleCount, 0)
    }

    func testRepeatedLoanAndReclaimCyclesPreserveVisiblePlayerWithoutDetach() async throws {
        let mediaURL = try await makeLocalTestVideo()
        defer { try? FileManager.default.removeItem(at: mediaURL) }

        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: mediaURL,
            audioURL: nil,
            title: "Cycle loan probe",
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
                title: "Cycle loan probe",
                durationHint: 10,
                isLiveStream: false,
                isLiveHLS: false,
                liveHLSFormat: nil,
                resumeTime: 0,
                dynamicRange: .sdr,
                cdnPreference: .automatic
            )
        )

        var detaches = 0
        player.onVideoDetailPlaybackDiagnosticSurfaceEvent = { event in
            if case .detached = event { detaches += 1 }
        }

        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                #"{"bvid":"BV1TESTCYCLE","aid":1003,"cid":2004,"title":"Cycle loan probe","duration":10,"dimension":{"width":1920,"height":1080}}"#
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

        let initialPlayerID = try XCTUnwrap(player.debugAVPlayerIdentity)
        let initialItemID = try XCTUnwrap(player.debugAVPlayerItemIdentity)
        let detachesBefore = detaches

        let stageRootView = UIView(frame: CGRect(x: 0, y: 0, width: 874, height: 402))
        let stageView = UIView(frame: stageRootView.bounds)
        stageRootView.addSubview(stageView)
        nav.view.addSubview(stageRootView)

        for _ in 0..<10 {
            let loaned = try XCTUnwrap(host.loanContentContainerForFullscreenStage())
            stageView.addSubview(loaned)
            XCTAssertTrue(loaned.window === window)
            XCTAssertFalse(loaned.isHidden)
            XCTAssertEqual(loaned.alpha, 1, accuracy: 0.001)
            loaned.frame = stageView.bounds
            loaned.layoutIfNeeded()

            host.reclaimContentContainerFromFullscreenStage()
            XCTAssertTrue(loaned.window === window)
            XCTAssertFalse(loaned.isHidden)
            XCTAssertEqual(loaned.alpha, 1, accuracy: 0.001)
            XCTAssertTrue(loaned.isDescendant(of: host))
            XCTAssertEqual(nav.children.count, 1)
        }

        XCTAssertEqual(detaches, detachesBefore)
        XCTAssertEqual(player.debugAVPlayerIdentity, initialPlayerID)
        XCTAssertEqual(player.debugAVPlayerItemIdentity, initialItemID)
        stageRootView.removeFromSuperview()
    }

    func testPhysicalRotationEntryAcquiresOrientationLeaseAndRestoresPortraitOnExit() async throws {
        try await withRotationStage { stage, host, _, scene in
            let completingCoordinator = CompletingTransitionCoordinator()
            stage.handlePhysicalRotationToLandscape(
                surfaceHost: host,
                to: CGSize(width: 874, height: 402),
                with: completingCoordinator
            )

            XCTAssertTrue(stage.isActive)
            XCTAssertFalse(stage.isTransitioning)
            guard case .interactive = VideoFullscreenOrientationLease.shared.phase(for: scene) else {
                return XCTFail("Expected VideoFullscreenOrientationLease to be .interactive after physical rotation entry, got \(String(describing: VideoFullscreenOrientationLease.shared.phase(for: scene)))")
            }
        }
    }

    func testLandscapeEntryCorrectsMissedAnimationAndLateContainerResize() async throws {
        try await withRotationStage { stage, host, container, _ in
            let content = try XCTUnwrap(host.loanContentContainerForFullscreenStage())
            container.bounds = CGRect(x: 0, y: 0, width: 402, height: 874)
            let transition = StatusBarMockTransitionCoordinator()
            transition.acceptsAnimations = false
            let requested = CGRect(x: 0, y: 0, width: 844, height: 390)
            stage.handlePhysicalRotationToLandscape(surfaceHost: host, to: requested.size, with: transition)
            XCTAssertEqual(content.convert(content.bounds, to: container), requested)

            // UIKit can deliver a completion without having run the alongside animation.
            container.bounds = CGRect(x: 0, y: 0, width: 874, height: 402)
            transition.completeTransition(cancelled: false)
            XCTAssertFalse(stage.isTransitioning)
            XCTAssertEqual(content.convert(content.bounds, to: container), container.bounds)
            XCTAssertEqual(content.bounds.size, container.bounds.size)

            // The navigation view can resize again after completion.
            container.bounds = CGRect(x: 0, y: 0, width: 956, height: 440)
            stage.reconcileLandscapeLayoutIfNeeded()
            XCTAssertEqual(content.convert(content.bounds, to: container), container.bounds)
            XCTAssertEqual(content.bounds.size, container.bounds.size)
            let clip = try XCTUnwrap(content.superview?.superview)
            XCTAssertEqual(clip.convert(clip.bounds, to: container), container.bounds)
            XCTAssertTrue(host.isContentLoanedToFullscreenStage)
            stage.forceAbortAndRestore()
            stage.reconcileLandscapeLayoutIfNeeded()
            XCTAssertFalse(host.isContentLoanedToFullscreenStage)
            XCTAssertTrue(content.isDescendant(of: host))
        }
    }

    private func withRotationStage(
        _ check: (VideoFullscreenStageController, VideoDetailShellSurfaceHost, UIView, UIWindowScene) throws -> Void
    ) async throws {
        let mediaURL = try await makeLocalTestVideo()
        defer { try? FileManager.default.removeItem(at: mediaURL) }

        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: mediaURL,
            audioURL: nil,
            title: "Physical rotation lease probe",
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
                title: "Physical rotation lease probe",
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
                #"{"bvid":"BV1PHYSROT1","aid":1004,"cid":2005,"title":"Physical rotation lease probe","duration":10,"dimension":{"width":1920,"height":1080}}"#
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

        host.frame = CGRect(x: 0, y: 0, width: 402, height: 226)
        contentVC.view.addSubview(host)
        host.attach(to: contentVC)
        host.refreshLayoutImmediately()
        try await Task.sleep(for: .milliseconds(80))

        let stage = VideoFullscreenStageController(
            bridgeController: contentVC,
            rotationCoordinator: coordinator,
            libraryStore: dependencies.libraryStore,
            onImmersiveChanged: { _ in },
            onStageActiveChanged: { _ in },
            expectedPortraitInlineFrameProvider: { _, _ in CGRect(x: 0, y: 0, width: 402, height: 226) }
        )
        defer {
            stage.forceAbortAndRestore()
            host.tearDown()
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
        }

        try check(stage, host, nav.view, scene)
    }

    func testPhysicalRotationMountReturnsStrandedContentHomeBeforeItEntersTheWindow() async throws {
        // Regression for #76: the loaned container holds the controls overlay's UIHostingController, which stays
        // parented to the detail controller. Mounting the stage while the container sat outside the window carried
        // it into the navigation controller's view as part of a window entry, and UIKit raised
        // UIViewControllerHierarchyInconsistency inside mountStageAndLoanContent.
        let mediaURL = try await makeLocalTestVideo()
        defer { try? FileManager.default.removeItem(at: mediaURL) }

        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: mediaURL,
            audioURL: nil,
            title: "Stranded stage content probe",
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
                title: "Stranded stage content probe",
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
                #"{"bvid":"BV1STRANDED1","aid":1007,"cid":2008,"title":"Stranded stage content probe","duration":10,"dimension":{"width":1920,"height":1080}}"#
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

        host.frame = CGRect(x: 0, y: 0, width: 402, height: 226)
        contentVC.view.addSubview(host)
        host.attach(to: contentVC)
        host.refreshLayoutImmediately()
        try await Task.sleep(for: .milliseconds(80))

        let stage = VideoFullscreenStageController(
            bridgeController: contentVC,
            rotationCoordinator: coordinator,
            libraryStore: dependencies.libraryStore,
            onImmersiveChanged: { _ in },
            onStageActiveChanged: { _ in },
            expectedPortraitInlineFrameProvider: { _, _ in CGRect(x: 0, y: 0, width: 402, height: 226) }
        )
        defer {
            stage.forceAbortAndRestore()
            host.tearDown()
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
        }

        // A stage whose host view is outside any window must not take the content at all.
        let detachedBridge = UIViewController()
        detachedBridge.loadViewIfNeeded()
        let detachedStage = VideoFullscreenStageController(
            bridgeController: detachedBridge,
            rotationCoordinator: coordinator,
            libraryStore: dependencies.libraryStore,
            onImmersiveChanged: { _ in },
            onStageActiveChanged: { _ in },
            expectedPortraitInlineFrameProvider: { _, _ in CGRect(x: 0, y: 0, width: 402, height: 226) }
        )
        detachedStage.handlePhysicalRotationToLandscape(
            surfaceHost: host,
            to: CGSize(width: 874, height: 402),
            with: CompletingTransitionCoordinator()
        )
        XCTAssertFalse(detachedStage.isActive)
        XCTAssertFalse(host.isContentLoanedToFullscreenStage)

        // Strand the container outside the window, as a stage that left the window without reclaiming it would.
        let strandedSuperview = UIView(frame: CGRect(x: 0, y: 0, width: 874, height: 402))
        let stranded = try XCTUnwrap(host.loanContentContainerForFullscreenStage())
        strandedSuperview.addSubview(stranded)
        XCTAssertNil(stranded.window)

        stage.handlePhysicalRotationToLandscape(
            surfaceHost: host,
            to: CGSize(width: 874, height: 402),
            with: CompletingTransitionCoordinator()
        )

        XCTAssertTrue(stage.isActive)
        XCTAssertTrue(host.isContentLoanedToFullscreenStage)
        XCTAssertTrue(stranded.window === window)
        XCTAssertFalse(stranded.isDescendant(of: strandedSuperview))
        XCTAssertTrue(
            contentVC.children.contains { $0 is UIHostingController<AnyView> },
            "The controls overlay keeps its parent while the content is loaned"
        )
        XCTAssertEqual(nav.children.count, 1, "AVPlayerViewController must never be added to UINavigationController.children")
    }

    func testBeginRestoringExitOrientationSynthesizesLeaseWhenMissing() throws {
        final class OwnerToken {}
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let token = OwnerToken()
        let ownerID = ObjectIdentifier(token)
        defer { VideoFullscreenOrientationLease.shared.release(ownerID: ownerID) }

        let target = VideoFullscreenOrientationLease.shared.beginRestoringExitOrientation(
            ownerID: ownerID,
            fallbackEntry: .portrait,
            fallbackScene: scene,
            forcesPortrait: true
        )
        XCTAssertEqual(target, .portrait)
        XCTAssertEqual(VideoFullscreenOrientationLease.shared.phase(for: scene), .restoring(target: .portrait))
        XCTAssertEqual(VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(for: scene), .allButUpsideDown)

        let lockedTarget = VideoFullscreenOrientationLease.shared.beginRestoringExitOrientation(
            ownerID: ownerID,
            fallbackEntry: .portrait,
            fallbackScene: scene,
            forcesPortrait: true,
            locksSupportedOrientations: true
        )
        XCTAssertEqual(lockedTarget, .portrait)
        XCTAssertEqual(VideoFullscreenOrientationLease.shared.supportedInterfaceOrientations(for: scene), .portrait)
    }

    func testEntryAndDirectExitPoliciesNeverKeepCompactPhoneInLandscape() {
        XCTAssertEqual(
            VideoFullscreenStageController.resolvedEntryOrientation(
                sceneOrientation: .landscapeRight,
                allowsUnrestrictedRootOrientation: false
            ),
            .portrait
        )
        XCTAssertEqual(
            VideoFullscreenStageController.resolvedEntryOrientation(
                sceneOrientation: .landscapeRight,
                allowsUnrestrictedRootOrientation: true
            ),
            .landscapeRight
        )
        XCTAssertFalse(
            VideoFullscreenStageController.shouldAnimateDirectExitToInline(
                currentOrientation: .landscapeRight,
                targetOrientation: nil,
                requiresPortraitExit: true
            )
        )
        XCTAssertFalse(
            VideoFullscreenStageController.shouldAnimateDirectExitToInline(
                currentOrientation: .landscapeRight,
                targetOrientation: .portrait,
                requiresPortraitExit: true
            )
        )
        XCTAssertFalse(
            VideoFullscreenStageController.shouldAnimateDirectExitToInline(
                currentOrientation: .landscapeRight,
                targetOrientation: .landscapeRight,
                requiresPortraitExit: true
            )
        )
        XCTAssertTrue(
            VideoFullscreenStageController.shouldAnimateDirectExitToInline(
                currentOrientation: .portrait,
                targetOrientation: .portrait,
                requiresPortraitExit: true
            )
        )
        XCTAssertTrue(
            VideoFullscreenStageController.shouldAnimateDirectExitToInline(
                currentOrientation: .landscapeRight,
                targetOrientation: .landscapeRight,
                requiresPortraitExit: false
            )
        )
    }

    func testStatusBarBridgePreservesLightContentNavigationBarStyleAcrossFullscreenToggle() {
        let controller = StatusBarStyleBridge.Controller(
            style: .lightContent,
            isHidden: false,
            disablesVerticalBar: false,
            hidesHomeIndicator: false
        )
        let nav = UINavigationController(rootViewController: controller)
        nav.loadViewIfNeeded()
        controller.loadViewIfNeeded()
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()

        XCTAssertEqual(controller.preferredStatusBarUpdateAnimation, .fade)
        XCTAssertEqual(nav.navigationBar.barStyle, .black)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .dark)

        controller.update(
            style: .lightContent,
            isHidden: true,
            disablesVerticalBar: true,
            hidesHomeIndicator: true
        )
        XCTAssertEqual(nav.navigationBar.barStyle, .black)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .dark)

        controller.update(
            style: .lightContent,
            isHidden: false,
            disablesVerticalBar: false,
            hidesHomeIndicator: false
        )
        XCTAssertEqual(nav.navigationBar.barStyle, .black)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .dark)

        controller.update(
            style: .default,
            isHidden: false,
            disablesVerticalBar: false,
            hidesHomeIndicator: false
        )
        XCTAssertEqual(nav.navigationBar.barStyle, .default)
    }

    func testPlaybackDetailSystemChromePropagatesStatusBarPreferenceOnlyForDuoDisplays() {
        XCTAssertFalse(
            PlaybackDetailSystemChromePolicy.propagatesStatusBarHiddenToRoot(
                isDuoInnerDisplay: false,
                isDuoFoldedCover: false
            )
        )
        XCTAssertTrue(
            PlaybackDetailSystemChromePolicy.propagatesStatusBarHiddenToRoot(
                isDuoInnerDisplay: true,
                isDuoFoldedCover: false
            )
        )
        XCTAssertTrue(
            PlaybackDetailSystemChromePolicy.propagatesStatusBarHiddenToRoot(
                isDuoInnerDisplay: false,
                isDuoFoldedCover: true
            )
        )
        XCTAssertTrue(
            PlaybackDetailSystemChromePolicy.propagatesStatusBarHiddenToRoot(
                isDuoInnerDisplay: false,
                isDuoFoldedCover: false,
                isPadDisplay: true
            )
        )
    }

    func testStatusBarBridgeCoordinatesEnterExitAndInteractiveCancelContrast() {
        var contrastEvents = [Bool]()
        let interactiveCoordinator = StatusBarMockTransitionCoordinator()
        let controller = StatusBarStyleBridge.Controller(
            style: .lightContent,
            isHidden: false,
            disablesVerticalBar: false,
            hidesHomeIndicator: false,
            onContrastActiveChange: { contrastEvents.append($0) }
        )
        let rootVC = UIViewController()
        let detailVC = StatusBarTransitionHostViewController(coordinator: interactiveCoordinator)
        detailVC.addChild(controller)
        detailVC.view.addSubview(controller.view)
        controller.didMove(toParent: detailVC)

        let nav = UINavigationController(rootViewController: rootVC)
        nav.loadViewIfNeeded()
        nav.viewControllers = [rootVC, detailVC]
        detailVC.loadViewIfNeeded()
        controller.loadViewIfNeeded()

        controller.beginAppearanceTransition(true, animated: false)
        XCTAssertEqual(contrastEvents, [true])
        XCTAssertEqual(nav.navigationBar.barStyle, .black)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .dark)
        controller.endAppearanceTransition()
        interactiveCoordinator.completeTransition(cancelled: false)
        XCTAssertEqual(contrastEvents, [true])

        // Simulate interactive pop from nav stack (detailVC no longer topViewController).
        interactiveCoordinator.isInteractive = true
        interactiveCoordinator.isCancelled = false
        nav.viewControllers = [rootVC]
        controller.beginAppearanceTransition(false, animated: true)
        XCTAssertEqual(contrastEvents, [true, false])
        XCTAssertEqual(nav.navigationBar.barStyle, .default)

        // Cancel interactive swipe-back -> contrast & black bar must restore immediately.
        nav.viewControllers = [rootVC, detailVC]
        interactiveCoordinator.finishInteraction(cancelled: true)
        interactiveCoordinator.completeTransition(cancelled: true)
        XCTAssertEqual(contrastEvents, [true, false, true])
        XCTAssertEqual(nav.navigationBar.barStyle, .black)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .dark)
    }

    func testStatusBarBridgePreservesNavigationBarOwnershipAcrossStackedDetailRoutes() {
        var eventsA = [Bool]()
        var eventsB = [Bool]()
        let controllerA = StatusBarStyleBridge.Controller(
            style: .lightContent,
            isHidden: false,
            disablesVerticalBar: false,
            hidesHomeIndicator: false,
            onContrastActiveChange: { eventsA.append($0) }
        )
        let controllerB = StatusBarStyleBridge.Controller(
            style: .lightContent,
            isHidden: false,
            disablesVerticalBar: false,
            hidesHomeIndicator: false,
            onContrastActiveChange: { eventsB.append($0) }
        )
        let rootVC = UIViewController()
        let vcA = UIViewController()
        vcA.addChild(controllerA)
        vcA.view.addSubview(controllerA.view)
        controllerA.didMove(toParent: vcA)
        let vcB = UIViewController()
        vcB.addChild(controllerB)
        vcB.view.addSubview(controllerB.view)
        controllerB.didMove(toParent: vcB)

        let nav = UINavigationController(rootViewController: rootVC)
        nav.loadViewIfNeeded()

        // Push A on root.
        nav.viewControllers = [rootVC, vcA]
        controllerA.viewWillAppear(true)
        XCTAssertEqual(eventsA, [true])
        XCTAssertEqual(nav.navigationBar.barStyle, .black)

        // Push B on A: B takes ownership before A's viewWillDisappear runs.
        nav.viewControllers = [rootVC, vcA, vcB]
        controllerB.viewWillAppear(true)
        controllerA.viewWillDisappear(true)
        XCTAssertEqual(eventsB, [true])
        XCTAssertEqual(eventsA, [true, false])
        XCTAssertEqual(nav.navigationBar.barStyle, .black)

        // Pop B back to A: A re-acquires ownership before B's viewWillDisappear runs.
        nav.viewControllers = [rootVC, vcA]
        controllerA.viewWillAppear(true)
        controllerB.viewWillDisappear(true)
        XCTAssertEqual(eventsA, [true, false, true])
        XCTAssertEqual(eventsB, [true, false])
        XCTAssertEqual(nav.navigationBar.barStyle, .black)

        // Pop A back to plain root: nav bar restores to .default.
        nav.viewControllers = [rootVC]
        controllerA.viewWillDisappear(true)
        XCTAssertEqual(eventsA, [true, false, true, false])
        XCTAssertEqual(nav.navigationBar.barStyle, .default)
    }

    func testStatusBarBridgeKeepsContrastActiveWhenCoveredByPresentedModal() {
        var contrastEvents = [Bool]()
        let controller = StatusBarStyleBridge.Controller(
            style: .lightContent,
            isHidden: false,
            disablesVerticalBar: false,
            hidesHomeIndicator: false,
            onContrastActiveChange: { contrastEvents.append($0) }
        )
        let rootVC = UIViewController()
        let detailVC = UIViewController()
        detailVC.addChild(controller)
        detailVC.view.addSubview(controller.view)
        controller.didMove(toParent: detailVC)

        let nav = UINavigationController(rootViewController: rootVC)
        nav.loadViewIfNeeded()
        nav.viewControllers = [rootVC, detailVC]

        controller.viewWillAppear(true)
        XCTAssertEqual(contrastEvents, [true])
        XCTAssertEqual(nav.navigationBar.barStyle, .black)

        // Covered by modal while detailVC remains topViewController of nav -> contrast stays active.
        controller.viewWillDisappear(true)
        XCTAssertEqual(contrastEvents, [true])
        XCTAssertEqual(nav.navigationBar.barStyle, .black)
    }

    func testFullscreenStageRestoresStatusBarDuringLandscapeToPortraitTransition() async throws {
        let mediaURL = try await makeLocalTestVideo()
        defer { try? FileManager.default.removeItem(at: mediaURL) }

        let engine = AVPlayerHLSBridgeEngine()
        let player = PlayerStateViewModel(
            videoURL: mediaURL,
            audioURL: nil,
            title: "Status bar stage probe",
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
                title: "Status bar stage probe",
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
            from: Data(#"{"bvid":"BV1STAGEBAR","aid":1002,"cid":2003,"title":"Stage bar probe","duration":10,"dimension":{"width":1920,"height":1080}}"#.utf8)
        )
        let detailVM = VideoDetailViewModel(
            seedVideo: video,
            api: dependencies.api,
            libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore,
            sponsorBlockService: dependencies.sponsorBlockService
        )
        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        let rotationCoordinator = PlaybackRotationCoordinator()
        let host = VideoDetailShellSurfaceHost(
            playerViewModel: player,
            detailViewModel: detailVM,
            dependencies: dependencies,
            runtimeSettings: runtimeSettings,
            rotationCoordinator: rotationCoordinator,
            onShowMoreControls: { $0() },
            onDismissMoreControls: {},
            onRequestFullscreen: {},
            onExitFullscreen: {},
            onToggleDanmaku: {},
            onShowDanmakuSettings: {}
        )

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bridgeVC = UIViewController()
        bridgeVC.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        bridgeVC.view.addSubview(host)
        host.frame = CGRect(x: 0, y: 62, width: 402, height: 226)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = bridgeVC
        window.makeKeyAndVisible()
        defer {
            host.tearDown()
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
        }

        var immersiveEvents = [Bool]()
        let stage = VideoFullscreenStageController(
            bridgeController: bridgeVC,
            rotationCoordinator: rotationCoordinator,
            libraryStore: dependencies.libraryStore,
            onImmersiveChanged: { immersiveEvents.append($0) },
            onStageActiveChanged: { _ in },
            expectedPortraitInlineFrameProvider: { _, _ in CGRect(x: 0, y: 62, width: 402, height: 226) }
        )
        defer { stage.forceAbortAndRestore() }

        let enterCoordinator = StatusBarMockTransitionCoordinator()
        stage.handlePhysicalRotationToLandscape(
            surfaceHost: host,
            to: CGSize(width: 874, height: 402),
            with: enterCoordinator
        )
        XCTAssertEqual(immersiveEvents, [true])
        enterCoordinator.completeTransition(cancelled: false)

        // Exiting landscape -> portrait must restore status bar synchronously at rotation start (before completion).
        let exitCoordinator = StatusBarMockTransitionCoordinator()
        stage.handleViewWillTransition(to: CGSize(width: 402, height: 874), with: exitCoordinator)
        XCTAssertEqual(immersiveEvents, [true, false])

        // Cancelling the exit rotation restores hidden status bar chrome.
        exitCoordinator.completeTransition(cancelled: true)
        XCTAssertEqual(immersiveEvents, [true, false, true])
    }

    func testFullscreenStageRotationHidesPlaybackControlsAndKeepsThemHiddenAfterCompletion() async throws {
        let dependencies = AppDependencies()
        let player = PlayerStateViewModel(
            videoURL: nil,
            audioURL: nil,
            title: "Rotation controls hide probe",
            referer: "https://www.bilibili.com",
            engine: PlayerLifecycleEngineSpy(isPlaying: true)
        )
        let video = try JSONDecoder().decode(
            VideoItem.self,
            from: Data(#"{"bvid":"BV1ROTCTRL","aid":1003,"cid":2004,"title":"Rotation controls hide probe","duration":10,"dimension":{"width":1920,"height":1080}}"#.utf8)
        )
        let detailVM = VideoDetailViewModel(
            seedVideo: video,
            api: dependencies.api,
            libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore,
            sponsorBlockService: dependencies.sponsorBlockService
        )
        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        let rotationCoordinator = PlaybackRotationCoordinator()
        let host = VideoDetailShellSurfaceHost(
            playerViewModel: player,
            detailViewModel: detailVM,
            dependencies: dependencies,
            runtimeSettings: runtimeSettings,
            rotationCoordinator: rotationCoordinator,
            onShowMoreControls: { $0() },
            onDismissMoreControls: {},
            onRequestFullscreen: {},
            onExitFullscreen: {},
            onToggleDanmaku: {},
            onShowDanmakuSettings: {}
        )

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let bridgeVC = UIViewController()
        bridgeVC.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        bridgeVC.view.addSubview(host)
        host.frame = CGRect(x: 0, y: 62, width: 402, height: 226)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = bridgeVC
        window.makeKeyAndVisible()
        defer {
            host.tearDown()
            window.isHidden = true
            window.rootViewController = nil
            player.stop()
        }

        let stage = VideoFullscreenStageController(
            bridgeController: bridgeVC,
            rotationCoordinator: rotationCoordinator,
            libraryStore: dependencies.libraryStore,
            onImmersiveChanged: { _ in },
            onStageActiveChanged: { _ in },
            expectedPortraitInlineFrameProvider: { _, _ in CGRect(x: 0, y: 62, width: 402, height: 226) }
        )
        defer { stage.forceAbortAndRestore() }

        let visibility = host.playbackControlsVisibilityForTesting
        XCTAssertTrue(visibility.isVisible)
        XCTAssertEqual(visibility.opacity, 1)

        // Portrait -> landscape rotation hides controls synchronously and keeps them hidden after completion.
        let enterCoordinator = StatusBarMockTransitionCoordinator()
        stage.handlePhysicalRotationToLandscape(
            surfaceHost: host,
            to: CGSize(width: 874, height: 402),
            with: enterCoordinator
        )
        XCTAssertFalse(visibility.isVisible)
        XCTAssertEqual(visibility.opacity, 0)
        XCTAssertFalse(visibility.acceptsHitTesting)

        enterCoordinator.completeTransition(cancelled: false)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(visibility.isVisible)
        XCTAssertEqual(visibility.opacity, 0)
        XCTAssertFalse(visibility.acceptsHitTesting)

        // User reveals controls in landscape, then rotates back to portrait -> controls must hide and stay hidden.
        visibility.show(scheduleAutoHide: false, animated: false, showsPlaybackControls: true)
        XCTAssertTrue(visibility.isVisible)

        let exitCoordinator = StatusBarMockTransitionCoordinator()
        stage.handleViewWillTransition(to: CGSize(width: 402, height: 874), with: exitCoordinator)
        XCTAssertFalse(visibility.isVisible)
        XCTAssertEqual(visibility.opacity, 0)
        XCTAssertFalse(visibility.acceptsHitTesting)

        exitCoordinator.completeTransition(cancelled: false)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(visibility.isVisible)
        XCTAssertEqual(visibility.opacity, 0)
        XCTAssertFalse(visibility.acceptsHitTesting)
    }

    func testLiveRoomShellUpdatesStatusBarAndSystemChromeSynchronouslyOnRotationStart() {
        let dependencies = AppDependencies()
        let room = LiveRoom(
            roomID: 123456,
            title: "直播状态栏测试",
            uname: "测试主播",
            uid: 1,
            face: nil,
            cover: nil,
            keyframe: nil,
            online: 100,
            areaName: nil,
            parentAreaName: nil,
            liveStatus: 1
        )
        let viewModel = LiveRoomViewModel(seedRoom: room, api: dependencies.api, libraryStore: dependencies.libraryStore)
        var chromeEvents = [Bool]()
        let controller = LiveRoomShellViewController(
            viewModel: viewModel,
            dependencies: dependencies,
            usesTransparentNavigationBar: true,
            onSystemChromeVisibilityChange: { chromeEvents.append($0) },
            onOpenAnchorProfile: { _ in }
        )
        controller.setVideoAspectRatioForTesting(16.0 / 9.0)
        controller.traitOverrides.userInterfaceIdiom = .phone
        controller.traitOverrides.horizontalSizeClass = .compact
        controller.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        controller.loadViewIfNeeded()

        XCTAssertEqual(controller.preferredStatusBarUpdateAnimation, .fade)
        XCTAssertFalse(controller.prefersStatusBarHidden)

        let toLandscape = StatusBarMockTransitionCoordinator()
        controller.viewWillTransition(to: CGSize(width: 874, height: 402), with: toLandscape)
        XCTAssertTrue(controller.prefersStatusBarHidden)
        XCTAssertEqual(chromeEvents, [true])
        controller.view.frame = CGRect(x: 0, y: 0, width: 874, height: 402)
        toLandscape.completeTransition(cancelled: false)

        let toPortrait = StatusBarMockTransitionCoordinator()
        controller.viewWillTransition(to: CGSize(width: 402, height: 874), with: toPortrait)
        XCTAssertFalse(controller.prefersStatusBarHidden)
        XCTAssertEqual(chromeEvents, [true, false])
        controller.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        toPortrait.completeTransition(cancelled: false)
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

private final class NoopTransitionCoordinator: NSObject, UIViewControllerTransitionCoordinator {
    var isAnimated: Bool { false }
    var presentationStyle: UIModalPresentationStyle { .none }
    var initiallyInteractive: Bool { false }
    var isInterruptible: Bool { false }
    var isInteractive: Bool { false }
    var isCancelled: Bool { false }
    var transitionDuration: TimeInterval { 0 }
    var percentComplete: CGFloat { 0 }
    var completionVelocity: CGFloat { 0 }
    var completionCurve: UIView.AnimationCurve { .linear }
    var containerView: UIView { UIView() }
    var targetTransform: CGAffineTransform { .identity }
    func viewController(forKey _: UITransitionContextViewControllerKey) -> UIViewController? { nil }
    func view(forKey _: UITransitionContextViewKey) -> UIView? { nil }
    func animate(alongsideTransition _: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
                 completion _: ((UIViewControllerTransitionCoordinatorContext) -> Void)?) -> Bool { true }
    func animateAlongsideTransition(in _: UIView?,
                                    animation _: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
                                    completion _: ((UIViewControllerTransitionCoordinatorContext) -> Void)?) -> Bool { true }
    func notifyWhenInteractionEnds(_ _: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}
    func notifyWhenInteractionChanges(_ _: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}
}

private final class CompletingTransitionCoordinator: NSObject, UIViewControllerTransitionCoordinator {
    var isAnimated: Bool { true }
    var presentationStyle: UIModalPresentationStyle { .none }
    var initiallyInteractive: Bool { false }
    var isInterruptible: Bool { false }
    var isInteractive: Bool { false }
    var isCancelled: Bool { false }
    var transitionDuration: TimeInterval { 0.25 }
    var percentComplete: CGFloat { 1 }
    var completionVelocity: CGFloat { 1 }
    var completionCurve: UIView.AnimationCurve { .easeInOut }
    var containerView: UIView { UIView() }
    var targetTransform: CGAffineTransform { .identity }
    func viewController(forKey _: UITransitionContextViewControllerKey) -> UIViewController? { nil }
    func view(forKey _: UITransitionContextViewKey) -> UIView? { nil }
    func animate(
        alongsideTransition animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)?
    ) -> Bool {
        animation?(self)
        completion?(self)
        return true
    }
    func animateAlongsideTransition(
        in _: UIView?,
        animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)?
    ) -> Bool {
        animation?(self)
        completion?(self)
        return true
    }
    func notifyWhenInteractionEnds(_ _: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}
    func notifyWhenInteractionChanges(_ _: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {}
}

private final class StatusBarMockTransitionCoordinator: NSObject, UIViewControllerTransitionCoordinator {
    var acceptsAnimations = true
    var isAnimated: Bool = true
    var presentationStyle: UIModalPresentationStyle = .none
    var initiallyInteractive: Bool = false
    var isInterruptible: Bool = true
    var isInteractive: Bool = false
    var isCancelled: Bool = false
    var transitionDuration: TimeInterval = 0.25
    var percentComplete: CGFloat = 0
    var completionVelocity: CGFloat = 1
    var completionCurve: UIView.AnimationCurve = .easeInOut
    var containerView: UIView = UIView()
    var targetTransform: CGAffineTransform = .identity
    private var alongsideAnimations = [(UIViewControllerTransitionCoordinatorContext) -> Void]()
    private var completions = [(UIViewControllerTransitionCoordinatorContext) -> Void]()
    private var interactionCallbacks = [(UIViewControllerTransitionCoordinatorContext) -> Void]()

    func viewController(forKey _: UITransitionContextViewControllerKey) -> UIViewController? { nil }
    func view(forKey _: UITransitionContextViewKey) -> UIView? { nil }
    func animate(
        alongsideTransition animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)?
    ) -> Bool {
        if acceptsAnimations, let animation { alongsideAnimations.append(animation) }
        if let completion { completions.append(completion) }
        return acceptsAnimations
    }
    func animateAlongsideTransition(
        in _: UIView?,
        animation: ((UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((UIViewControllerTransitionCoordinatorContext) -> Void)?
    ) -> Bool {
        if let animation { alongsideAnimations.append(animation) }
        if let completion { completions.append(completion) }
        return true
    }
    func notifyWhenInteractionEnds(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {
        interactionCallbacks.append(handler)
    }
    func notifyWhenInteractionChanges(_ handler: @escaping (UIViewControllerTransitionCoordinatorContext) -> Void) {
        interactionCallbacks.append(handler)
    }
    func finishInteraction(cancelled: Bool) {
        isCancelled = cancelled
        isInteractive = false
        let callbacks = interactionCallbacks
        interactionCallbacks.removeAll()
        for callback in callbacks { callback(self) }
    }
    func completeTransition(cancelled: Bool) {
        isCancelled = cancelled
        for animation in alongsideAnimations { animation(self) }
        alongsideAnimations.removeAll()
        let pendingCompletions = completions
        completions.removeAll()
        for completion in pendingCompletions { completion(self) }
    }
}

private final class StatusBarTransitionHostViewController: UIViewController {
    private let mockCoordinator: UIViewControllerTransitionCoordinator
    init(coordinator: UIViewControllerTransitionCoordinator) {
        self.mockCoordinator = coordinator
        super.init(nibName: nil, bundle: nil)
    }
    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var transitionCoordinator: UIViewControllerTransitionCoordinator? { mockCoordinator }
}
