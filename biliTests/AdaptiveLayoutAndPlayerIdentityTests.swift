import AVFoundation
import Combine
import SwiftUI
import UIKit
import XCTest

@testable import bili

@MainActor final class AdaptiveLayoutAndPlayerIdentityTests: XCTestCase {
    func testDetailToolbarResolvesWindowWidthToleranceAndVerticalRail() {
        func resolve(_ width: CGFloat, trailing: CGFloat = 0, windowRail: Bool = false)
            -> VideoDetailBottomToolbarModifier.ToolbarGeometry
        {
            VideoDetailBottomToolbarModifier.resolveToolbarGeometry(
                input: AdaptiveGeometryInput(size: CGSize(width: 650, height: 560),
                    safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: trailing)),
                windowSize: CGSize(width: width, height: 560), windowUsesVerticalRail: windowRail,
                horizontalSizeClass: .regular)
        }
        XCTAssertTrue(resolve(746).isTwoColumnSplit)
        XCTAssertFalse(resolve(747).isTwoColumnSplit)
        XCTAssertFalse(resolve(650).usesVerticalRightRail)
        XCTAssertTrue(resolve(650, trailing: 60).usesVerticalRightRail)
        XCTAssertTrue(resolve(650, windowRail: true).usesVerticalRightRail)
    }

    func testViewportModesRespectWindowWidthGridHeightAndScrollMargins() {
        let input = AdaptiveGeometryInput(
            size: CGSize(width: 390.8, height: 720.5),
            safeAreaInsets: EdgeInsets(top: 30, leading: 8, bottom: 12, trailing: 60))
        func resolve(_ kind: AdaptiveViewportGeometry.Kind, window: CGSize? = nil) -> AdaptiveViewportGeometry {
            AdaptiveLayoutPolicy.viewport(for: input, kind: kind, windowSize: window, windowInsets: nil, idiom: .phone)
        }
        XCTAssertEqual(resolve(.content).safeSize, CGSize(width: 322, height: 720.5))
        XCTAssertEqual(resolve(.grid).safeSize, CGSize(width: 322, height: 762))
        XCTAssertEqual(resolve(.grid).trailingChromeClearance, 0)
        XCTAssertEqual(resolve(.scrollMargins).trailingChromeClearance, 60)
        for width in [480, 640] {
            let window = CGSize(width: CGFloat(width), height: 888)
            XCTAssertEqual(resolve(.content, window: window).safeSize.width, CGFloat(width - 8))
            XCTAssertEqual(resolve(.scrollMargins, window: window).trailingChromeClearance, 0)
        }
    }

    func testAdaptiveLayoutPolicyBreakpointsAndExperimentFallback() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.widthTier(
                containerSize: CGSize(width: 390, height: 844), horizontalSizeClass: .compact), .compact)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.widthTier(
                containerSize: CGSize(width: 956, height: 440), horizontalSizeClass: .compact), .compact)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.widthTier(
                containerSize: CGSize(width: 680, height: 800), horizontalSizeClass: .regular), .medium)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.widthTier(
                containerSize: CGSize(width: 1024, height: 1366), horizontalSizeClass: .regular), .expanded)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.widthTier(
                containerSize: CGSize(width: 1366, height: 1024), horizontalSizeClass: .regular), .wide)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.widthTier(
                containerSize: CGSize(width: 1366, height: 1024), horizontalSizeClass: .regular, adaptiveEnabled: false),
            .compact)
    }
    func testHomeFeedLayoutMetricsAdaptsColumnsWithoutAffectingCompact() {
        for mode in [HomeFeedLayout.doubleColumn, .borderedDoubleColumn] {
            let isBordered = mode == .borderedDoubleColumn
            let compact = HomeFeedLayoutMetrics(
                mode: mode, containerWidth: 390, viewportHeight: 844, horizontalSizeClass: .compact)
            XCTAssertEqual(compact.doubleColumns.count, 2)
            XCTAssertEqual(compact.feedHorizontalPadding, 12)
            XCTAssertEqual(compact.singleColumnHorizontalPadding, 16)
            XCTAssertEqual(compact.doubleColumnSpacing, 10)
            XCTAssertEqual(compact.feedSpacing, isBordered ? 14 : 18)
            XCTAssertEqual(compact.effectivePageHorizontalPadding, 12)
            XCTAssertNil(compact.maxContentWidth)
            let largePhone = HomeFeedLayoutMetrics(
                mode: mode, containerWidth: 440, viewportHeight: 956, horizontalSizeClass: .compact)
            XCTAssertEqual(largePhone.doubleColumns.count, 2)
            XCTAssertEqual(largePhone.feedHorizontalPadding, 12)
            XCTAssertEqual(largePhone.doubleColumnSpacing, 10)
            let uploaderAligned = HomeFeedLayoutMetrics(
                mode: mode, containerWidth: 390, viewportHeight: 844, horizontalSizeClass: .compact,
                usesCompactMediaGridInset: false)
            XCTAssertEqual(uploaderAligned.feedHorizontalPadding, 16)
            XCTAssertEqual(uploaderAligned.doubleColumnSpacing, 10)
        }
        let compactSingle = HomeFeedLayoutMetrics(
            mode: .singleColumn, containerWidth: 390, viewportHeight: 844, horizontalSizeClass: .compact)
        XCTAssertEqual(compactSingle.singleColumnHorizontalPadding, 16)
        XCTAssertEqual(compactSingle.effectivePageHorizontalPadding, 16)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.horizontalInset(for: 844, horizontalSizeClass: .compact, containerHeight: 390), 16)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.horizontalInset(for: 956, horizontalSizeClass: .compact, containerHeight: 440), 16)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.mediaGridHorizontalInset(for: 844, horizontalSizeClass: .compact, containerHeight: 390),
            12)
        let duoFolded = HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: 466, viewportHeight: 678, horizontalSizeClass: .compact)
        XCTAssertEqual(duoFolded.doubleColumns.count, 2)
        XCTAssertEqual(duoFolded.feedHorizontalPadding, 12)
        XCTAssertEqual(duoFolded.doubleColumnSpacing, 10)
        let duoInnerPortrait = HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: 669, viewportHeight: 951, horizontalSizeClass: .regular)
        XCTAssertEqual(duoInnerPortrait.doubleColumns.count, 3)
        XCTAssertEqual(duoInnerPortrait.feedHorizontalPadding, 24)
        XCTAssertEqual(duoInnerPortrait.doubleColumnSpacing, 14)
        XCTAssertEqual(duoInnerPortrait.feedSpacing, 20)
        let duoInnerPortraitBordered = HomeFeedLayoutMetrics(
            mode: .borderedDoubleColumn, containerWidth: 669, viewportHeight: 951, horizontalSizeClass: .regular)
        XCTAssertEqual(duoInnerPortraitBordered.doubleColumns.count, 3)
        XCTAssertEqual(duoInnerPortraitBordered.doubleColumnSpacing, 12)
        XCTAssertEqual(duoInnerPortraitBordered.feedSpacing, 16)
        let duoInnerLandscape = HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: 951, viewportHeight: 669, horizontalSizeClass: .regular)
        XCTAssertEqual(duoInnerLandscape.doubleColumns.count, 4)
        XCTAssertEqual(duoInnerLandscape.feedHorizontalPadding, 28)
        let duoInnerLandscapeBordered = HomeFeedLayoutMetrics(
            mode: .borderedDoubleColumn, containerWidth: 951, viewportHeight: 669, horizontalSizeClass: .regular)
        XCTAssertEqual(duoInnerLandscapeBordered.doubleColumns.count, 4)
        let ipadMiniPortrait = HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: 744, viewportHeight: 1133, horizontalSizeClass: .regular)
        XCTAssertEqual(ipadMiniPortrait.doubleColumns.count, 3)
        XCTAssertEqual(ipadMiniPortrait.feedHorizontalPadding, 24)
        let ipad11Landscape = HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: 1194, viewportHeight: 834, horizontalSizeClass: .regular)
        XCTAssertEqual(ipad11Landscape.doubleColumns.count, 4)
        let ipadPortrait = HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: 1024, viewportHeight: 1366, horizontalSizeClass: .regular)
        XCTAssertEqual(ipadPortrait.doubleColumns.count, 3)
        let ipadLandscape = HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: 1366, viewportHeight: 1024, horizontalSizeClass: .regular)
        XCTAssertEqual(ipadLandscape.doubleColumns.count, 4)
        XCTAssertEqual(ipadLandscape.feedHorizontalPadding, 32)
        XCTAssertEqual(ipadLandscape.maxContentWidth, AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
    }
    func testVideoDetailShellLayoutResolvesTwoColumnSplitAndRevertsToCompact() {
        let compact = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 390, height: 844), safeAreaTop: 59, safeAreaBottom: 34,
            videoAspectRatio: 16.0 / 9.0, currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: false,
            isPortraitFullscreen: false, horizontalSizeClass: .compact)
        XCTAssertEqual(compact.adaptiveMode, .compactStacked)
        XCTAssertEqual(compact.playerFrame.width, 390)
        XCTAssertEqual(compact.contentFrame.minX, 0)
        XCTAssertGreaterThan(compact.contentTopInset ?? 0, 200)
        let ipadPortrait = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 1024, height: 1366), safeAreaTop: 24, safeAreaBottom: 20,
            videoAspectRatio: 16.0 / 9.0, currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: false,
            isPortraitFullscreen: false, horizontalSizeClass: .regular)
        XCTAssertEqual(ipadPortrait.adaptiveMode, .compactStacked)
        XCTAssertEqual(ipadPortrait.playerFrame.width, 1024)
        let split = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 1366, height: 1024), safeAreaTop: 24, safeAreaBottom: 20,
            videoAspectRatio: 16.0 / 9.0, currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: false,
            isPortraitFullscreen: false, horizontalSizeClass: .regular)
        XCTAssertEqual(split.adaptiveMode, .twoColumnSplit)
        XCTAssertFalse(split.usesFullscreenLayout)
        XCTAssertEqual(split.contentTopInset, 0)
        XCTAssertEqual(split.contentFrame.minY, 0)
        XCTAssertEqual(split.contentFrame.height, 1024)
        XCTAssertEqual(split.playerFrame.minX, 0)
        XCTAssertEqual(split.playerFrame.minY, 24)
        XCTAssertEqual(split.playerFrame.width, 946, accuracy: 0.5)
        XCTAssertEqual(split.playerFrame.height, 532, accuracy: 0.5)
        XCTAssertEqual(split.detailContentFrame.minX, 0)
        XCTAssertEqual(split.detailContentFrame.minY, split.playerFrame.maxY, accuracy: 0.5)
        XCTAssertEqual(split.detailContentFrame.width, split.playerFrame.width, accuracy: 0.5)
        XCTAssertEqual(split.detailContentFrame.height, 468, accuracy: 0.5)
        XCTAssertEqual(split.contentFrame.minX, split.playerFrame.width, accuracy: 0.5)
        XCTAssertEqual(split.contentFrame.width, 420, accuracy: 0.5)
        XCTAssertEqual(split.danmakuCanvasSize, split.playerFrame.size)
        let duoInnerLandscape = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 951, height: 669), safeAreaTop: 0, safeAreaBottom: 20,
            videoAspectRatio: 16.0 / 9.0, currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: false,
            isPortraitFullscreen: false, horizontalSizeClass: .regular)
        XCTAssertEqual(duoInnerLandscape.adaptiveMode, .twoColumnSplit)
        XCTAssertEqual(duoInnerLandscape.contentFrame.minY, 0)
        XCTAssertEqual(duoInnerLandscape.contentFrame.height, 669)
        XCTAssertEqual(duoInnerLandscape.contentFrame.width, 323, accuracy: 0.5)
        XCTAssertEqual(duoInnerLandscape.playerFrame.minY, 0)
        XCTAssertEqual(duoInnerLandscape.playerFrame.width, 628, accuracy: 0.5)
        XCTAssertEqual(duoInnerLandscape.playerFrame.height, 353, accuracy: 0.5)
        XCTAssertEqual(duoInnerLandscape.detailContentFrame.height, 316, accuracy: 0.5)
        let duoVerticalRailSplit = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 867, height: 669), safeAreaTop: 0, safeAreaBottom: 0,
            videoAspectRatio: 9.0 / 16.0, currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: false,
            isPortraitFullscreen: false, horizontalSizeClass: .regular)
        XCTAssertEqual(duoVerticalRailSplit.adaptiveMode, .twoColumnSplit)
        XCTAssertEqual(duoVerticalRailSplit.contentFrame.width, 320, accuracy: 0.5)
        XCTAssertEqual(duoVerticalRailSplit.playerFrame.width, 547, accuracy: 0.5)
        XCTAssertEqual(duoVerticalRailSplit.playerFrame.height, 308, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(duoVerticalRailSplit.detailContentFrame.height, 350)
        XCTAssertEqual(AdaptiveLayoutPolicy.videoDetailRelatedColumnCount(for: 946), 2)
        XCTAssertEqual(AdaptiveLayoutPolicy.videoDetailRelatedColumnCount(for: 788), 2)
        XCTAssertEqual(AdaptiveLayoutPolicy.videoDetailRelatedColumnCount(for: 628), 1)
        XCTAssertEqual(AdaptiveLayoutPolicy.videoDetailRelatedColumnCount(for: 547), 1)
        XCTAssertEqual(AdaptiveLayoutPolicy.videoDetailRelatedColumnCount(for: 946, isAccessibilityDynamicType: true), 1)
        let narrowSplit = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 500, height: 1024), safeAreaTop: 24, safeAreaBottom: 20,
            videoAspectRatio: 16.0 / 9.0, currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: false,
            isPortraitFullscreen: false, horizontalSizeClass: .compact)
        XCTAssertEqual(narrowSplit.adaptiveMode, .compactStacked)
    }
    func testVideoDetailContainerPreservesPlayerAndSurfaceIdentityAcrossContinuousResizing() async throws {
        let mediaURL = try await makeLocalTestVideo()
        defer { try? FileManager.default.removeItem(at: mediaURL) }
        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                """
                {"bvid":"BVAdaptiveIdentityProbe","title":"Adaptive identity probe","cid":101,"dimension":{"width":1920,"height":1080,"rotate":0}}
                """.utf8))
        let detailVM = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        let engine = AVPlayerHLSBridgeEngine()
        let playerVM = PlayerStateViewModel(
            videoURL: mediaURL, audioURL: nil, title: video.title, referer: "https://www.bilibili.com", engine: engine)
        let variant = PlayVariant(
            quality: 80, title: "1080P", videoURL: mediaURL, audioURL: nil, videoStream: nil, audioStream: nil,
            codec: "AVC", resolution: nil, frameRate: "24", bandwidth: 2_000_000, isHDR: false, badge: nil)
        detailVM.playVariants = [variant]
        detailVM.selectedPlayVariant = variant
        detailVM.state = .loaded
        detailVM.playURLState = .loaded
        detailVM.installStablePlayerViewModel(
            playerVM, variant: variant,
            resumeCandidate: PlaybackResumeCandidate(time: 0, sourceTitle: "test", reason: "test", cid: 101),
            resumeTime: 0, playbackRate: .x10, shouldAutoplay: true, playbackHandoffSource: nil)
        try await engine.prepare(
            source: PlayerStreamSource(
                metricsID: UUID().uuidString, videoURL: mediaURL, audioURL: nil, videoStream: nil, audioStream: nil,
                alternateVideoRenditions: [], referer: "https://www.bilibili.com", httpHeaders: [:], title: video.title,
                durationHint: 12, isLiveStream: false, isLiveHLS: false, liveHLSFormat: nil, resumeTime: 0,
                dynamicRange: .sdr, cdnPreference: .automatic))
        playerVM.play()
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        let coordinator = PlaybackRotationCoordinator()
        let containerModel = VideoDetailSwiftUIContainerModel(
            viewModel: detailVM, initialVideo: video, runtimeSettings: runtime, rotationCoordinator: coordinator,
            initialContentTab: .detail)
        let root = VideoDetailSwiftUIContainer(
            viewModel: detailVM, model: containerModel, runtimeSettings: runtime, rotationCoordinator: coordinator,
            selectedContentTab: .constant(.detail), sheetRoute: .constant(nil),
            splitColumnOverlay: VideoDetailSplitColumnOverlayController(), submitReply: { _, _, _ in },
            dependencies: dependencies, onShowNetworkDiagnostics: {}, onShowFavoriteFolders: {}, onShowCoinPicker: {},
            onOpenCommentComposer: { _ in }, onReply: { _ in }, openVideoOwnerRoute: nil, onShowMoreControls: { _ in },
            onDismissMoreControls: {}, onRequestFullscreen: { coordinator.setInPlaceFullscreen(true) },
            onExitFullscreen: { coordinator.setInPlaceFullscreen(false) }, onToggleDanmaku: {},
            onShowDanmakuSettings: {}, onNavigateBack: {})
        let controller = UIHostingController(
            rootView: root.environmentObject(dependencies).environmentObject(dependencies.libraryStore).environment(dependencies.libraryStore)
                .environmentObject(dependencies.sessionStore))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKey = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousKey?.makeKey()
            playerVM.stop()
        }
        let initialSurfaceHost = try await waitForSurfaceHost(in: window)
        for _ in 0..<40 {
            if playerVM.isPlaying { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(playerVM.isPlaying)
        let initialSurfaceHostID = ObjectIdentifier(initialSurfaceHost)
        let initialPlayerVMID = ObjectIdentifier(playerVM)
        let initialAVPlayerID = try XCTUnwrap(playerVM.debugAVPlayerIdentity)
        let initialAVPlayerItemID = try XCTUnwrap(playerVM.debugAVPlayerItemIdentity)
        let sizes: [(CGSize, Bool)] = [
            (CGSize(width: 680, height: 800), false),  // Duo unfolded narrow portrait
            (CGSize(width: 780, height: 760), false),  // Duo unfolded wide split
            (CGSize(width: 1024, height: 1366), false),  // iPad 13" portrait split
            (CGSize(width: 1366, height: 1024), false),  // iPad 13" landscape split
            (CGSize(width: 1366, height: 1024), true),  // iPad in-place fullscreen
            (CGSize(width: 1366, height: 1024), false),  // Exit fullscreen back to split
            (CGSize(width: 400, height: 1024), false),  // Narrow Slide Over / Duo cover
            (CGSize(width: 834, height: 1194), false),  // Re-expand to split
        ]
        for (index, entry) in sizes.enumerated() {
            if index == 2 {
                _ = engine.seek(toTime: 4)
            } else if index == 4 {
                playerVM.pause()
            } else if index == 6 { playerVM.play() }
            window.frame = CGRect(origin: .zero, size: entry.0)
            coordinator.setInPlaceFullscreen(entry.1)
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
            let currentSurfaceHost = try XCTUnwrap(findSurfaceHost(in: window))
            XCTAssertEqual(
                ObjectIdentifier(currentSurfaceHost), initialSurfaceHostID,
                "Surface host recreated at step \(index) size=\(entry.0)")
            XCTAssertEqual(ObjectIdentifier(try XCTUnwrap(containerModel.surfacePlayerViewModel)), initialPlayerVMID)
            XCTAssertEqual(playerVM.debugAVPlayerIdentity, initialAVPlayerID, "AVPlayer recreated at step \(index)")
            XCTAssertEqual(
                playerVM.debugAVPlayerItemIdentity, initialAVPlayerItemID, "AVPlayerItem recreated at step \(index)")
            if index == 4 || index == 5 {
                XCTAssertFalse(
                    playerVM.isPlaying, "Paused intent should stay paused across layout change at step \(index)")
            } else {
                if index == 6 {
                    for _ in 0..<20 {
                        if playerVM.isPlaying { break }
                        try await Task.sleep(for: .milliseconds(25))
                    }
                }
                XCTAssertTrue(playerVM.isPlaying, "Playing intent should remain active at step \(index)")
            }
        }
    }
    func testOrientationLockAllowsLandscapeOnRegularOrPadWindowAndLocksCompactPhone() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let compactWindow = UIWindow(windowScene: scene)
        compactWindow.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        compactWindow.traitOverrides.horizontalSizeClass = .compact
        compactWindow.traitOverrides.userInterfaceIdiom = .phone
        XCTAssertFalse(AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: compactWindow))
        XCTAssertEqual(AppOrientationLock.resolvedSupportedOrientations(for: compactWindow), .portrait)
        let regularPhoneWindow = UIWindow(windowScene: scene)
        regularPhoneWindow.frame = CGRect(x: 0, y: 0, width: 780, height: 760)
        regularPhoneWindow.traitOverrides.horizontalSizeClass = .regular
        regularPhoneWindow.traitOverrides.userInterfaceIdiom = .phone
        XCTAssertTrue(AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: regularPhoneWindow))
        XCTAssertEqual(AppOrientationLock.resolvedSupportedOrientations(for: regularPhoneWindow), .allButUpsideDown)
        let landscapeMaxPhoneWindow = UIWindow(windowScene: scene)
        landscapeMaxPhoneWindow.frame = CGRect(x: 0, y: 0, width: 956, height: 440)
        landscapeMaxPhoneWindow.traitOverrides.horizontalSizeClass = .regular
        landscapeMaxPhoneWindow.traitOverrides.verticalSizeClass = .compact
        landscapeMaxPhoneWindow.traitOverrides.userInterfaceIdiom = .phone
        XCTAssertFalse(AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: landscapeMaxPhoneWindow))
        XCTAssertEqual(AppOrientationLock.resolvedSupportedOrientations(for: landscapeMaxPhoneWindow), .portrait)
        let padWindow = UIWindow(windowScene: scene)
        padWindow.frame = CGRect(x: 0, y: 0, width: 1024, height: 1366)
        padWindow.traitOverrides.horizontalSizeClass = .regular
        padWindow.traitOverrides.userInterfaceIdiom = .pad
        XCTAssertTrue(AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: padWindow))
        XCTAssertEqual(AppOrientationLock.resolvedSupportedOrientations(for: padWindow), .all)
    }
    func testVerticalTrailingChromeRailDetectsDuoCoverPortraitOnly() {
        // iPhone Duo cover display (portrait)
        XCTAssertTrue(
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                containerSize: CGSize(width: 466, height: 678),
                safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84)))
        // iPhone Duo unfolded inner display (landscape vertical-bar mode also renders trailing rail)
        XCTAssertTrue(
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                containerSize: CGSize(width: 951, height: 669),
                safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84)))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                containerSize: CGSize(width: 951, height: 669),
                safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 0)))
        // Standard iPhone portrait
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                containerSize: CGSize(width: 440, height: 956),
                safeAreaInsets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)))
        // iPhone Duo unfolded inner display (portrait)
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                containerSize: CGSize(width: 669, height: 951),
                safeAreaInsets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)))
        // Standard iPhone landscape (symmetric horizontal safe areas)
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                containerSize: CGSize(width: 956, height: 440),
                safeAreaInsets: EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)))
        // iPad landscape
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                containerSize: CGSize(width: 1366, height: 1024),
                safeAreaInsets: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)))
    }
    func testIsDuoUnfoldedInnerDisplayDetectsUnfoldedPhoneOnly() {
        XCTAssertTrue(
            AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: CGSize(width: 669, height: 951), userInterfaceIdiom: .phone))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: CGSize(width: 951, height: 669), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: CGSize(width: 466, height: 678), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: CGSize(width: 440, height: 956), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: CGSize(width: 956, height: 440), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: CGSize(width: 1024, height: 1366), userInterfaceIdiom: .pad))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.isDuoUnfoldedInnerDisplay(
                containerSize: CGSize(width: 1366, height: 1024), userInterfaceIdiom: .pad))
    }
    func testReadableHorizontalContentMarginCapsLargeScreensWithoutShrinkingPhones() {
        // Standard iPhone (390pt) and Duo cover (466pt) keep their base inset unchanged.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.readableHorizontalContentMargin(
                containerWidth: 390, baseInset: 20, maxContentWidth: AdaptiveLayoutPolicy.readableListMaxWidth,
                adaptiveEnabled: true), 20)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.readableHorizontalContentMargin(
                containerWidth: 466, baseInset: 20, maxContentWidth: AdaptiveLayoutPolicy.readableListMaxWidth,
                adaptiveEnabled: true), 20)
        // Duo unfolded inner landscape (951pt) centers readable 760pt content: (951 - 760) / 2 = 95.5 -> 95.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.readableHorizontalContentMargin(
                containerWidth: 951, baseInset: 20, maxContentWidth: AdaptiveLayoutPolicy.readableListMaxWidth,
                adaptiveEnabled: true), 95)
        // iPad 13" landscape (1366pt) centers 680pt form lists: (1366 - 680) / 2 = 343.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.readableHorizontalContentMargin(
                containerWidth: 1366, baseInset: 20, maxContentWidth: AdaptiveLayoutPolicy.formListMaxWidth,
                adaptiveEnabled: true), 343)
        // Disabling adaptive large-screen layout falls back to base inset.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.readableHorizontalContentMargin(
                containerWidth: 1366, baseInset: 20, maxContentWidth: AdaptiveLayoutPolicy.formListMaxWidth,
                adaptiveEnabled: false), 20)
    }
    func testDynamicWaterfallColumnCountAdaptsAcrossPhoneDuoAndIPadWidths() {
        XCTAssertEqual(AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(containerWidth: 390), 2)
        XCTAssertEqual(AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(containerWidth: 466), 2)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(
                containerWidth: 956, containerHeight: 440, horizontalSizeClass: .compact), 2)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(
                containerWidth: 669, containerHeight: 951, horizontalSizeClass: .regular), 3)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(
                containerWidth: 951, containerHeight: 669, horizontalSizeClass: .regular), 4)
        // iPad full-screen caps grid columns to 3 in portrait and 4 in landscape.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(
                containerWidth: 1032, containerHeight: 1376, horizontalSizeClass: .regular), 3)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(
                containerWidth: 1376, containerHeight: 1032, horizontalSizeClass: .regular), 4)
        XCTAssertEqual(AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(containerWidth: 1024), 4)
        XCTAssertEqual(AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(containerWidth: 1194), 4)
        XCTAssertEqual(AdaptiveLayoutPolicy.dynamicWaterfallColumnCount(containerWidth: 1366), 4)
    }
    func testDynamicWaterfallLayoutPlannerPreservesColumnAssignmentsAcrossLoadMore() throws {
        func makeItem(id: String, width: Int? = nil, height: Int? = nil, text: String = "测试动态") throws
            -> DynamicFeedItem
        {
            let drawJSON: String
            if let width, let height {
                drawJSON = """
                    "major":{"type":"MAJOR_TYPE_DRAW","draw":{"id":1,"items":[{"src":"https://i0.hdslb.com/bfs/new_dyn/\(id).jpg","width":\(width),"height":\(height)}]}}
                    """
            } else { drawJSON = "\"major\":null" }
            let json = """
                {
                  "id_str": "\(id)",
                  "type": "DYNAMIC_TYPE_DRAW",
                  "modules": {
                    "module_author": {"mid": 1001, "name": "Tester", "face": "https://i0.hdslb.com/bfs/face/test.jpg", "pub_time": "1分钟前"},
                    "module_dynamic": {
                      "desc": {"text": "\(text)", "rich_text_nodes": [{"type": "RICH_TEXT_NODE_TYPE_TEXT", "text": "\(text)"}]},
                      \(drawJSON)
                    }
                  }
                }
                """
            return try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(json.utf8))
        }
        let planner = DynamicWaterfallLayoutPlanner()
        let firstBatch = [
            try makeItem(id: "dyn-1", width: 800, height: 1200, text: "长图"),
            try makeItem(id: "dyn-2", width: 1200, height: 800, text: "横图"),
            try makeItem(id: "dyn-3", width: 900, height: 900, text: "方图"),
            try makeItem(id: "dyn-4", text: "纯文字动态内容测试"),
        ]
        let initialColumns = planner.columns(for: firstBatch, columnCount: 2, cardWidth: 180)
        XCTAssertEqual(initialColumns.count, 2)
        XCTAssertEqual(initialColumns.flatMap { $0 }.count, 4)
        var initialColumnByID: [String: Int] = [:]
        for (colIdx, colItems) in initialColumns.enumerated() {
            for item in colItems { initialColumnByID[item.id] = colIdx }
        }
        // Appending next page must keep every previously placed item in its exact column.
        let secondBatch =
            firstBatch + [
                try makeItem(id: "dyn-5", width: 800, height: 1000, text: "第二页1"),
                try makeItem(id: "dyn-6", width: 1000, height: 800, text: "第二页2"),
            ]
        let expandedColumns = planner.columns(for: secondBatch, columnCount: 2, cardWidth: 180)
        XCTAssertEqual(expandedColumns.flatMap { $0 }.count, 6)
        for (colIdx, colItems) in expandedColumns.enumerated() {
            for item in colItems {
                if let previousCol = initialColumnByID[item.id] {
                    XCTAssertEqual(colIdx, previousCol, "Item \(item.id) shifted column on loadMore")
                }
            }
        }
        // Changing columnCount (e.g. rotating to 4 columns) rebalances cleanly across all columns.
        let fourColumns = planner.columns(for: secondBatch, columnCount: 4, cardWidth: 210)
        XCTAssertEqual(fourColumns.count, 4)
        XCTAssertEqual(fourColumns.flatMap { $0 }.count, 6)
        XCTAssertTrue(fourColumns.allSatisfy { !$0.isEmpty })
    }
    func testVideoDetailSplitColumnOverlayControllerManagesOwnershipAndDismissesOnExit() {
        let overlay = VideoDetailSplitColumnOverlayController()
        let ownerA = NSObject()
        let ownerB = NSObject()
        var dismissedCount = 0
        overlay.setSplitColumnMode(true)
        XCTAssertTrue(overlay.isSplitColumnMode)
        XCTAssertFalse(overlay.hasActiveOverlay)
        overlay.selectionSheet = VideoDetailSplitSelectionSheetPayload(
            sectionTitle: "分P", items: [], selectItem: { _ in })
        XCTAssertTrue(overlay.hasActiveOverlay)
        overlay.presentInlineComposer(
            ownerID: ObjectIdentifier(ownerA), targetID: "root-1", content: AnyView(EmptyView()),
            onDismiss: { dismissedCount += 1 })
        XCTAssertNotNil(overlay.selectionSheet)
        XCTAssertEqual(overlay.inlineComposer?.targetID, "root-1")
        // Unrelated owner must not dismiss ownerA's composer.
        overlay.dismissInlineComposerIfOwned(by: ObjectIdentifier(ownerB))
        XCTAssertNotNil(overlay.inlineComposer)
        // Exiting split column mode clears all split overlays and invokes composer onDismiss.
        overlay.setSplitColumnMode(false)
        XCTAssertFalse(overlay.isSplitColumnMode)
        XCTAssertFalse(overlay.hasActiveOverlay)
        XCTAssertNil(overlay.selectionSheet)
        XCTAssertNil(overlay.commentDialogSheet)
        XCTAssertNil(overlay.inlineComposer)
        XCTAssertEqual(dismissedCount, 1)
    }
    func testHomeFeedLayoutTitlesReflectAdaptiveNaming() {
        XCTAssertEqual(LibraryStore.defaultHomeFeedLayout, .doubleColumn)
        XCTAssertEqual(HomeRuntimeSettingsSnapshot().homeFeedLayout, .doubleColumn)
        XCTAssertEqual(HomeFeedLayout.doubleColumn.title, "自适应布局")
        XCTAssertEqual(HomeFeedLayout.borderedDoubleColumn.title, "有边框自适应布局")
        XCTAssertEqual(HomeFeedLayout.singleColumn.title, "单列")
        XCTAssertEqual(HomeFeedLayout.borderedSingleColumn.title, "有边框单列")
        let suite = "AdaptiveLayoutAndPlayerIdentityTests.homeLayout.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.homeFeedLayout, .doubleColumn)
        store.setHomeFeedLayout(.singleColumn)
        XCTAssertEqual(store.homeFeedLayout, .singleColumn)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).homeFeedLayout, .singleColumn)
    }
    func testHomeFeedLayoutRestrictsSingleColumnOptionsOnDuoAndIPad() {
        // Standard iPhones keep all four Home layout options.
        XCTAssertFalse(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 390, height: 844), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 440, height: 956), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 956, height: 440), userInterfaceIdiom: .phone))
        XCTAssertEqual(
            AdaptiveLayoutPolicy.availableHomeFeedLayouts(restrictsToAdaptiveGrid: false),
            [.doubleColumn, .borderedDoubleColumn, .borderedSingleColumn, .singleColumn])
        XCTAssertEqual(
            AdaptiveLayoutPolicy.effectiveHomeFeedLayout(.singleColumn, restrictsToAdaptiveGrid: false), .singleColumn)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.effectiveHomeFeedLayout(.borderedSingleColumn, restrictsToAdaptiveGrid: false),
            .borderedSingleColumn)
        // iPhone Duo (both folded cover and unfolded inner display) restricts Home layout to adaptive grid options.
        XCTAssertTrue(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 466, height: 678),
                safeAreaInsets: EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 84), userInterfaceIdiom: .phone))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 466, height: 678), userInterfaceIdiom: .phone))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 678, height: 466), userInterfaceIdiom: .phone))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 669, height: 951), userInterfaceIdiom: .phone))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 951, height: 669), userInterfaceIdiom: .phone))
        // All iPads (including compact Split View width) restrict Home layout to adaptive grid options.
        XCTAssertTrue(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 375, height: 1024), userInterfaceIdiom: .pad))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.restrictsHomeFeedLayoutToAdaptiveGrid(
                containerSize: CGSize(width: 1024, height: 1366), userInterfaceIdiom: .pad))
        XCTAssertEqual(
            AdaptiveLayoutPolicy.availableHomeFeedLayouts(restrictsToAdaptiveGrid: true),
            [.doubleColumn, .borderedDoubleColumn])
        XCTAssertEqual(
            AdaptiveLayoutPolicy.effectiveHomeFeedLayout(.singleColumn, restrictsToAdaptiveGrid: true), .doubleColumn)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.effectiveHomeFeedLayout(.borderedSingleColumn, restrictsToAdaptiveGrid: true),
            .borderedDoubleColumn)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.effectiveHomeFeedLayout(.doubleColumn, restrictsToAdaptiveGrid: true), .doubleColumn)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.effectiveHomeFeedLayout(.borderedDoubleColumn, restrictsToAdaptiveGrid: true),
            .borderedDoubleColumn)
    }
    func testSplitDetailLandscapeRotationAutoFullscreenPolicyAndPersistence() {
        let suite = "AdaptiveLayoutAndPlayerIdentityTests.landscapeAutoFS.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertTrue(LibraryStore.defaultVideoDetailLandscapeRotationAutoFullscreenEnabled)
        XCTAssertTrue(store.videoDetailLandscapeRotationAutoFullscreenEnabled)
        store.setVideoDetailLandscapeRotationAutoFullscreenEnabled(false)
        XCTAssertFalse(store.videoDetailLandscapeRotationAutoFullscreenEnabled)
        XCTAssertFalse(LibraryStore(userDefaults: defaults).videoDetailLandscapeRotationAutoFullscreenEnabled)
        XCTAssertTrue(MineSearchCatalog.search("竖屏转横屏自动全屏").contains { $0.id == "playback-settings" })
        // Duo unfolded portrait -> landscape enters in-place fullscreen when enabled.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: CGSize(width: 669, height: 951), to: CGSize(width: 951, height: 669),
                isCurrentlyInPlaceFullscreen: false, isCurrentlyPortraitFullscreen: false,
                targetTreatsLandscapeAsSplitDetail: true, autoFullscreenEnabled: true), .enterInPlaceFullscreen)
        // iPad portrait -> landscape enters in-place fullscreen when enabled.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: CGSize(width: 1024, height: 1366), to: CGSize(width: 1366, height: 1024),
                isCurrentlyInPlaceFullscreen: false, isCurrentlyPortraitFullscreen: false,
                targetTreatsLandscapeAsSplitDetail: true, autoFullscreenEnabled: true), .enterInPlaceFullscreen)
        // Disabled setting preserves landscape split layout on portrait -> landscape rotation.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: CGSize(width: 1024, height: 1366), to: CGSize(width: 1366, height: 1024),
                isCurrentlyInPlaceFullscreen: false, isCurrentlyPortraitFullscreen: false,
                targetTreatsLandscapeAsSplitDetail: true, autoFullscreenEnabled: false), .keepCurrent)
        // Rotating back from landscape in-place fullscreen -> portrait exits in-place fullscreen.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: CGSize(width: 951, height: 669), to: CGSize(width: 669, height: 951),
                isCurrentlyInPlaceFullscreen: true, isCurrentlyPortraitFullscreen: false,
                targetTreatsLandscapeAsSplitDetail: true, autoFullscreenEnabled: true), .exitInPlaceFullscreen)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: CGSize(width: 1366, height: 1024), to: CGSize(width: 1024, height: 1366),
                isCurrentlyInPlaceFullscreen: true, isCurrentlyPortraitFullscreen: false,
                targetTreatsLandscapeAsSplitDetail: true, autoFullscreenEnabled: false), .exitInPlaceFullscreen)
        // Flipping 180 degrees while already in landscape split does not re-enter fullscreen.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: CGSize(width: 1366, height: 1024), to: CGSize(width: 1366, height: 1024),
                isCurrentlyInPlaceFullscreen: false, isCurrentlyPortraitFullscreen: false,
                targetTreatsLandscapeAsSplitDetail: true, autoFullscreenEnabled: true), .keepCurrent)
        // Portrait-to-portrait resize or already in-place fullscreen stays untouched.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: CGSize(width: 669, height: 951), to: CGSize(width: 744, height: 1133),
                isCurrentlyInPlaceFullscreen: false, isCurrentlyPortraitFullscreen: false,
                targetTreatsLandscapeAsSplitDetail: true, autoFullscreenEnabled: true), .keepCurrent)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: CGSize(width: 1024, height: 1366), to: CGSize(width: 1366, height: 1024),
                isCurrentlyInPlaceFullscreen: true, isCurrentlyPortraitFullscreen: false,
                targetTreatsLandscapeAsSplitDetail: true, autoFullscreenEnabled: true), .keepCurrent)
        // Standard compact iPhone uses the standard phone rotation path, not split-detail in-place fullscreen.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitDetailRotationFullscreenAction(
                from: CGSize(width: 440, height: 956), to: CGSize(width: 956, height: 440),
                isCurrentlyInPlaceFullscreen: false, isCurrentlyPortraitFullscreen: false,
                targetTreatsLandscapeAsSplitDetail: false, autoFullscreenEnabled: true), .keepCurrent)
    }
    func testDynamicFeedLayoutModeDefaultsToListAndPersistsToggle() {
        let suite = "AdaptiveLayoutAndPlayerIdentityTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.dynamicFeedDefaultLayoutMode, .uniformGrid)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .uniformGrid)
        XCTAssertEqual(DynamicFeedLayoutMode.list.title, "经典列表")
        XCTAssertEqual(DynamicFeedLayoutMode.waterfall.title, "瀑布流")
        XCTAssertEqual(DynamicFeedLayoutMode.uniformGrid.title, "等高网格")
        // Temporary in-page switch only changes the active session layout and does not overwrite the persisted default.
        store.setDynamicFeedLayoutMode(.waterfall)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .waterfall)
        XCTAssertEqual(store.dynamicFeedDefaultLayoutMode, .uniformGrid)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).dynamicFeedDefaultLayoutMode, .uniformGrid)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).dynamicFeedLayoutMode, .uniformGrid)
        XCTAssertTrue(DynamicFeedLayoutMode.waterfall.usesMultiColumnFeed)
        // Staying on the Dynamic tab or switching while a pushed detail view is active preserves the temporary layout.
        store.syncDynamicFeedLayoutModeOnTabSelectionChange(
            from: .dynamic, to: .dynamic, isDynamicDetailPresented: false)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .waterfall)
        store.syncDynamicFeedLayoutModeOnTabSelectionChange(from: .home, to: .dynamic, isDynamicDetailPresented: true)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .waterfall)
        // Switching back to the Dynamic tab root restores the configured default style.
        store.syncDynamicFeedLayoutModeOnTabSelectionChange(from: .home, to: .dynamic, isDynamicDetailPresented: false)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .uniformGrid)
        // Updating the default layout persists across restarts and immediately updates the active layout.
        store.setDynamicFeedDefaultLayoutMode(.waterfall)
        XCTAssertEqual(store.dynamicFeedDefaultLayoutMode, .waterfall)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .waterfall)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).dynamicFeedDefaultLayoutMode, .waterfall)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).dynamicFeedLayoutMode, .waterfall)
        store.setDynamicFeedDefaultLayoutMode(.list)
        XCTAssertEqual(store.dynamicFeedDefaultLayoutMode, .list)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .list)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).dynamicFeedDefaultLayoutMode, .list)
        XCTAssertTrue(DynamicFeedLayoutMode.uniformGrid.usesMultiColumnFeed)
        XCTAssertFalse(DynamicFeedLayoutMode.list.usesMultiColumnFeed)
        store.setDynamicFeedLayoutMode(.uniformGrid)
        XCTAssertEqual(store.dynamicFeedLayoutMode, .uniformGrid)
        store.resetDynamicFeedLayoutModeToDefault()
        XCTAssertEqual(store.dynamicFeedLayoutMode, .list)
        let compactGrid = DynamicFeedLayoutGeometry.resolve(
            containerSize: CGSize(width: 440, height: 956), horizontalSizeClass: .compact, layoutMode: .uniformGrid)
        XCTAssertEqual(compactGrid.horizontalInset, 12)
        XCTAssertEqual(compactGrid.contentWidth, 416)
        XCTAssertEqual(compactGrid.columnCount, 2)
        XCTAssertEqual(compactGrid.columnSpacing, 10)
        XCTAssertEqual(compactGrid.rowSpacing, 14)
        let compactList = DynamicFeedLayoutGeometry.resolve(
            containerSize: CGSize(width: 440, height: 956), horizontalSizeClass: .compact, layoutMode: .list)
        XCTAssertEqual(compactList.horizontalInset, 16)
        XCTAssertEqual(compactList.contentWidth, 408)
        let narrowWaterfall = DynamicFeedLayoutGeometry.resolve(
            containerSize: CGSize(width: 390, height: 844), horizontalSizeClass: .compact, layoutMode: .waterfall)
        XCTAssertEqual(narrowWaterfall.horizontalInset, 12)
        XCTAssertEqual(narrowWaterfall.contentWidth, 366)
        let duoFoldedSafeWidth = AdaptiveLayoutPolicy.safeContentWidth(
            containerSize: CGSize(width: 466, height: 678),
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84))
        let duoFoldedDynamic = DynamicFeedLayoutGeometry.resolve(
            containerSize: CGSize(width: duoFoldedSafeWidth, height: 678), horizontalSizeClass: .compact,
            layoutMode: .uniformGrid)
        XCTAssertEqual(duoFoldedSafeWidth, 466)
        XCTAssertEqual(duoFoldedDynamic.horizontalInset, 12)
        XCTAssertEqual(duoFoldedDynamic.contentWidth, 442)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.standardPageLeadingMargin(
                containerSize: CGSize(width: 390, height: 844), horizontalSizeClass: .compact), 16)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.standardPageLeadingMargin(
                containerSize: CGSize(width: 390, height: 844), horizontalSizeClass: .compact,
                maxContentWidth: AdaptiveLayoutPolicy.readableListMaxWidth), 16)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.standardPageLeadingMargin(
                containerSize: CGSize(width: 669, height: 951), horizontalSizeClass: .regular), 24)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.standardPageLeadingMargin(
                containerSize: CGSize(width: 844, height: 390), horizontalSizeClass: .compact), 16)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.standardPageLeadingMargin(
                containerSize: CGSize(width: 956, height: 440), horizontalSizeClass: .compact), 16)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.standardPageLeadingMargin(
                containerSize: CGSize(width: 1366, height: 1024), horizontalSizeClass: .regular), 343)
        for (size, sizeClass, expectedInset, expectedReadingWidth) in [
            (CGSize(width: 390, height: 844), UserInterfaceSizeClass.compact, CGFloat(16), CGFloat(358)),
            (CGSize(width: 440, height: 956), UserInterfaceSizeClass.compact, CGFloat(16), CGFloat(408)),
            (CGSize(width: 381, height: 678), UserInterfaceSizeClass.compact, CGFloat(16), CGFloat(349)),
            (CGSize(width: 669, height: 951), UserInterfaceSizeClass.regular, CGFloat(24), CGFloat(621)),
            (CGSize(width: 1024, height: 1366), UserInterfaceSizeClass.regular, CGFloat(28), CGFloat(664)),
        ] {
            let inset = AdaptiveLayoutPolicy.horizontalInset(
                for: size.width, horizontalSizeClass: sizeClass, containerHeight: size.height)
            let readingWidth = AdaptiveLayoutPolicy.centeredContentWidth(
                containerWidth: size.width, maxContentWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth,
                horizontalInset: inset)
            XCTAssertEqual(inset, expectedInset)
            XCTAssertEqual(readingWidth, expectedReadingWidth)
        }
        // SearchLoadingList and SearchListView share the same 1280pt cap and column count on wide iPad.
        let iPadWideInset = AdaptiveLayoutPolicy.horizontalInset(
            for: 1366, horizontalSizeClass: .regular, containerHeight: 1024)
        XCTAssertEqual(iPadWideInset, 32)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.listCardColumnCount(
                containerWidth: 1366, containerHeight: 1024, horizontalSizeClass: .regular), 3)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.centeredContentWidth(
                containerWidth: 1366, maxContentWidth: AdaptiveLayoutPolicy.searchResultsMaxWidth,
                horizontalInset: iPadWideInset), 1216)
        XCTAssertTrue(MineSearchCatalog.search("动态页默认样式").contains { $0.route == .homeAndSearchSettings })
        XCTAssertTrue(MineSearchCatalog.search("经典列表").contains { $0.route == .homeAndSearchSettings })
        XCTAssertTrue(MineSearchCatalog.search("等高网格").contains { $0.route == .homeAndSearchSettings })
        // Uniform grid locks preview media to 16:9 (matching Home's bordered adaptive card) and matches
        // text-only card height exactly to video card media + 2-line headline area.
        let cardWidth: CGFloat = 240
        let mediaHeight = DynamicGridCardMetrics.mediaHeight(forCardWidth: cardWidth)
        XCTAssertEqual(DynamicGridCardMetrics.videoAspectRatio, 16.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(mediaHeight, 135)
        XCTAssertEqual(
            DynamicGridCardMetrics.textOnlyBodyHeight(forCardWidth: cardWidth, dynamicTypeSize: .large),
            mediaHeight + DynamicGridCardMetrics.coverToTitleSpacing
                + DynamicGridCardMetrics.headlineLineAreaHeight(for: .large))
    }
    private func waitForSurfaceHost(in root: UIView) async throws -> DirectUIKitPlayerSurfaceHostView {
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            if let found = findSurfaceHost(in: root) { return found }
            try await Task.sleep(for: .milliseconds(30))
        }
        return try XCTUnwrap(findSurfaceHost(in: root))
    }
    private func findSurfaceHost(in view: UIView) -> DirectUIKitPlayerSurfaceHostView? {
        if let host = view as? DirectUIKitPlayerSurfaceHostView { return host }
        for subview in view.subviews { if let found = findSurfaceHost(in: subview) { return found } }
        return nil
    }
    func testCancelledCommentReplyLoadResetsToIdleAndAutoLoadsOnRetry() async throws {
        final class ReplyProbeURLProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var requestCount = 0
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                Self.requestCount += 1
                let attempt = Self.requestCount
                guard let url = request.url else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                    return
                }
                if attempt == 1 {
                    client?.urlProtocol(self, didFailWithError: CancellationError())
                    return
                }
                let payload = """
                    {
                      "code": 0,
                      "message": "0",
                      "data": {
                        "page": {"num": 1, "size": 20, "count": 1},
                        "replies": [
                          {
                            "rpid": 2002,
                            "oid": 12345,
                            "type": 1,
                            "mid": 88,
                            "root": 1001,
                            "parent": 1001,
                            "rcount": 0,
                            "like": 3,
                            "ctime": 1700000000,
                            "member": {"mid": "88", "uname": "测试回复者"},
                            "content": {"message": "自动加载成功"}
                          }
                        ]
                      }
                    }
                    """
                let response = HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(payload.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        ReplyProbeURLProtocol.requestCount = 0
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReplyProbeURLProtocol.self]
        let session = URLSession(configuration: config)
        let dependencies = AppDependencies()
        let api = BiliAPIClient(
            session: session, sessionStore: dependencies.sessionStore, libraryStore: dependencies.libraryStore,
            homeRecommendDiagnosticsStore: .shared)
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                """
                {"bvid":"BVReplyCancelProbe","aid":12345,"title":"Reply probe"}
                """.utf8))
        let rootComment = try JSONDecoder.bili.decode(
            Comment.self,
            from: Data(
                """
                {
                  "rpid": 1001,
                  "oid": 12345,
                  "type": 1,
                  "mid": 77,
                  "root": 0,
                  "parent": 0,
                  "rcount": 1,
                  "like": 10,
                  "ctime": 1700000000,
                  "member": {"mid": "77", "uname": "主评论"},
                  "content": {"message": "这是一条主评论"}
                }
                """.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        // First attempt gets cancelled (simulating SwiftUI .task cancellation during sheet transition).
        await viewModel.loadReplies(for: rootComment)
        XCTAssertEqual(viewModel.replyState(for: rootComment), .idle)
        XCTAssertNil(viewModel.replyThreads[rootComment.id])
        // Second automatic loadReplies call (e.g. re-appearing sheet .task) must NOT be skipped.
        await viewModel.loadReplies(for: rootComment)
        XCTAssertEqual(viewModel.replyState(for: rootComment), .loaded)
        XCTAssertEqual(viewModel.replies(for: rootComment).map(\.rpid), [2002])
    }
    func testVideoDetailSheetHeightPolicyStaysBelowVideoAcrossAspectRatiosAndPreservesDynamicFallback() {
        // iPhone 18 Pro Max portrait (440x956), 16:9 video (playerHeight=248 -> bottom=310):
        // 956 - 310 - 26 = 620 (accounts for iOS 26/27 floating card bottom inset + height overhead)
        let phone16x9 = VideoDetailSheetHeightPolicy.belowVideoDetentHeight(
            containerHeight: 956, playerBottomY: 310, bottomSafeAreaInset: 34, videoAspectRatio: 16.0 / 9.0)
        XCTAssertEqual(phone16x9, 620)
        // 4:3 video on same phone (playerHeight=330 -> bottom=392): 956 - 392 - 26 = 538
        let phone4x3 = VideoDetailSheetHeightPolicy.belowVideoDetentHeight(
            containerHeight: 956, playerBottomY: 392, bottomSafeAreaInset: 34, videoAspectRatio: 4.0 / 3.0)
        XCTAssertEqual(phone4x3, 538)
        XCTAssertLessThan(phone4x3 ?? .greatestFiniteMagnitude, 956 * 0.7)
        // Vertical 9:16 video (videoAspectRatio < 0.9) is exempt from below-video restriction
        let phoneVertical = VideoDetailSheetHeightPolicy.belowVideoDetentHeight(
            containerHeight: 956, playerBottomY: 683, bottomSafeAreaInset: 34, videoAspectRatio: 9.0 / 16.0)
        XCTAssertNil(phoneVertical)
        // Dynamic page (videoDetailMaxHeight == nil) defaults to 72% with .large expansion
        XCTAssertEqual(
            CommentSheetPresentationPolicy.detents(
                limitsMaxHeight: true, verticalSizeClass: .regular, videoDetailMaxHeight: nil
            ).detents, [.fraction(CommentInteractionSettings.limitedSheetDetentFraction), .large])
        // Video detail page below horizontal/4:3 video stays capped without .large expansion
        XCTAssertEqual(
            CommentSheetPresentationPolicy.detents(
                limitsMaxHeight: true, verticalSizeClass: .regular, videoDetailMaxHeight: phone4x3
            ).detents, [.height(538)])
        // Disabling height limit restores [.medium, .large]
        XCTAssertEqual(
            CommentSheetPresentationPolicy.detents(
                limitsMaxHeight: false, verticalSizeClass: .regular, videoDetailMaxHeight: phone4x3
            ).detents, [.medium, .large])
    }

    func testAppSheetSizingPolicyPortraitExemptionAndWideModes() {
        XCTAssertNil(
            AppSheetSizingPolicy.belowVideoDetentHeight(
                containerHeight: 956, playerBottomY: 683, videoAspectRatio: 9.0 / 16.0))
        XCTAssertEqual(
            AppSheetSizingPolicy.belowVideoDetentHeight(
                containerHeight: 956, playerBottomY: 310, videoAspectRatio: 1.0), 620)

        // iPad / Duo unfolded portrait: horizontal video -> .popover, portrait video -> .sheet
        XCTAssertEqual(
            AppSheetSizingPolicy.resolveVideoSheetPresentation(
                adaptiveMode: .compactStacked,
                horizontalSizeClassIsRegular: true,
                usesDuoFoldedHorizontalBounds: false,
                usesFullscreenLayout: false,
                videoAspectRatio: 16.0 / 9.0
            ), .popover)
        XCTAssertEqual(
            AppSheetSizingPolicy.resolveVideoSheetPresentation(
                adaptiveMode: .compactStacked,
                horizontalSizeClassIsRegular: true,
                usesDuoFoldedHorizontalBounds: false,
                usesFullscreenLayout: false,
                videoAspectRatio: 9.0 / 16.0
            ), .sheet)

        // Two-column split -> .inspector
        XCTAssertEqual(
            AppSheetSizingPolicy.resolveVideoSheetPresentation(
                adaptiveMode: .twoColumnSplit,
                horizontalSizeClassIsRegular: true,
                usesDuoFoldedHorizontalBounds: false,
                usesFullscreenLayout: false,
                videoAspectRatio: 16.0 / 9.0
            ), .inspector)

        let popoverWidth = AppSheetSizingPolicy.widePopoverWidth(containerWidth: 820)
        XCTAssertGreaterThanOrEqual(popoverWidth, 380)
        XCTAssertLessThanOrEqual(popoverWidth, 480)
        let inspectorWidth = AppSheetSizingPolicy.inspectorWidth(containerWidth: 1180)
        XCTAssertGreaterThanOrEqual(inspectorWidth, 340)
        XCTAssertLessThanOrEqual(inspectorWidth, 440)

        XCTAssertEqual(AppSheetSizingPolicy.portraitVideoSheetMaxFraction, 0.65, accuracy: 0.0001)
        let portraitCompact = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 440,
            containerHeight: 956,
            playerBottomY: 683,
            playerCenterX: 220,
            videoAspectRatio: 9.0 / 16.0
        )
        XCTAssertNil(portraitCompact.belowVideoDetentHeight)
        XCTAssertEqual(portraitCompact.portraitVideoSheetMaxFraction, 0.65)

        let portraitFullscreen = AppVideoSheetContext(
            adaptiveMode: .fullscreen,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: true,
            containerWidth: 440,
            containerHeight: 956,
            playerBottomY: 956,
            playerCenterX: 220,
            videoAspectRatio: 9.0 / 16.0
        )
        XCTAssertNil(portraitFullscreen.belowVideoDetentHeight)
        XCTAssertEqual(portraitFullscreen.portraitVideoSheetMaxFraction, 0.65)

        let portraitSplit = AppVideoSheetContext(
            adaptiveMode: .twoColumnSplit,
            horizontalSizeClassIsRegular: true,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 1180,
            containerHeight: 820,
            playerBottomY: 700,
            playerCenterX: 390,
            videoAspectRatio: 9.0 / 16.0
        )
        XCTAssertEqual(portraitSplit.wideMode, .inspector)
        XCTAssertNil(portraitSplit.portraitVideoSheetMaxFraction)
        XCTAssertNil(AppVideoSheetContext.defaultCompact.portraitVideoSheetMaxFraction)

        // 视频流模式下横屏视频（竖屏容器）也统一锁定 65% 单档高度，不展开至 .large
        let portraitFeedLandscape = AppVideoSheetContext(
            adaptiveMode: .fullscreen,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: true,
            containerWidth: 440,
            containerHeight: 956,
            playerBottomY: 956,
            playerCenterX: 220,
            videoAspectRatio: 16.0 / 9.0,
            isPortraitFeedPresentationActive: true
        )
        XCTAssertNil(portraitFeedLandscape.belowVideoDetentHeight)
        XCTAssertEqual(portraitFeedLandscape.portraitVideoSheetMaxFraction, 0.65)
        XCTAssertEqual(
            CommentSheetPresentationPolicy.detents(
                limitsMaxHeight: true,
                verticalSizeClass: .regular,
                videoDetailMaxHeight: nil,
                portraitVideoMaxFraction: portraitFeedLandscape.portraitVideoSheetMaxFraction
            ).detents,
            [.fraction(0.65)]
        )

        // 视频流切入横屏全屏（containerWidth > containerHeight）或非视频流横屏全屏不受 65% 限制
        let rotatedLandscapeFullscreen = AppVideoSheetContext(
            adaptiveMode: .fullscreen,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: true,
            containerWidth: 956,
            containerHeight: 440,
            playerBottomY: 440,
            playerCenterX: 478,
            videoAspectRatio: 16.0 / 9.0,
            isPortraitFeedPresentationActive: true
        )
        XCTAssertNil(rotatedLandscapeFullscreen.portraitVideoSheetMaxFraction)

        let regularLandscapeFullscreen = AppVideoSheetContext(
            adaptiveMode: .fullscreen,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: true,
            containerWidth: 440,
            containerHeight: 956,
            playerBottomY: 956,
            playerCenterX: 220,
            videoAspectRatio: 16.0 / 9.0,
            isPortraitFeedPresentationActive: false
        )
        XCTAssertNil(regularLandscapeFullscreen.portraitVideoSheetMaxFraction)

        XCTAssertEqual(
            AppSheetSizingPolicy.resolveDetents(kind: .mediumOrLarge, belowVideoHeight: nil, maxFraction: 0.65),
            [.fraction(0.65)]
        )
        XCTAssertEqual(
            AppSheetSizingPolicy.resolveDetents(kind: .detailContent, belowVideoHeight: nil, maxFraction: 0.65),
            [.fraction(0.65)]
        )
        XCTAssertEqual(
            AppSheetSizingPolicy.resolveDetents(kind: .shortContent, belowVideoHeight: nil, maxFraction: 0.65),
            [.fraction(0.42), .medium]
        )
        XCTAssertEqual(
            AppSheetSizingPolicy.resolveDetents(
                kind: .shortContent, belowVideoHeight: nil, shortContentFraction: 0.80, maxFraction: 0.65
            ),
            [.fraction(0.65)]
        )
        let cappedCommentPolicy = CommentSheetPresentationPolicy.detents(
            limitsMaxHeight: false,
            verticalSizeClass: .regular,
            portraitVideoMaxFraction: 0.65
        )
        XCTAssertEqual(cappedCommentPolicy.detents, [.fraction(0.65)])
        XCTAssertEqual(cappedCommentPolicy.initial, .fraction(0.65))
    }
    func testDuoFoldedContentHorizontalBoundsConstrainsDisplayToLeft16By9Strip() {
        // iPhone Duo folded cover display (466x678pt) with ~84pt trailing vertical chrome rail:
        // left 9:16 portrait strip = floor(678 * 9 / 16) = 381pt.
        let duoFoldedBounds = CGRect(x: 0, y: 0, width: 466, height: 678)
        let duoFoldedInsets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84)
        let resolved = AdaptiveLayoutPolicy.duoFoldedContentHorizontalBounds(
            containerBounds: duoFoldedBounds, safeAreaInsets: duoFoldedInsets)
        XCTAssertEqual(resolved?.minX, 0)
        XCTAssertEqual(resolved?.width, 381)
        // If trailing rail is wider than 466 - 381 (e.g. 92pt), clamp to safeWidth (374pt)
        // so elements still never overlap the trailing controls.
        let widerRail = AdaptiveLayoutPolicy.duoFoldedContentHorizontalBounds(
            containerBounds: duoFoldedBounds, safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 92))
        XCTAssertEqual(widerRail?.width, 374)
        // VideoDetailShellLayout extends player + content full-width across the Duo folded
        // trailing toolbar column while hiding the playback status bar on the cover display.
        let detailLayout = VideoDetailShellLayout.resolve(
            bounds: duoFoldedBounds, safeAreaTop: 50, safeAreaBottom: 0, safeAreaLeading: 0, safeAreaTrailing: 0,
            videoAspectRatio: 16.0 / 9.0, currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: false,
            isPortraitFullscreen: false, horizontalSizeClass: .compact)
        XCTAssertEqual(detailLayout.adaptiveMode, .compactStacked)
        XCTAssertFalse(detailLayout.usesDuoFoldedHorizontalBounds)
        XCTAssertEqual(detailLayout.playerFrame.minX, 0)
        XCTAssertEqual(detailLayout.playerFrame.minY, 0)
        XCTAssertEqual(detailLayout.playerFrame.width, 466)
        XCTAssertEqual(detailLayout.playerFrame.height, 262)  // round(466 * 9 / 16)
        XCTAssertEqual(detailLayout.contentFrame.minX, 0)
        XCTAssertEqual(detailLayout.contentFrame.minY, 0)
        XCTAssertEqual(detailLayout.contentFrame.width, 466)
        XCTAssertEqual(detailLayout.contentFrame.height, 678)
        XCTAssertTrue(
            AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
                containerSize: duoFoldedBounds.size, safeAreaInsets: duoFoldedInsets))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
                containerSize: duoFoldedBounds.size, safeAreaInsets: EdgeInsets()))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                containerSize: duoFoldedBounds.size, userInterfaceIdiom: .phone))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                containerSize: CGSize(width: 678, height: 466), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                containerSize: CGSize(width: 440, height: 956), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                containerSize: CGSize(width: 669, height: 951), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                containerSize: duoFoldedBounds.size, userInterfaceIdiom: .pad))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
                containerSize: CGSize(width: 393, height: 852),
                safeAreaInsets: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)))
        // Fullscreen playback on Duo cover still fills full bounds.
        let fullscreenLayout = VideoDetailShellLayout.resolve(
            bounds: duoFoldedBounds, safeAreaTop: 0, safeAreaBottom: 0, safeAreaLeading: 0, safeAreaTrailing: 84,
            videoAspectRatio: 16.0 / 9.0, currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: false,
            isPortraitFullscreen: true, horizontalSizeClass: .compact)
        XCTAssertFalse(fullscreenLayout.usesDuoFoldedHorizontalBounds)
        XCTAssertEqual(fullscreenLayout.playerFrame.width, 466)
        // Standard iPhone portrait (393x852pt, no trailing chrome rail) is unaffected.
        XCTAssertNil(
            AdaptiveLayoutPolicy.duoFoldedContentHorizontalBounds(
                containerBounds: CGRect(x: 0, y: 0, width: 393, height: 852),
                safeAreaInsets: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)))
        // Duo folded cover spans full 466pt width across both horizontal and vertical bar modes,
        // with zero trailing chrome clearance on feeds/pages (symmetric 16pt margins = 434pt content).
        XCTAssertEqual(
            AdaptiveLayoutPolicy.safeContentWidth(containerSize: duoFoldedBounds.size, safeAreaInsets: duoFoldedInsets),
            466)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.safeContentWidth(
                containerSize: duoFoldedBounds.size, safeAreaInsets: EdgeInsets(),
                windowBoundsSize: duoFoldedBounds.size, windowSafeAreaInsets: duoFoldedInsets), 466)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.safeContentWidth(
                containerSize: CGSize(width: 382, height: 678), safeAreaInsets: EdgeInsets(),
                windowBoundsSize: duoFoldedBounds.size, windowSafeAreaInsets: duoFoldedInsets), 466)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.safeContentWidth(
                containerSize: CGSize(width: 382, height: 678), safeAreaInsets: duoFoldedInsets,
                windowBoundsSize: duoFoldedBounds.size, windowSafeAreaInsets: duoFoldedInsets), 466)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(
                containerSize: duoFoldedBounds.size, safeAreaInsets: duoFoldedInsets), 0)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(
                containerSize: duoFoldedBounds.size, safeAreaInsets: EdgeInsets(),
                windowBoundsSize: duoFoldedBounds.size, windowSafeAreaInsets: duoFoldedInsets), 0)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(
                containerSize: CGSize(width: 382, height: 678), safeAreaInsets: duoFoldedInsets,
                windowBoundsSize: duoFoldedBounds.size, windowSafeAreaInsets: duoFoldedInsets), 0)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(
                containerSize: CGSize(width: 393, height: 852),
                safeAreaInsets: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)), 0)
        // Duo cover and unfolded inner display match horizontal bottom-bar symmetric margins even in vertical bar mode.
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoFoldedContentMarginsTrailingClearance(
                containerSize: duoFoldedBounds.size, safeAreaInsets: duoFoldedInsets,
                windowBoundsSize: duoFoldedBounds.size, windowSafeAreaInsets: duoFoldedInsets), 0)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoFoldedContentMarginsTrailingClearance(
                containerSize: duoFoldedBounds.size, safeAreaInsets: EdgeInsets(),
                windowBoundsSize: duoFoldedBounds.size, windowSafeAreaInsets: EdgeInsets()), 0)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoFoldedContentMarginsTrailingClearance(
                containerSize: CGSize(width: 382, height: 678), safeAreaInsets: EdgeInsets(),
                windowBoundsSize: duoFoldedBounds.size, windowSafeAreaInsets: duoFoldedInsets), 0)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoFoldedContentMarginsTrailingClearance(
                containerSize: CGSize(width: 669, height: 951), safeAreaInsets: duoFoldedInsets,
                windowBoundsSize: CGSize(width: 669, height: 951), windowSafeAreaInsets: duoFoldedInsets), 0)
        let innerLandscapeSafeWidth = AdaptiveLayoutPolicy.safeContentWidth(
            containerSize: CGSize(width: 867, height: 669), safeAreaInsets: EdgeInsets(),
            windowBoundsSize: CGSize(width: 951, height: 669),
            windowSafeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84))
        XCTAssertEqual(innerLandscapeSafeWidth, 951)
        let innerLandscapeVerticalMetrics = HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: innerLandscapeSafeWidth, viewportHeight: 669,
            horizontalSizeClass: .regular)
        XCTAssertEqual(innerLandscapeVerticalMetrics.doubleColumns.count, 4)
        XCTAssertEqual(innerLandscapeVerticalMetrics.feedHorizontalPadding, 28)
        let innerPortraitSafeWidth = AdaptiveLayoutPolicy.safeContentWidth(
            containerSize: CGSize(width: 585, height: 951), safeAreaInsets: EdgeInsets(),
            windowBoundsSize: CGSize(width: 669, height: 951),
            windowSafeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84))
        XCTAssertEqual(innerPortraitSafeWidth, 669)
        let innerPortraitVerticalMetrics = HomeFeedLayoutMetrics(
            mode: .doubleColumn, containerWidth: innerPortraitSafeWidth, viewportHeight: 951,
            horizontalSizeClass: .regular)
        XCTAssertEqual(innerPortraitVerticalMetrics.doubleColumns.count, 3)
        XCTAssertEqual(innerPortraitVerticalMetrics.feedHorizontalPadding, 24)
        // Independent outer/inner Duo bar axis resolution.
        XCTAssertTrue(
            AdaptiveLayoutPolicy.disablesDuoVerticalBar(
                containerSize: duoFoldedBounds.size, userInterfaceIdiom: .phone,
                outerAxis: .horizontal, innerAxis: .vertical))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.disablesDuoVerticalBar(
                containerSize: duoFoldedBounds.size, userInterfaceIdiom: .phone,
                outerAxis: .vertical, innerAxis: .horizontal))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.disablesDuoVerticalBar(
                containerSize: CGSize(width: 669, height: 951), userInterfaceIdiom: .phone,
                outerAxis: .vertical, innerAxis: .horizontal))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.disablesDuoVerticalBar(
                containerSize: CGSize(width: 669, height: 951), userInterfaceIdiom: .phone,
                outerAxis: .horizontal, innerAxis: .vertical))
    }
    @MainActor func testDuoBarAxisPreferencesPersistAndRoundTripInBackup() throws {
        let suiteName = "cc.bili.tests.duoBarAxis.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.duoBarAxis, .horizontal)
        XCTAssertEqual(store.duoOuterBarAxis, .horizontal)
        XCTAssertEqual(store.duoInnerBarAxis, .horizontal)
        XCTAssertFalse(store.hidesDuoVerticalRailDanmakuButton)

        // 统一设置 duoBarAxis 后外屏与内屏同步切换
        store.setDuoBarAxis(.vertical)
        store.setHidesDuoVerticalRailDanmakuButton(true)
        XCTAssertEqual(store.duoBarAxis, .vertical)
        XCTAssertEqual(store.duoOuterBarAxis, .vertical)
        XCTAssertEqual(store.duoInnerBarAxis, .vertical)
        XCTAssertTrue(store.hidesDuoVerticalRailDanmakuButton)

        let snapshot = RootRuntimeSettingsSnapshot(libraryStore: store)
        XCTAssertEqual(snapshot.duoBarAxis, .vertical)
        XCTAssertEqual(snapshot.duoOuterBarAxis, .vertical)
        XCTAssertEqual(snapshot.duoInnerBarAxis, .vertical)

        let videoRuntimeStore = VideoDetailRuntimeSettingsStore()
        videoRuntimeStore.bind(store)
        XCTAssertEqual(videoRuntimeStore.duoBarAxis, .vertical)
        XCTAssertTrue(videoRuntimeStore.hidesDuoVerticalRailDanmakuButton)

        // 右侧竖栏开关仅在右侧竖栏生效，不影响底部横向栏
        XCTAssertFalse(
            VideoDetailBottomToolbarModifier.showsToolbarDanmakuButton(
                hasHandler: true, isVerticalRightRail: true, hidesVerticalRailDanmakuButton: true
            ),
            "使用右侧竖栏且开启隐藏开关时应隐藏视频页工具栏发送弹幕按钮"
        )
        XCTAssertTrue(
            VideoDetailBottomToolbarModifier.showsToolbarDanmakuButton(
                hasHandler: true, isVerticalRightRail: true, hidesVerticalRailDanmakuButton: false
            ),
            "关闭隐藏开关时右侧竖栏应正常显示发送弹幕按钮"
        )
        XCTAssertTrue(
            VideoDetailBottomToolbarModifier.showsToolbarDanmakuButton(
                hasHandler: true, isVerticalRightRail: false, hidesVerticalRailDanmakuButton: true
            ),
            "底部横向栏下不得隐藏视频页工具栏发送弹幕按钮"
        )

        let archive = SettingsBackupService.exportArchive(from: defaults)
        let data = try SettingsBackupService.encodeJSON(archive)
        let decoded = try SettingsBackupService.decodeJSON(data)
        let restoreSuiteName = "cc.bili.tests.duoBarAxis.restore.\(UUID().uuidString)"
        let restoreDefaults = try XCTUnwrap(UserDefaults(suiteName: restoreSuiteName))
        restoreDefaults.removePersistentDomain(forName: restoreSuiteName)
        defer { restoreDefaults.removePersistentDomain(forName: restoreSuiteName) }
        try SettingsBackupService.importArchive(decoded, into: restoreDefaults)
        let restoredStore = LibraryStore(userDefaults: restoreDefaults)
        XCTAssertEqual(restoredStore.duoBarAxis, .vertical)
        XCTAssertEqual(restoredStore.duoOuterBarAxis, .vertical)
        XCTAssertEqual(restoredStore.duoInnerBarAxis, .vertical)
        XCTAssertTrue(restoredStore.hidesDuoVerticalRailDanmakuButton)

        // 旧版拆分键自动迁移至统一 duoBarAxis
        let legacySuiteName = "cc.bili.tests.duoBarAxis.legacy.\(UUID().uuidString)"
        let legacyDefaults = try XCTUnwrap(UserDefaults(suiteName: legacySuiteName))
        legacyDefaults.removePersistentDomain(forName: legacySuiteName)
        defer { legacyDefaults.removePersistentDomain(forName: legacySuiteName) }
        legacyDefaults.set(DuoBarAxisPreference.vertical.rawValue, forKey: LibraryStore.duoOuterBarAxisKey)
        let migratedStore = LibraryStore(userDefaults: legacyDefaults)
        XCTAssertEqual(migratedStore.duoBarAxis, .vertical)
    }
    func testDuoFoldedOuterVerticalRailCommentsTrailingInsetPolicy() {
        let baseInset: CGFloat = 16
        let duoOuterPortrait = CGSize(width: 466, height: 678)
        let duoOuterLandscape = CGSize(width: 678, height: 466)
        let duoInnerPortrait = CGSize(width: 669, height: 951)
        let duoInnerLandscape = CGSize(width: 951, height: 669)
        let regularPhoneProMax = CGSize(width: 440, height: 956)
        let regularPhonePro = CGSize(width: 393, height: 852)
        let iPadPortrait = CGSize(width: 834, height: 1194)

        XCTAssertEqual(AdaptiveLayoutPolicy.duoFoldedOuterVerticalRailCommentsTrailingInset, 78)

        // 仅在 Duo 折叠外屏竖屏 + 堆叠视频页 + 开启右侧竖栏时启用 78pt 右侧避让
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: duoOuterPortrait, userInterfaceIdiom: .phone,
                adaptiveMode: .compactStacked, barAxis: .vertical),
            78,
            "Duo 折叠外屏开启右侧竖栏时评论区右侧避让应提升至 78pt，避开悬浮竖栏"
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: 84, containerSize: duoOuterPortrait, userInterfaceIdiom: .phone,
                adaptiveMode: .compactStacked, barAxis: .vertical),
            84,
            "基础边距大于 78pt 时应保留更大的基础边距"
        )

        // 关闭右侧竖栏（横向底栏）、外屏横屏、全屏均保持原基础边距
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: duoOuterPortrait, userInterfaceIdiom: .phone,
                adaptiveMode: .compactStacked, barAxis: .horizontal),
            baseInset,
            "Duo 折叠外屏使用横向底栏时评论区右侧边距应保持基础值"
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: duoOuterLandscape, userInterfaceIdiom: .phone,
                adaptiveMode: .compactStacked, barAxis: .vertical),
            baseInset
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: duoOuterPortrait, userInterfaceIdiom: .phone,
                adaptiveMode: .fullscreen, barAxis: .vertical),
            baseInset
        )

        // Duo 展开内屏（竖屏堆叠 & 横屏分栏）、常规 iPhone、iPad 均不受影响
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: duoInnerPortrait, userInterfaceIdiom: .phone,
                adaptiveMode: .compactStacked, barAxis: .vertical),
            baseInset,
            "Duo 展开内屏竖屏不得套用外屏 78pt 右侧避让"
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: duoInnerLandscape, userInterfaceIdiom: .phone,
                adaptiveMode: .twoColumnSplit, barAxis: .vertical),
            baseInset,
            "Duo 展开内屏横屏分栏不得套用外屏 78pt 右侧避让"
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: regularPhoneProMax, userInterfaceIdiom: .phone,
                adaptiveMode: .compactStacked, barAxis: .vertical),
            baseInset
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: regularPhonePro, userInterfaceIdiom: .phone,
                adaptiveMode: .compactStacked, barAxis: .vertical),
            baseInset
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                baseInset: baseInset, containerSize: iPadPortrait, userInterfaceIdiom: .pad,
                adaptiveMode: .compactStacked, barAxis: .vertical),
            baseInset
        )
    }
    func testSplitColumnSheetDismissRemovesOverlayContainerAndNotifiesVisibilityChange() async throws {
        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                """
                {"bvid":"BVSplitSheetProbe","aid":54321,"title":"Split sheet probe"}
                """.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        let overlay = VideoDetailSplitColumnOverlayController()
        overlay.isSplitColumnMode = true
        let container = VideoDetailSplitColumnSheetContainerController(
            overlay: overlay, viewModel: viewModel, dependencies: dependencies, submitReply: { _, _, _ in },
            onDismissCommentThreadRoute: {})
        var visibilityEvents: [Bool] = []
        container.onOverlayVisibilityChange = { visibilityEvents.append($0) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.addChild(container)
        container.view.frame = CGRect(x: 0, y: 0, width: 669, height: 600)
        host.view.addSubview(container.view)
        container.didMove(toParent: host)
        container.view.layoutIfNeeded()
        XCTAssertFalse(container.view.isUserInteractionEnabled, "无内嵌弹窗时容器视图应关闭交互，避免拦截底层简介与评论滚动")
        let ownerID = ObjectIdentifier(container)
        overlay.presentInlineComposer(
            ownerID: ownerID,
            targetID: "inline-probe",
            content: AnyView(Text("Test Inline Composer")),
            onDismiss: {}
        )
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(container.hasVisibleOverlay)
        XCTAssertTrue(container.view.isUserInteractionEnabled)
        XCTAssertEqual(visibilityEvents, [true])
        XCTAssertEqual(container.view.subviews.count, 1)
        overlay.dismissInlineComposerIfOwned(by: ownerID)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(container.hasVisibleOverlay)
        XCTAssertFalse(container.view.isUserInteractionEnabled, "关闭内嵌输入框后容器视图必须立即停止接收触摸，保证简介与评论均可滑动")
        XCTAssertEqual(visibilityEvents, [true, false])
        XCTAssertTrue(container.view.subviews.isEmpty, "关闭内嵌输入框后必须彻底移除容器视图，否则会持续拦截底层评论区滚动事件")
    }
    @MainActor func testVideoDetailContainerNotifiesOuterBottomToolbarHiddenForUnfoldedPortraitInlineOverlay() throws {
        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                """
                {"bvid":"BV1outerbar1","aid":901,"cid":902,"title":"Outer Bottom Toolbar Sync Test"}
                """.utf8))
        let viewModel = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        let rotationCoordinator = PlaybackRotationCoordinator()
        let model = VideoDetailSwiftUIContainerModel(
            viewModel: viewModel, initialVideo: video, runtimeSettings: runtimeSettings,
            rotationCoordinator: rotationCoordinator, initialContentTab: .detail)
        var outerToolbarEvents: [Bool] = []
        model.onInlineOverlayBottomToolbarHiddenChange = { outerToolbarEvents.append($0) }
        // Unfolded Duo / iPad portrait (`compactStacked` + `.regular`, no folded horizontal bounds).
        let unfoldedPortraitLayout = model.layout(
            in: CGSize(width: 760, height: 1024), safeAreaTop: 24, safeAreaBottom: 20, horizontalSizeClass: .regular,
            rotationCoordinator: rotationCoordinator)
        model.synchronize(layout: unfoldedPortraitLayout)
        XCTAssertEqual(unfoldedPortraitLayout.adaptiveMode, VideoDetailAdaptiveMode.compactStacked)
        XCTAssertFalse(unfoldedPortraitLayout.usesDuoFoldedHorizontalBounds)
        XCTAssertEqual(outerToolbarEvents, [])
        model.setHasActiveInlineOverlay(true)
        XCTAssertTrue(model.contentState.hidesBottomToolbar)
        XCTAssertEqual(outerToolbarEvents, [true])
        model.setHasActiveInlineOverlay(false)
        XCTAssertFalse(model.contentState.hidesBottomToolbar)
        XCTAssertEqual(outerToolbarEvents, [true, false])
    }
    func testBorderedDoubleColumnAndDynamicUniformGridShare16By9CoverRatio() throws {
        for mode in [HomeFeedLayout.doubleColumn, .borderedDoubleColumn] {
            let metrics = HomeFeedLayoutMetrics(
                mode: mode, containerWidth: 440, viewportHeight: 956, horizontalSizeClass: .compact)
            let cover = try XCTUnwrap(metrics.doubleColumnFixedCoverSize)
            XCTAssertEqual(cover.height / cover.width, 9.0 / 16.0, accuracy: 0.001)
        }
        XCTAssertEqual(DynamicGridCardMetrics.videoAspectRatio, 16.0 / 9.0, accuracy: 0.0001)
        XCTAssertEqual(DynamicGridCardMetrics.mediaHeight(forCardWidth: 240), 135)

        let videoDynamicJSON = """
        {
          "id_str": "dyn-video-16x9",
          "type": "DYNAMIC_TYPE_AV",
          "modules": {
            "module_author": { "mid": 1, "name": "UP" },
            "module_dynamic": {
              "major": {
                "type": "MAJOR_TYPE_ARCHIVE",
                "archive": { "aid": "10", "bvid": "BV1test16x9", "title": "横屏测试", "cover": "https://i0.hdslb.com/bfs/archive/test.jpg" }
              }
            }
          }
        }
        """
        let videoDynamic = try JSONDecoder.bili.decode(DynamicFeedItem.self, from: Data(videoDynamicJSON.utf8))
        let videoDisplay = DynamicFeedCardDisplayModel(item: videoDynamic)
        XCTAssertEqual(
            DynamicWaterfallLayoutPlanner.visualAspectRatio(for: videoDynamic, display: videoDisplay) ?? 0,
            16.0 / 9.0, accuracy: 0.0001)
    }

    func testDynamicGridPreviewAdaptsToHomeTitleTypography() {
        let large = DynamicGridCardMetrics.headlineLineAreaHeight(for: .large)
        let accessibility = DynamicGridCardMetrics.headlineLineAreaHeight(for: .accessibility2)
        XCTAssertEqual(large, StableVideoTitleText.minimumTwoLineHeight(for: .homeCompact, dynamicTypeSize: .large))
        XCTAssertGreaterThan(accessibility, large)
        let defaultPreview = DynamicGridCardMetrics.textOnlyBodyHeight(forCardWidth: 195, dynamicTypeSize: .large)
        let accessiblePreview = DynamicGridCardMetrics.textOnlyBodyHeight(
            forCardWidth: 195, dynamicTypeSize: .accessibility2)
        XCTAssertEqual(accessiblePreview - defaultPreview, accessibility - large)
        XCTAssertGreaterThan(
            DynamicGridCardMetrics.metadataRowHeight(for: .accessibility2),
            DynamicGridCardMetrics.metadataRowHeight(for: .large))
    }
    func testTopScrollEdgePolicyUsesAutomaticOnRootAndSoftOnPushedAndSheetPages() {
        XCTAssertFalse(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: false, isPresented: false),
            "Root tabs should use `.automatic` top scroll edge")
        XCTAssertTrue(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: false, isPresented: false),
            "Root tabs must keep `.toolbarBackground(.hidden, for: .navigationBar)`")
        XCTAssertTrue(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: false, isPresented: true),
            "Pushed secondary pages should use system `.soft` top scroll edge")
        XCTAssertFalse(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: false, isPresented: true),
            "Pushed secondary pages keep automatic navigation bar background for `.soft` edge")
        XCTAssertTrue(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: true, isPresented: false),
            "Embedded sheet containers must keep system `.soft` top progressive blur")
        XCTAssertFalse(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: true, isPresented: false),
            "Embedded sheet containers keep automatic navigation bar background (Scheme C)")
        XCTAssertTrue(
            TopScrollEdgePolicy.usesSoftTopScrollEdge(inSheetContainer: true, isPresented: true),
            "Presented modal sheets must keep system `.soft` top progressive blur")
        XCTAssertFalse(
            TopScrollEdgePolicy.hidesNavigationBarBackground(inSheetContainer: true, isPresented: true),
            "Presented modal sheets keep automatic navigation bar background (Scheme C)")
    }
    func testVideoDetailSplitCommentsChromePolicyClearsHomeIndicatorAndCompactsNarrowPlaceholder() {
        XCTAssertEqual(VideoDetailSplitCommentsChromePolicy.toolbarBottomPadding(bottomSafeArea: 0), 16)
        XCTAssertEqual(VideoDetailSplitCommentsChromePolicy.toolbarBottomPadding(bottomSafeArea: 20), 20)
        XCTAssertEqual(VideoDetailSplitCommentsChromePolicy.toolbarBottomPadding(bottomSafeArea: 34), 34)
        XCTAssertEqual(VideoDetailSplitCommentsChromePolicy.toolbarOccupiedHeight(bottomSafeArea: 20), 72)
        XCTAssertEqual(VideoDetailSplitCommentsChromePolicy.bottomScrimHeight(bottomSafeArea: 20), 100)
        XCTAssertEqual(
            VideoDetailSplitCommentsChromePolicy.commentsBottomInset(bottomSafeArea: 20, usesVerticalRail: false),
            88)
        XCTAssertEqual(
            VideoDetailSplitCommentsChromePolicy.commentsBottomInset(bottomSafeArea: 0, usesVerticalRail: false),
            84)
        XCTAssertEqual(
            VideoDetailSplitCommentsChromePolicy.commentsBottomInset(bottomSafeArea: 20, usesVerticalRail: true),
            20)
        XCTAssertEqual(VideoDetailSplitCommentsChromePolicy.resolvedHorizontalPadding(for: 14), 16)
        XCTAssertEqual(VideoDetailSplitCommentsChromePolicy.resolvedHorizontalPadding(for: 24), 24)
        XCTAssertEqual(
            VideoDetailSplitCommentsChromePolicy.composerPlaceholder(
                replyCountText: "571", columnWidth: 348),
            "写评论…")
        XCTAssertEqual(
            VideoDetailSplitCommentsChromePolicy.composerPlaceholder(
                replyCountText: "0", columnWidth: 348),
            "写评论…")
        XCTAssertEqual(
            VideoDetailSplitCommentsChromePolicy.composerPlaceholder(
                replyCountText: "571", columnWidth: 420),
            "写评论…")
        XCTAssertEqual(
            VideoDetailSplitCommentsChromePolicy.composerPlaceholder(
                replyCountText: "571", isInputDisabled: true, disabledPlaceholder: "已关闭评论", columnWidth: 348),
            "已关闭评论")
        XCTAssertFalse(
            VideoDetailSplitCommentsChromePolicy.showsDanmakuInSplitDetailActionStrip(usesVerticalRail: false),
            "方案 A：iPad 横屏双栏发弹幕应移出左栏滚动操作行")
        XCTAssertFalse(
            VideoDetailSplitCommentsChromePolicy.showsDanmakuInSplitDetailActionStrip(usesVerticalRail: true))
        XCTAssertTrue(
            VideoDetailSplitCommentsChromePolicy.showsDanmakuInSplitCommentsBottomToolbar(usesVerticalRail: false),
            "方案 A：iPad 横屏双栏非竖栏模式下发弹幕统一常驻右下角浮岛底栏")
        XCTAssertFalse(
            VideoDetailSplitCommentsChromePolicy.showsDanmakuInSplitCommentsBottomToolbar(usesVerticalRail: true),
            "右侧竖栏模式下由系统竖栏承载发弹幕，不重复出现在横底栏")
    }
    private func makeLocalTestVideo() async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(
            "adaptive-layout-probe-\(UUID().uuidString).mov")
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
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            XCTAssertEqual(
                CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer),
                kCVReturnSuccess)
            let pixelBuffer = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            XCTAssertTrue(adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: Int64(index), timescale: 1)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }
    func testRootFloatingFeedTitleLayoutAdaptsForDuoFoldedCoverDisplay() {
        let standardPhone = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 390, height: 844),
            safeAreaInsets: EdgeInsets(top: 103, leading: 0, bottom: 34, trailing: 0))
        XCTAssertFalse(standardPhone.usesInlineTopChrome)
        XCTAssertEqual(standardPhone.titleOffsetY, -50)
        XCTAssertEqual(standardPhone.extraTopSafeAreaPadding, 0)
        let duoFoldedCover = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 466, height: 678),
            safeAreaInsets: EdgeInsets(top: 25, leading: 0, bottom: 20, trailing: 84))
        XCTAssertTrue(duoFoldedCover.usesInlineTopChrome)
        XCTAssertEqual(duoFoldedCover.titleOffsetY, 0)
        XCTAssertEqual(duoFoldedCover.extraTopSafeAreaPadding, 48)
        let duoFoldedInsetContainer = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 382, height: 678),
            safeAreaInsets: EdgeInsets(top: 25, leading: 0, bottom: 20, trailing: 0),
            windowBoundsSize: CGSize(width: 466, height: 678),
            windowSafeAreaInsets: EdgeInsets(top: 25, leading: 0, bottom: 20, trailing: 84))
        XCTAssertTrue(duoFoldedInsetContainer.usesInlineTopChrome)
        XCTAssertEqual(duoFoldedInsetContainer.titleOffsetY, 0)
        XCTAssertEqual(duoFoldedInsetContainer.extraTopSafeAreaPadding, 48)
        let duoInnerPortrait = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 669, height: 951),
            safeAreaInsets: EdgeInsets(top: 76, leading: 0, bottom: 20, trailing: 0))
        XCTAssertFalse(duoInnerPortrait.usesInlineTopChrome)
        XCTAssertEqual(duoInnerPortrait.titleOffsetY, -50)
        XCTAssertEqual(duoInnerPortrait.extraTopSafeAreaPadding, 0)
        let duoInnerLandscape = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 951, height: 669),
            safeAreaInsets: EdgeInsets(top: 76, leading: 0, bottom: 20, trailing: 0))
        XCTAssertFalse(duoInnerLandscape.usesInlineTopChrome)
        XCTAssertEqual(duoInnerLandscape.titleOffsetY, -50)
        XCTAssertEqual(duoInnerLandscape.extraTopSafeAreaPadding, 0)
        let duoInnerLandscapeVertical = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 951, height: 669),
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 0),
            windowBoundsSize: CGSize(width: 951, height: 669),
            windowSafeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 84))
        XCTAssertTrue(duoInnerLandscapeVertical.usesInlineTopChrome)
        XCTAssertEqual(duoInnerLandscapeVertical.titleOffsetY, 0)
        XCTAssertEqual(duoInnerLandscapeVertical.extraTopSafeAreaPadding, 48)
        // Duo unfolded inner landscape with right vertical rail neutralized on root host AND zero window trailing inset:
        // usesDuoVerticalBar must still preserve inline top chrome so content never jumps upward after pop.
        let duoInnerLandscapeNeutralized = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 951, height: 669),
            safeAreaInsets: EdgeInsets(top: 24, leading: 0, bottom: 34, trailing: 0),
            windowBoundsSize: CGSize(width: 951, height: 669),
            windowSafeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
            usesDuoVerticalBar: true)
        XCTAssertTrue(duoInnerLandscapeNeutralized.usesInlineTopChrome)
        XCTAssertEqual(duoInnerLandscapeNeutralized.titleOffsetY, 0)
        XCTAssertEqual(duoInnerLandscapeNeutralized.extraTopSafeAreaPadding, 48)
        let compactThinNavbar = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 844, height: 390),
            safeAreaInsets: EdgeInsets(top: 36, leading: 0, bottom: 21, trailing: 0))
        XCTAssertFalse(compactThinNavbar.usesInlineTopChrome)
        XCTAssertEqual(compactThinNavbar.titleOffsetY, -32)
        XCTAssertEqual(compactThinNavbar.extraTopSafeAreaPadding, 0)
        // Hidden search tab with top `.searchable` drawer below navigation bar:
        // lift title into top navigation bar row alongside trailing buttons instead of overlapping the search field.
        let hiddenSearchWithDrawer = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 440, height: 956),
            safeAreaInsets: EdgeInsets(top: 168, leading: 0, bottom: 34, trailing: 0),
            windowBoundsSize: CGSize(width: 440, height: 956),
            windowSafeAreaInsets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0),
            hasAttachedTopSearchBar: true)
        XCTAssertFalse(hiddenSearchWithDrawer.usesInlineTopChrome)
        XCTAssertEqual(hiddenSearchWithDrawer.titleOffsetY, -102)
        XCTAssertEqual(hiddenSearchWithDrawer.extraTopSafeAreaPadding, 0)
        // Hidden search tab when search is collapsed into a compact top toolbar button (no drawer):
        // keep standard -50pt offset.
        let hiddenSearchCompactButton = RootFloatingFeedTitleLayout.resolve(
            containerSize: CGSize(width: 440, height: 956),
            safeAreaInsets: EdgeInsets(top: 116, leading: 0, bottom: 34, trailing: 0),
            windowBoundsSize: CGSize(width: 440, height: 956),
            windowSafeAreaInsets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0),
            hasAttachedTopSearchBar: true)
        XCTAssertFalse(hiddenSearchCompactButton.usesInlineTopChrome)
        XCTAssertEqual(hiddenSearchCompactButton.titleOffsetY, -50)
        XCTAssertEqual(hiddenSearchCompactButton.extraTopSafeAreaPadding, 0)
    }
    func testDuoCoverDisplayLocksRootOrientationToPortraitAndAllowsPlaybackLandscape() throws {
        defer { AppOrientationLock.update(to: .portrait, in: nil) }
        AppOrientationLock.update(to: .portrait, in: nil)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let duoCoverPortrait = UIWindow(windowScene: scene)
        duoCoverPortrait.frame = CGRect(x: 0, y: 0, width: 466, height: 678)
        duoCoverPortrait.traitOverrides.horizontalSizeClass = .compact
        duoCoverPortrait.traitOverrides.userInterfaceIdiom = .phone
        XCTAssertFalse(AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: duoCoverPortrait))
        XCTAssertEqual(AppOrientationLock.resolvedSupportedOrientations(for: duoCoverPortrait), .portrait)
        let duoCoverLandscape = UIWindow(windowScene: scene)
        duoCoverLandscape.frame = CGRect(x: 0, y: 0, width: 678, height: 466)
        duoCoverLandscape.traitOverrides.horizontalSizeClass = .compact
        duoCoverLandscape.traitOverrides.verticalSizeClass = .compact
        duoCoverLandscape.traitOverrides.userInterfaceIdiom = .phone
        XCTAssertFalse(AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: duoCoverLandscape))
        XCTAssertEqual(AppOrientationLock.resolvedSupportedOrientations(for: duoCoverLandscape), .portrait)
        let duoInnerPortrait = UIWindow(windowScene: scene)
        duoInnerPortrait.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        duoInnerPortrait.traitOverrides.horizontalSizeClass = .regular
        duoInnerPortrait.traitOverrides.userInterfaceIdiom = .phone
        XCTAssertTrue(AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: duoInnerPortrait))
        XCTAssertEqual(AppOrientationLock.resolvedSupportedOrientations(for: duoInnerPortrait), .allButUpsideDown)
        let duoInnerLandscape = UIWindow(windowScene: scene)
        duoInnerLandscape.frame = CGRect(x: 0, y: 0, width: 951, height: 669)
        duoInnerLandscape.traitOverrides.horizontalSizeClass = .regular
        duoInnerLandscape.traitOverrides.userInterfaceIdiom = .phone
        XCTAssertTrue(AdaptiveLayoutPolicy.allowsUnrestrictedRootOrientation(for: duoInnerLandscape))
        XCTAssertEqual(AppOrientationLock.resolvedSupportedOrientations(for: duoInnerLandscape), .allButUpsideDown)
        // When video/live playback unlocks landscape, Duo cover still allows landscape fullscreen.
        AppOrientationLock.update(to: .allButUpsideDown, in: nil)
        XCTAssertEqual(AppOrientationLock.resolvedSupportedOrientations(for: duoCoverPortrait), .allButUpsideDown)
        // Fold-to-cover display transition helper checks.
        XCTAssertTrue(
            AppOrientationLock.shouldSnapSceneToPortraitOnDisplayTransition(
                supportedOrientations: .portrait, allowsUnrestrictedRootOrientation: false, isScenePortrait: false))
        XCTAssertFalse(
            AppOrientationLock.shouldSnapSceneToPortraitOnDisplayTransition(
                supportedOrientations: .allButUpsideDown, allowsUnrestrictedRootOrientation: false,
                isScenePortrait: false))
        XCTAssertFalse(
            AppOrientationLock.shouldSnapSceneToPortraitOnDisplayTransition(
                supportedOrientations: .portrait, allowsUnrestrictedRootOrientation: true, isScenePortrait: false))
        XCTAssertFalse(
            AppOrientationLock.shouldSnapSceneToPortraitOnDisplayTransition(
                supportedOrientations: .portrait, allowsUnrestrictedRootOrientation: false, isScenePortrait: true))
    }
    @MainActor func testInlineQualityAndSubtitleSheetsAvoidNestedNavigationStackAndPreservePushedRoute() async throws {
        let qualityStore = VideoDetailQualityControlRenderStore()
        let subtitleStore = VideoDetailSubtitleStore()
        let rootVC = UIViewController()
        let destinationVC = UIViewController()
        let navController = UINavigationController(rootViewController: rootVC)
        navController.pushViewController(destinationVC, animated: false)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKey = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 669, height: 951)
        window.rootViewController = navController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousKey?.makeKey()
        }
        func containsNavigationController(in controller: UIViewController) -> Bool {
            if controller is UINavigationController { return true }
            return controller.children.contains { containsNavigationController(in: $0) }
        }
        let inlineQualityHost = UIHostingController(
            rootView: AnyView(
                VideoDetailQuickQualitySelectionSheet(store: qualityStore, selectPlayVariant: { _ in }, close: {})
                    .environment(\.videoDetailSplitSheetDismiss, .init {})))
        destinationVC.addChild(inlineQualityHost)
        inlineQualityHost.view.frame = CGRect(x: 0, y: 400, width: 669, height: 551)
        destinationVC.view.addSubview(inlineQualityHost.view)
        inlineQualityHost.didMove(toParent: destinationVC)
        destinationVC.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(containsNavigationController(in: inlineQualityHost))
        XCTAssertEqual(navController.viewControllers.count, 2)
        inlineQualityHost.willMove(toParent: nil)
        inlineQualityHost.view.removeFromSuperview()
        inlineQualityHost.removeFromParent()
        let inlineSubtitleHost = UIHostingController(
            rootView: AnyView(
                VideoDetailSubtitleSelectionSheet(store: subtitleStore, onSelect: { _ in }, close: {}).environment(
                    \.videoDetailSplitSheetDismiss, .init {})))
        destinationVC.addChild(inlineSubtitleHost)
        inlineSubtitleHost.view.frame = CGRect(x: 0, y: 400, width: 669, height: 551)
        destinationVC.view.addSubview(inlineSubtitleHost.view)
        inlineSubtitleHost.didMove(toParent: destinationVC)
        destinationVC.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(containsNavigationController(in: inlineSubtitleHost))
        XCTAssertEqual(navController.viewControllers.count, 2)
        inlineSubtitleHost.willMove(toParent: nil)
        inlineSubtitleHost.view.removeFromSuperview()
        inlineSubtitleHost.removeFromParent()
        let modalQualityHost = UIHostingController(
            rootView: AnyView(
                VideoDetailQuickQualitySelectionSheet(store: qualityStore, selectPlayVariant: { _ in }, close: {})))
        let modalSubtitleHost = UIHostingController(
            rootView: AnyView(VideoDetailSubtitleSelectionSheet(store: subtitleStore, onSelect: { _ in }, close: {})))
        window.rootViewController = modalQualityHost
        modalQualityHost.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(containsNavigationController(in: modalQualityHost))
        window.rootViewController = modalSubtitleHost
        modalSubtitleHost.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(containsNavigationController(in: modalSubtitleHost))
    }
    func testUsesVerticalRailForTwoColumnVideoDetailRespectsDuoInnerAxisOnly() {
        XCTAssertTrue(
            AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
                containerSize: CGSize(width: 951, height: 669), userInterfaceIdiom: .phone, innerAxis: .vertical))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
                containerSize: CGSize(width: 951, height: 669), userInterfaceIdiom: .phone, innerAxis: .horizontal))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
                containerSize: CGSize(width: 669, height: 951), userInterfaceIdiom: .phone, innerAxis: .vertical))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
                containerSize: CGSize(width: 466, height: 678), userInterfaceIdiom: .phone, innerAxis: .vertical))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
                containerSize: CGSize(width: 390, height: 844), userInterfaceIdiom: .phone, innerAxis: .vertical))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
                containerSize: CGSize(width: 1180, height: 820), userInterfaceIdiom: .pad, innerAxis: .vertical))
    }
    func testSupportsDuoNativeVerticalBarMatchesSystemOrientations() {
        XCTAssertTrue(
            AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: CGSize(width: 466, height: 678), userInterfaceIdiom: .phone))
        XCTAssertTrue(
            AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: CGSize(width: 951, height: 669), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: CGSize(width: 669, height: 951), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: CGSize(width: 390, height: 844), userInterfaceIdiom: .phone))
        XCTAssertFalse(
            AdaptiveLayoutPolicy.supportsDuoNativeVerticalBar(
                containerSize: CGSize(width: 1180, height: 820), userInterfaceIdiom: .pad))
    }
    func testDuoTrailingSafeAreaAdditionalInsetTracksVerticalRailAndResetsOnHorizontal() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoTrailingSafeAreaAdditionalInset(
                hostSafeAreaRight: 84, hostAdditionalRight: 0, parentSafeAreaRight: 84), -84, accuracy: 0.1)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoTrailingSafeAreaAdditionalInset(
                hostSafeAreaRight: 84, hostAdditionalRight: -84, parentSafeAreaRight: 84), -84, accuracy: 0.1)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoTrailingSafeAreaAdditionalInset(
                hostSafeAreaRight: 0, hostAdditionalRight: -84, parentSafeAreaRight: 84), -84, accuracy: 0.1)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoTrailingSafeAreaAdditionalInset(
                hostSafeAreaRight: 0, hostAdditionalRight: -84, parentSafeAreaRight: 0), 0, accuracy: 0.1)
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoTrailingSafeAreaAdditionalInset(
                hostSafeAreaRight: 0, hostAdditionalRight: 0, parentSafeAreaRight: 0), 0, accuracy: 0.1)
    }
    @MainActor func testDuoCoverTrailingSafeAreaCoordinatorReferenceCountsSharedHost() {
        final class TokenBox {}
        let host = UIViewController()
        let nav = UINavigationController(rootViewController: host)
        nav.loadViewIfNeeded()
        host.loadViewIfNeeded()
        let boxA = TokenBox()
        let boxB = TokenBox()
        let tokenA = ObjectIdentifier(boxA)
        let tokenB = ObjectIdentifier(boxB)
        DuoCoverTrailingSafeAreaCoordinator.activate(token: tokenA, host: host, parentSafeAreaRight: 84)
        DuoCoverTrailingSafeAreaCoordinator.activate(token: tokenB, host: host, parentSafeAreaRight: 84)
        XCTAssertEqual(host.additionalSafeAreaInsets.right, -84, accuracy: 0.1)
        XCTAssertEqual(DuoCoverTrailingSafeAreaCoordinator.activeTokenCount(for: host), 2)
        DuoCoverTrailingSafeAreaCoordinator.deactivate(token: tokenA, host: host)
        XCTAssertEqual(host.additionalSafeAreaInsets.right, -84, accuracy: 0.1)
        XCTAssertEqual(DuoCoverTrailingSafeAreaCoordinator.activeTokenCount(for: host), 1)
        DuoCoverTrailingSafeAreaCoordinator.deactivate(token: tokenB, host: host)
        XCTAssertEqual(host.additionalSafeAreaInsets.right, 0, accuracy: 0.1)
        XCTAssertEqual(DuoCoverTrailingSafeAreaCoordinator.activeTokenCount(for: host), 0)
    }
    @MainActor func testDuoCoverTrailingSafeAreaNeutralizerPreservesInsetDuringCoveredPushAndRestoresOnRemoval() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 500, height: 900))
        let host = UIViewController()
        let nav = UINavigationController(rootViewController: host)
        nav.additionalSafeAreaInsets.right = 84
        window.rootViewController = nav
        window.makeKeyAndVisible()
        nav.view.layoutIfNeeded()
        host.view.layoutIfNeeded()

        let neutralizer = DuoCoverTrailingSafeAreaNeutralizer.Controller(isActive: true)
        host.addChild(neutralizer)
        host.view.addSubview(neutralizer.view)
        neutralizer.didMove(toParent: host)
        neutralizer.viewWillAppear(false)
        neutralizer.viewDidAppear(false)

        XCTAssertEqual(host.additionalSafeAreaInsets.right, -84, accuracy: 0.1)
        XCTAssertEqual(DuoCoverTrailingSafeAreaCoordinator.activeTokenCount(for: host), 1)

        // Simulating a push onto VideoDetailView covering `host` (including off-window layout/safeArea updates)
        // must NOT clear host's trailing inset mid-transition.
        neutralizer.viewWillDisappear(true)
        neutralizer.viewDidDisappear(true)
        host.view.removeFromSuperview()
        neutralizer.viewSafeAreaInsetsDidChange()
        neutralizer.viewDidLayoutSubviews()
        XCTAssertEqual(host.additionalSafeAreaInsets.right, -84, accuracy: 0.1)
        XCTAssertEqual(DuoCoverTrailingSafeAreaCoordinator.activeTokenCount(for: host), 1)

        // Removing the neutralizer (e.g. popping `host`) must restore the inset and release the token.
        neutralizer.willMove(toParent: nil)
        neutralizer.view.removeFromSuperview()
        neutralizer.removeFromParent()
        XCTAssertEqual(host.additionalSafeAreaInsets.right, 0, accuracy: 0.1)
        XCTAssertEqual(DuoCoverTrailingSafeAreaCoordinator.activeTokenCount(for: host), 0)

        window.isHidden = true
    }
    @MainActor func testFavoriteResourceEntryParsesUGCFirstCIDAndOriginalSortFastPath() throws {
        let json = """
        {
          "medias": [
            {
              "id": 123456,
              "bvid": "BV1favTest123",
              "title": "收藏夹测试视频",
              "cover": "https://i0.hdslb.com/bfs/archive/test.jpg",
              "duration": 321,
              "fav_time": 1700000000,
              "upper": { "mid": 42, "name": "测试UP", "face": "https://i0.hdslb.com/bfs/face/test.jpg" },
              "cnt_info": { "play": 8888, "collect": 99 },
              "ugc": { "first_cid": 987654321 }
            }
          ]
        }
        """
        let payload = try JSONDecoder().decode(DynamicJSONValue.self, from: Data(json.utf8))
        let entries = payload.accountVideoEntries
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].bvid, "BV1favTest123")
        XCTAssertEqual(entries[0].aid, 123456)
        XCTAssertEqual(entries[0].cid, 987654321)
        XCTAssertEqual(entries[0].videoItem.cid, 987654321)
        XCTAssertEqual(LibraryVideoOrder.original.arrange(entries, query: "   "), entries)
    }

    func testPortraitShrunkBelowVideoDetentEliminatesTopGapAcrossDevices() {
        let phoneProMaxShrunk = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 440,
            containerHeight: 956,
            playerBottomY: 310,
            playerCenterX: 220,
            videoAspectRatio: 9.0 / 16.0
        )
        XCTAssertEqual(phoneProMaxShrunk.belowVideoDetentHeight, 620)
        XCTAssertNil(phoneProMaxShrunk.portraitVideoSheetMaxFraction)

        let phoneProShrunk = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 393,
            containerHeight: 852,
            playerBottomY: 280,
            playerCenterX: 196.5,
            videoAspectRatio: 9.0 / 16.0
        )
        XCTAssertEqual(phoneProShrunk.belowVideoDetentHeight, 546)
        XCTAssertNil(phoneProShrunk.portraitVideoSheetMaxFraction)

        let phoneSEShrunk = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 375,
            containerHeight: 667,
            playerBottomY: 231,
            playerCenterX: 187.5,
            videoAspectRatio: 9.0 / 16.0
        )
        XCTAssertEqual(phoneSEShrunk.belowVideoDetentHeight, 410)
        XCTAssertNil(phoneSEShrunk.portraitVideoSheetMaxFraction)

        let duoOuterShrunk = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: true,
            usesFullscreenLayout: false,
            containerWidth: 466,
            containerHeight: 678,
            playerBottomY: 262,
            playerCenterX: 233,
            videoAspectRatio: 9.0 / 16.0,
            isDuoDisplay: true
        )
        XCTAssertEqual(duoOuterShrunk.belowVideoDetentHeight, 372)
        XCTAssertNil(duoOuterShrunk.portraitVideoSheetMaxFraction)

        let phoneExpanded = AppVideoSheetContext(
            adaptiveMode: .compactStacked,
            horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false,
            usesFullscreenLayout: false,
            containerWidth: 440,
            containerHeight: 956,
            playerBottomY: 683,
            playerCenterX: 220,
            videoAspectRatio: 9.0 / 16.0
        )
        XCTAssertNil(phoneExpanded.belowVideoDetentHeight)
        XCTAssertEqual(phoneExpanded.portraitVideoSheetMaxFraction, 0.65)
    }

    @MainActor func testCommentSheetLimitsMaxHeightKeyIsRetiredAndPortraitDefault16x9SettingPersistsAndBacksUp() throws {
        let suiteName = "cc.bili.tests.portraitAndCommentDefault.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Legacy saved false value for the retired comment sheet max height toggle must be purged on launch.
        defaults.set(false, forKey: CommentInteractionSettings.limitsSheetMaxHeightKey)
        let store = LibraryStore(userDefaults: defaults)
        XCTAssertNil(defaults.object(forKey: CommentInteractionSettings.limitsSheetMaxHeightKey))
        XCTAssertTrue(CommentInteractionSettings.defaultLimitsSheetMaxHeight)

        // New portrait default 16:9 switch defaults to true, persists, propagates to runtime settings, and backs up.
        XCTAssertTrue(store.videoDetailPortraitDefaultStandardAspectEnabled)
        store.setVideoDetailPortraitDefaultStandardAspectEnabled(false)
        XCTAssertFalse(store.videoDetailPortraitDefaultStandardAspectEnabled)

        let reloaded = LibraryStore(userDefaults: defaults)
        XCTAssertFalse(reloaded.videoDetailPortraitDefaultStandardAspectEnabled)

        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        runtimeSettings.bind(reloaded)
        XCTAssertFalse(runtimeSettings.portraitVideoDefaultStandardAspectEnabled)

        let archive = SettingsBackupService.exportArchive(from: defaults)
        XCTAssertNil(archive.entries[CommentInteractionSettings.limitsSheetMaxHeightKey])
        let restoreSuite = "cc.bili.tests.portraitBackupRestore.\(UUID().uuidString)"
        let restoreDefaults = try XCTUnwrap(UserDefaults(suiteName: restoreSuite))
        defer { restoreDefaults.removePersistentDomain(forName: restoreSuite) }
        try SettingsBackupService.importArchive(archive, into: restoreDefaults)
        let restoredStore = LibraryStore(userDefaults: restoreDefaults)
        XCTAssertFalse(restoredStore.videoDetailPortraitDefaultStandardAspectEnabled)
    }

    @MainActor func testPadGridColumnDensityAdaptsIPadGridsWithoutAffectingPhoneOrDuo() throws {
        // Default & normalized fallback
        XCTAssertEqual(PadGridColumnDensity.defaultValue, .standard)
        XCTAssertEqual(PadGridColumnDensity.normalized(nil), .standard)
        XCTAssertEqual(PadGridColumnDensity.normalized("invalid"), .standard)
        XCTAssertEqual(PadGridColumnDensity.normalized("spacious"), .spacious)
        XCTAssertEqual(PadGridColumnDensity.normalized("compact"), .compact)

        // Settings picker visibility is strictly iPad-only.
        XCTAssertTrue(MineSettingsVisibilityPolicy.showsPadGridColumnDensityPicker(isPadIdiom: true))
        XCTAssertFalse(MineSettingsVisibilityPolicy.showsPadGridColumnDensityPicker(isPadIdiom: false))

        // iPad Pro 13" portrait (1032x1376) & landscape (1376x1032) across Home / Dynamic / Search Discovery.
        for (density, expectedPortrait, expectedLandscape) in [
            (PadGridColumnDensity.spacious, 2, 3),
            (PadGridColumnDensity.standard, 3, 4),
            (PadGridColumnDensity.compact, 4, 5),
        ] {
            let portraitHome = HomeFeedLayoutMetrics(
                mode: .doubleColumn, containerWidth: 1032, viewportHeight: 1376,
                horizontalSizeClass: .regular, padGridColumnDensity: density)
            let landscapeHome = HomeFeedLayoutMetrics(
                mode: .doubleColumn, containerWidth: 1376, viewportHeight: 1032,
                horizontalSizeClass: .regular, padGridColumnDensity: density)
            XCTAssertEqual(portraitHome.doubleColumns.count, expectedPortrait, "13\" portrait home for \(density)")
            XCTAssertEqual(landscapeHome.doubleColumns.count, expectedLandscape, "13\" landscape home for \(density)")

            let portraitDynamic = DynamicFeedLayoutGeometry.resolve(
                containerSize: CGSize(width: 1032, height: 1376), horizontalSizeClass: .regular,
                layoutMode: .waterfall, padGridColumnDensity: density)
            let landscapeDynamic = DynamicFeedLayoutGeometry.resolve(
                containerSize: CGSize(width: 1376, height: 1032), horizontalSizeClass: .regular,
                layoutMode: .uniformGrid, padGridColumnDensity: density)
            XCTAssertEqual(portraitDynamic.columnCount, expectedPortrait, "13\" portrait dynamic for \(density)")
            XCTAssertEqual(landscapeDynamic.columnCount, expectedLandscape, "13\" landscape dynamic for \(density)")

            XCTAssertEqual(
                AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                    containerWidth: 1032, containerHeight: 1376, horizontalSizeClass: .regular,
                    padGridColumnDensity: density),
                expectedPortrait, "13\" portrait search discovery for \(density)")
            XCTAssertEqual(
                AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                    containerWidth: 1376, containerHeight: 1032, horizontalSizeClass: .regular,
                    padGridColumnDensity: density),
                expectedLandscape, "13\" landscape search discovery for \(density)")

            // iPad Pro 11" portrait (834x1194) & landscape (1194x834).
            let ipad11Portrait = HomeFeedLayoutMetrics(
                mode: .doubleColumn, containerWidth: 834, viewportHeight: 1194,
                horizontalSizeClass: .regular, padGridColumnDensity: density)
            let ipad11Landscape = HomeFeedLayoutMetrics(
                mode: .doubleColumn, containerWidth: 1194, viewportHeight: 834,
                horizontalSizeClass: .regular, padGridColumnDensity: density)
            XCTAssertEqual(ipad11Portrait.doubleColumns.count, expectedPortrait, "11\" portrait home for \(density)")
            XCTAssertEqual(ipad11Landscape.doubleColumns.count, expectedLandscape, "11\" landscape home for \(density)")
            XCTAssertEqual(
                AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                    containerWidth: 834, containerHeight: 1194, horizontalSizeClass: .regular,
                    padGridColumnDensity: density),
                expectedPortrait, "11\" portrait search discovery for \(density)")
            XCTAssertEqual(
                AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                    containerWidth: 1194, containerHeight: 834, horizontalSizeClass: .regular,
                    padGridColumnDensity: density),
                expectedLandscape, "11\" landscape search discovery for \(density)")
        }

        // iPad mini portrait (744x1133) & landscape (1133x744) + iPad 9th 10.2" landscape (1080x810) honor all 3 tiers.
        for (density, expectedPortrait, expectedLandscape) in [
            (PadGridColumnDensity.spacious, 2, 3),
            (PadGridColumnDensity.standard, 3, 4),
            (PadGridColumnDensity.compact, 4, 5),
        ] {
            XCTAssertEqual(
                HomeFeedLayoutMetrics(
                    mode: .doubleColumn, containerWidth: 744, viewportHeight: 1133,
                    horizontalSizeClass: .regular, padGridColumnDensity: density,
                    userInterfaceIdiom: .pad).doubleColumns.count,
                expectedPortrait, "mini portrait home for \(density)")
            XCTAssertEqual(
                HomeFeedLayoutMetrics(
                    mode: .doubleColumn, containerWidth: 1133, viewportHeight: 744,
                    horizontalSizeClass: .regular, padGridColumnDensity: density,
                    userInterfaceIdiom: .pad).doubleColumns.count,
                expectedLandscape, "mini landscape home for \(density)")
            XCTAssertEqual(
                HomeFeedLayoutMetrics(
                    mode: .doubleColumn, containerWidth: 1080, viewportHeight: 810,
                    horizontalSizeClass: .regular, padGridColumnDensity: density,
                    userInterfaceIdiom: .pad).doubleColumns.count,
                expectedLandscape, "10.2\" landscape home for \(density)")
            XCTAssertEqual(
                AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                    containerWidth: 744, containerHeight: 1133, horizontalSizeClass: .regular,
                    padGridColumnDensity: density, userInterfaceIdiom: .pad),
                expectedPortrait, "mini portrait search discovery for \(density)")
            XCTAssertEqual(
                AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                    containerWidth: 1080, containerHeight: 810, horizontalSizeClass: .regular,
                    padGridColumnDensity: density, userInterfaceIdiom: .pad),
                expectedLandscape, "10.2\" landscape search discovery for \(density)")

            // Safe-area-cropped heights (ScrollView/GeometryReader inside NavigationStack + floating TabBar)
            // still honor iPad density on 11", Air/10th, 9th, and mini landscape — both with .pad and .unspecified.
            for (label, width, croppedHeight) in [
                ("11\" landscape cropped", CGFloat(1194), CGFloat(680)),
                ("Air 11\" landscape cropped", CGFloat(1180), CGFloat(665)),
                ("9th landscape cropped", CGFloat(1080), CGFloat(655)),
                ("mini landscape cropped", CGFloat(1133), CGFloat(590)),
            ] {
                XCTAssertEqual(
                    HomeFeedLayoutMetrics(
                        mode: .doubleColumn, containerWidth: width, viewportHeight: croppedHeight,
                        horizontalSizeClass: .regular, padGridColumnDensity: density,
                        userInterfaceIdiom: .pad).doubleColumns.count,
                    expectedLandscape, "\(label) (.pad) for \(density)")
                XCTAssertEqual(
                    HomeFeedLayoutMetrics(
                        mode: .doubleColumn, containerWidth: width, viewportHeight: croppedHeight,
                        horizontalSizeClass: .regular, padGridColumnDensity: density).doubleColumns.count,
                    expectedLandscape, "\(label) (.unspecified) for \(density)")
                XCTAssertEqual(
                    DynamicFeedLayoutGeometry.resolve(
                        containerSize: CGSize(width: width, height: croppedHeight), horizontalSizeClass: .regular,
                        layoutMode: .waterfall, padGridColumnDensity: density,
                        userInterfaceIdiom: .pad).columnCount,
                    expectedLandscape, "\(label) dynamic for \(density)")
                XCTAssertEqual(
                    AdaptiveLayoutPolicy.searchDiscoveryColumnCount(
                        containerWidth: width, containerHeight: croppedHeight, horizontalSizeClass: .regular,
                        padGridColumnDensity: density, userInterfaceIdiom: .pad),
                    expectedLandscape, "\(label) search discovery for \(density)")
            }
        }

        // iPad gridViewportSize restores vertical safe-area insets so portrait-ish multitasking windows keep portrait cap.
        let restoredWindow = AdaptiveLayoutPolicy.gridViewportSize(
            containerSize: CGSize(width: 860, height: 780),
            safeAreaInsets: EdgeInsets(top: 70, leading: 0, bottom: 90, trailing: 0),
            safeWidth: 860)
        XCTAssertEqual(restoredWindow, CGSize(width: 860, height: 940))
        XCTAssertEqual(
            HomeFeedLayoutMetrics(
                mode: .doubleColumn, containerWidth: restoredWindow.width, viewportHeight: restoredWindow.height,
                horizontalSizeClass: .regular, padGridColumnDensity: .spacious,
                userInterfaceIdiom: .pad).doubleColumns.count, 2)

        // iPad Stage Manager / Split View / Dynamic UP Hub split pane (<1024pt landscape) is never misclassified as Duo.
        XCTAssertEqual(
            HomeFeedLayoutMetrics(
                mode: .doubleColumn, containerWidth: 960, viewportHeight: 660,
                horizontalSizeClass: .regular, padGridColumnDensity: .spacious,
                userInterfaceIdiom: .pad).doubleColumns.count, 3)
        XCTAssertEqual(
            DynamicFeedLayoutGeometry.resolve(
                containerSize: CGSize(width: 890, height: 675), horizontalSizeClass: .regular,
                layoutMode: .waterfall, padGridColumnDensity: .spacious,
                userInterfaceIdiom: .pad).columnCount, 3)
        // Medium iPad Split View (600x1024): spacious caps to 2 (never jumps up to 3 when narrowing),
        // while standard and compact degrade naturally to 3.
        XCTAssertEqual(
            HomeFeedLayoutMetrics(
                mode: .doubleColumn, containerWidth: 600, viewportHeight: 1024,
                horizontalSizeClass: .regular, padGridColumnDensity: .spacious,
                userInterfaceIdiom: .pad).doubleColumns.count, 2)
        XCTAssertEqual(
            HomeFeedLayoutMetrics(
                mode: .doubleColumn, containerWidth: 600, viewportHeight: 1024,
                horizontalSizeClass: .regular, padGridColumnDensity: .standard,
                userInterfaceIdiom: .pad).doubleColumns.count, 3)
        XCTAssertEqual(
            HomeFeedLayoutMetrics(
                mode: .doubleColumn, containerWidth: 600, viewportHeight: 1024,
                horizontalSizeClass: .regular, padGridColumnDensity: .compact,
                userInterfaceIdiom: .pad).doubleColumns.count, 3)

        // Narrow iPad Slide Over degrades to 2 cols; iPhone & iPhone Duo remain untouched across all densities.
        for density in PadGridColumnDensity.allCases {
            XCTAssertEqual(
                HomeFeedLayoutMetrics(
                    mode: .doubleColumn, containerWidth: 400, viewportHeight: 1024,
                    horizontalSizeClass: .compact, padGridColumnDensity: density,
                    userInterfaceIdiom: .pad).doubleColumns.count, 2)

            // iPhone & iPhone Duo remain completely untouched across all densities (both .phone and .unspecified).
            for idiom in [UIUserInterfaceIdiom.phone, .unspecified] {
                XCTAssertEqual(
                    HomeFeedLayoutMetrics(
                        mode: .doubleColumn, containerWidth: 390, viewportHeight: 844,
                        horizontalSizeClass: .compact, padGridColumnDensity: density,
                        userInterfaceIdiom: idiom).doubleColumns.count, 2)
                XCTAssertEqual(
                    HomeFeedLayoutMetrics(
                        mode: .doubleColumn, containerWidth: 440, viewportHeight: 956,
                        horizontalSizeClass: .compact, padGridColumnDensity: density,
                        userInterfaceIdiom: idiom).doubleColumns.count, 2)
                XCTAssertEqual(
                    HomeFeedLayoutMetrics(
                        mode: .doubleColumn, containerWidth: 466, viewportHeight: 678,
                        horizontalSizeClass: .compact, padGridColumnDensity: density,
                        userInterfaceIdiom: idiom).doubleColumns.count, 2)
                XCTAssertEqual(
                    HomeFeedLayoutMetrics(
                        mode: .doubleColumn, containerWidth: 669, viewportHeight: 951,
                        horizontalSizeClass: .regular, padGridColumnDensity: density,
                        userInterfaceIdiom: idiom).doubleColumns.count, 3)
                XCTAssertEqual(
                    HomeFeedLayoutMetrics(
                        mode: .doubleColumn, containerWidth: 951, viewportHeight: 669,
                        horizontalSizeClass: .regular, padGridColumnDensity: density,
                        userInterfaceIdiom: idiom).doubleColumns.count, 4)
            }
        }

        // Persistence, RootRuntimeSettingsSnapshot propagation, and SettingsBackupService round-trip.
        let suiteName = "cc.bili.tests.padGridDensity.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = LibraryStore(userDefaults: defaults)
        XCTAssertEqual(store.padGridColumnDensity, .standard)
        XCTAssertEqual(RootRuntimeSettingsSnapshot(libraryStore: store).padGridColumnDensity, .standard)

        store.setPadGridColumnDensity(.compact)
        XCTAssertEqual(store.padGridColumnDensity, .compact)
        XCTAssertEqual(LibraryStore(userDefaults: defaults).padGridColumnDensity, .compact)
        XCTAssertEqual(RootRuntimeSettingsSnapshot(libraryStore: store).padGridColumnDensity, .compact)

        let archive = SettingsBackupService.exportArchive(from: defaults)
        XCTAssertNotNil(archive.entries[PadGridColumnDensity.storageKey])
        let restoreSuite = "cc.bili.tests.padGridDensityRestore.\(UUID().uuidString)"
        let restoreDefaults = try XCTUnwrap(UserDefaults(suiteName: restoreSuite))
        defer { restoreDefaults.removePersistentDomain(forName: restoreSuite) }
        try SettingsBackupService.importArchive(archive, into: restoreDefaults)
        XCTAssertEqual(LibraryStore(userDefaults: restoreDefaults).padGridColumnDensity, .compact)
    }

    @MainActor func testPortraitPlayingInteractiveCollapseDefersSwiftUIRedrawAndVideoSheetContextUntilSettledOrFlushed() throws {
        let suiteName = "cc.bili.tests.p1PortraitCollapse.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let libraryStore = LibraryStore(userDefaults: defaults)
        libraryStore.setVideoDetailPortraitDefaultStandardAspectEnabled(false)
        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                """
                {"bvid":"BVPortraitCollapse120Hz","title":"Portrait interactive collapse","cid":202,"dimension":{"width":1080,"height":1920,"rotate":0}}
                """.utf8))
        let detailVM = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        let runtimeSettings = VideoDetailRuntimeSettingsStore()
        runtimeSettings.bind(libraryStore)
        let coordinator = PlaybackRotationCoordinator()
        let containerModel = VideoDetailSwiftUIContainerModel(
            viewModel: detailVM, initialVideo: video, runtimeSettings: runtimeSettings,
            rotationCoordinator: coordinator, initialContentTab: .detail)
        let overlay = VideoDetailSplitColumnOverlayController()
        containerModel.bindSplitColumnOverlay(overlay)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        containerModel.updatePlaybackActivityForTesting(true)
        XCTAssertTrue(containerModel.isInteractiveScrollCollapseActive)

        let bounds = CGSize(width: 390, height: 844)
        let safeAreaTop: CGFloat = 59
        containerModel.applyRootSafeAreaInsetsWithoutAnimation(UIEdgeInsets(top: safeAreaTop, left: 0, bottom: 34, right: 0))
        let initialLayout = containerModel.layout(
            in: bounds, safeAreaTop: safeAreaTop, safeAreaBottom: 34,
            horizontalSizeClass: .compact, rotationCoordinator: coordinator)
        containerModel.synchronize(layout: initialLayout)
        overlay.updateVideoSheetContext(containerModel.videoSheetContext, immediate: true)

        let expandedHeight = containerModel.expandedPlayerHeight(bounds: bounds)
        let minimumHeight = containerModel.minimumPlayerHeight(forWidth: bounds.width)
        XCTAssertGreaterThan(expandedHeight - minimumHeight, 100)
        XCTAssertEqual(initialLayout.playerFrame.height, expandedHeight, accuracy: 0.5)
        XCTAssertEqual(overlay.videoSheetContext.playerBottomY, safeAreaTop + expandedHeight, accuracy: 0.5)

        var cancellables = Set<AnyCancellable>()
        var modelObjectWillChangeCount = 0
        var sheetContextBroadcastCount = 0
        containerModel.objectWillChange.sink { _ in modelObjectWillChangeCount += 1 }.store(in: &cancellables)
        overlay.$videoSheetContext.dropFirst().sink { _ in sheetContextBroadcastCount += 1 }.store(in: &cancellables)

        let playingConfig = containerModel.sheetConfiguration(for: initialLayout)
        containerModel.contentState.sheetDriver.updateConfiguration(playingConfig, targetOuterOffset: 0)
        modelObjectWillChangeCount = 0
        sheetContextBroadcastCount = 0

        // Simulate 120Hz interactive dragging/deceleration frames: zero SwiftUI objectWillChange & zero videoSheetContext broadcasts.
        containerModel.contentState.sheetDriver.setScrollInteracting(true)
        for step in stride(from: CGFloat(10), through: CGFloat(180), by: 10) {
            containerModel.handleSheetOuterOffsetChange(step, configuration: playingConfig)
        }
        XCTAssertEqual(modelObjectWillChangeCount, 0)
        XCTAssertEqual(sheetContextBroadcastCount, 0)
        XCTAssertTrue(overlay.defersVideoSheetContextBroadcast)
        XCTAssertTrue(containerModel.hasPendingInteractiveCollapseLayoutCommit)
        XCTAssertEqual(containerModel.interactiveScrollOffset, 180, accuracy: 0.5)

        // Even if an unrelated geometry update arrives mid-drag, playerBottomY broadcast stays deferred.
        let midDragContext = AppVideoSheetContext(
            adaptiveMode: .compactStacked, horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false, usesFullscreenLayout: false,
            containerWidth: bounds.width, containerHeight: bounds.height,
            playerBottomY: safeAreaTop + containerModel.interactivePlayerHeight(forOffset: 180, bounds: bounds),
            playerCenterX: bounds.width / 2, videoAspectRatio: 9.0 / 16.0)
        overlay.updateVideoSheetContext(midDragContext)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(sheetContextBroadcastCount, 0)
        XCTAssertEqual(overlay.videoSheetContext.playerBottomY, safeAreaTop + expandedHeight, accuracy: 0.5)

        // Presenting a bottom sheet mid-drag flushes the exact live playerBottomY synchronously.
        let expectedMidHeight = containerModel.interactivePlayerHeight(forOffset: 180, bounds: bounds)
        overlay.flushPendingVideoSheetContextIfNeeded()
        XCTAssertEqual(sheetContextBroadcastCount, 1)
        XCTAssertEqual(overlay.videoSheetContext.playerBottomY, safeAreaTop + expectedMidHeight, accuracy: 0.5)

        // Continuing interaction to 260pt still emits zero SwiftUI objectWillChange and zero extra broadcasts.
        let finalOffset = min(260, playingConfig.maxTravel)
        containerModel.handleSheetOuterOffsetChange(finalOffset, configuration: playingConfig)
        XCTAssertEqual(modelObjectWillChangeCount, 0)
        XCTAssertEqual(sheetContextBroadcastCount, 1)

        // Settling interaction commits SwiftUI layout once and broadcasts the exact settled playerBottomY.
        let expectedSettledHeight = containerModel.interactivePlayerHeight(forOffset: finalOffset, bounds: bounds)
        containerModel.handleSheetInteractionSettled(outerOffset: finalOffset, configuration: playingConfig)
        XCTAssertEqual(modelObjectWillChangeCount, 1)
        XCTAssertEqual(sheetContextBroadcastCount, 2)
        XCTAssertFalse(containerModel.hasPendingInteractiveCollapseLayoutCommit)
        XCTAssertFalse(overlay.defersVideoSheetContextBroadcast)
        XCTAssertEqual(overlay.videoSheetContext.playerBottomY, safeAreaTop + expectedSettledHeight, accuracy: 0.5)

        let settledLayout = containerModel.layout(
            in: bounds, safeAreaTop: safeAreaTop, safeAreaBottom: 34,
            horizontalSizeClass: .compact, rotationCoordinator: coordinator)
        XCTAssertEqual(settledLayout.playerFrame.height, expectedSettledHeight, accuracy: 0.5)

        // Standalone overlay test: presenting selectionSheet flushes deferred playerBottomY synchronously.
        let standaloneOverlay = VideoDetailSplitColumnOverlayController()
        standaloneOverlay.updateVideoSheetContext(midDragContext, immediate: true)
        standaloneOverlay.setVideoSheetContextBroadcastDeferred(true)
        let pendingContext = AppVideoSheetContext(
            adaptiveMode: .compactStacked, horizontalSizeClassIsRegular: false,
            usesDuoFoldedHorizontalBounds: false, usesFullscreenLayout: false,
            containerWidth: bounds.width, containerHeight: bounds.height,
            playerBottomY: safeAreaTop + minimumHeight,
            playerCenterX: bounds.width / 2, videoAspectRatio: 9.0 / 16.0)
        standaloneOverlay.updateVideoSheetContext(pendingContext)
        XCTAssertEqual(standaloneOverlay.videoSheetContext.playerBottomY, midDragContext.playerBottomY, accuracy: 0.5)
        standaloneOverlay.selectionSheet = VideoDetailSplitSelectionSheetPayload(
            sectionTitle: "清晰度", items: [], selectItem: { _ in })
        XCTAssertEqual(standaloneOverlay.videoSheetContext.playerBottomY, safeAreaTop + minimumHeight, accuracy: 0.5)
    }
}
