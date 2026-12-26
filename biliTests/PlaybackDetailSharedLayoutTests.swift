import Combine
import SwiftUI
import UIKit
import XCTest

@testable import bili

final class PlaybackDetailSharedLayoutTests: XCTestCase {
    @MainActor func testFullWidthAspectRatioUsesAspectHeightAndStableSixteenNineFloor() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
        let minimum = VideoDetailShellLayout.standardPlayerHeight(forWidth: bounds.width)
        // Height must not exceed width; only pictures taller than 16:9 apply.
        for ratio: CGFloat in [1, 4.0 / 3, 3.0 / 2, 1.77] {
            let expanded = bounds.width / ratio
            for playing in [false, true] {
                XCTAssertEqual(
                    VideoDetailShellLayout.supportsInteractiveCollapse(
                        videoAspectRatio: ratio, isPlaybackActive: playing), playing)
                for requested in [nil, expanded - 100, minimum, CGFloat(0)] as [CGFloat?] {
                    let layout = VideoDetailShellLayout.resolve(
                        bounds: bounds, safeAreaTop: 59, videoAspectRatio: ratio, currentPlayerHeight: requested,
                        isPlaybackActive: playing, isLandscape: false, isPortraitFullscreen: false)
                    XCTAssertEqual(layout.playerFrame.width, bounds.width)
                    XCTAssertEqual(layout.playerFrame.height, max(minimum, requested ?? expanded), accuracy: 0.001)
                    XCTAssertEqual(layout.playerFrame.minY, 59)
                    XCTAssertEqual(layout.contentTopInset, expanded)
                    XCTAssertEqual(layout.danmakuCanvasSize, CGSize(width: bounds.width, height: expanded))
                }
                let scrollHeight = VideoDetailShellLayout.scrollContentMinimumHeight(
                    viewportHeight: 785, expandedPlayerHeight: expanded, minimumPlayerHeight: minimum)
                XCTAssertEqual(scrollHeight - 785, expanded - minimum, accuracy: 0.001)
            }
        }
    }
    @MainActor func testFullWidthAspectRatioLeavesVerticalWidescreenAndFullscreenUnchanged() {
        let portraitBounds = CGRect(x: 0, y: 0, width: 390, height: 844)
        let standard = VideoDetailShellLayout.standardPlayerHeight(forWidth: 390)
        for ratio: CGFloat in [0.05, 9.0 / 16, 3.0 / 4, 0.99, 16.0 / 9, 2, 21.0 / 9] {
            let expanded = ratio < 0.9 ? max(standard, min(max(844 * 0.65, 390), max(standard, 844 * 0.72))) : standard
            for playing in [true, false] {
                let layout = VideoDetailShellLayout.resolve(
                    bounds: portraitBounds, safeAreaTop: 59, videoAspectRatio: ratio, currentPlayerHeight: 54,
                    isPlaybackActive: playing, isLandscape: false, isPortraitFullscreen: false)
                XCTAssertEqual(layout.playerFrame.height, standard)
                XCTAssertEqual(layout.danmakuCanvasSize.height, expanded)
                XCTAssertEqual(layout.contentTopInset, expanded)
            }
        }
        for ratio: CGFloat in [1, 4.0 / 3, 3.0 / 2, 9.0 / 16, 16.0 / 9, 2] {
            for landscape in [false, true] {
                let bounds = landscape ? CGRect(x: 0, y: 0, width: 844, height: 390) : portraitBounds
                let layout = VideoDetailShellLayout.resolve(
                    bounds: bounds, safeAreaTop: 59, videoAspectRatio: ratio, currentPlayerHeight: 100,
                    isPlaybackActive: true, isLandscape: landscape, isPortraitFullscreen: !landscape)
                XCTAssertEqual(layout.playerFrame, bounds)
                XCTAssertEqual(layout.danmakuCanvasSize, bounds.size)
                XCTAssertNil(layout.contentTopInset)
            }
        }
        for ratio: CGFloat in [0, -1, 0.99, 16.0 / 9, 2, .infinity, .nan] {
            XCTAssertFalse(VideoDetailShellLayout.usesFullWidthAspectRatioVideo(videoAspectRatio: ratio))
        }
    }
    @MainActor func testFullWidthAspectRatioModelScrollsCollapsesAndPreservesContentTabPositions() throws {
        let dependencies = AppDependencies()
        let model = try makeAspectRatioContainerModel(dependencies: dependencies, width: 1200, height: 900)
        model.updatePlaybackActivityForTesting(true)
        let size = CGSize(width: 390, height: 844)
        let coordinator = model.rotationCoordinator
        let expanded = size.width * 3 / 4
        let minimum = VideoDetailShellLayout.standardPlayerHeight(forWidth: size.width)
        let distance = expanded - minimum
        XCTAssertTrue(model.isInteractiveScrollCollapseActive)
        XCTAssertEqual(
            model.layout(in: size, safeAreaTop: 59, rotationCoordinator: coordinator).playerFrame.height, expanded,
            accuracy: 0.001)
        model.recordInteractiveScrollOffset(tab: .detail, offset: 20, selectedTab: .detail, bounds: size)
        XCTAssertEqual(
            model.layout(in: size, safeAreaTop: 59, rotationCoordinator: coordinator).playerFrame.height, expanded - 20,
            accuracy: 0.001)
        model.recordInteractiveScrollOffset(tab: .detail, offset: distance + 120, selectedTab: .detail, bounds: size)
        XCTAssertEqual(
            model.layout(in: size, safeAreaTop: 59, rotationCoordinator: coordinator).playerFrame.height, minimum)
        XCTAssertFalse(model.isCollapsedChromeActive)
        XCTAssertEqual(model.interactiveScrollContentMinimumPlayerHeight(forWidth: size.width), 0)
        XCTAssertEqual(model.prepareInteractiveTabChange(to: .comments, bounds: size), distance, accuracy: 0.001)
        model.recordInteractiveScrollOffset(tab: .comments, offset: distance, selectedTab: .comments, bounds: size)
        XCTAssertEqual(model.prepareInteractiveTabChange(to: .detail, bounds: size), distance + 120, accuracy: 0.001)
        model.recordInteractiveScrollOffset(tab: .detail, offset: distance + 120, selectedTab: .detail, bounds: size)
        model.recordInteractiveScrollOffset(tab: .detail, offset: 0, selectedTab: .detail, bounds: size)
        XCTAssertEqual(
            model.layout(in: size, safeAreaTop: 59, rotationCoordinator: coordinator).playerFrame.height, expanded,
            accuracy: 0.001)
    }
    @MainActor func testFullWidthAspectRatioIsProductionBehaviorRegardlessOfRetiredSettings() throws {
        let dependencies = AppDependencies()
        // Previously saved OFF values must no longer disable production behavior.
        let key = "cc.bili.videoDetail.fullWidthPortraitExperimentEnabled.v1"
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: key)
        defer { if let previous { defaults.set(previous, forKey: key) } else { defaults.removeObject(forKey: key) } }
        defaults.set(false, forKey: key)
        let model = try makeAspectRatioContainerModel(dependencies: dependencies, width: 1200, height: 800)
        model.updatePlaybackActivityForTesting(true)
        let size = CGSize(width: 390, height: 844)
        XCTAssertEqual(
            model.layout(in: size, safeAreaTop: 59, rotationCoordinator: model.rotationCoordinator).playerFrame.height,
            size.width * 2 / 3, accuracy: 0.001)
        model.recordInteractiveScrollOffset(tab: .detail, offset: 1000, selectedTab: .detail, bounds: size)
        XCTAssertEqual(
            model.layout(in: size, safeAreaTop: 59, rotationCoordinator: model.rotationCoordinator).playerFrame.height,
            VideoDetailShellLayout.standardPlayerHeight(forWidth: size.width))
        let narrow = try makeAspectRatioContainerModel(dependencies: dependencies, width: 100, height: 2000)
        XCTAssertEqual(narrow.videoAspectRatio, VideoDetailInitialVideoGeometry.defaultAspectRatio)
        XCTAssertEqual(
            narrow.layout(in: size, safeAreaTop: 59, rotationCoordinator: narrow.rotationCoordinator).playerFrame
                .height, VideoDetailShellLayout.standardPlayerHeight(forWidth: size.width), accuracy: 0.001)
    }
    @MainActor private func makeAspectRatioContainerModel(dependencies: AppDependencies, width: Int, height: Int) throws
        -> VideoDetailSwiftUIContainerModel
    {
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                """
                {"bvid":"BVAspectRatioLayoutProbe","title":"Aspect ratio layout probe","cid":1,"dimension":{"width":\(width),"height":\(height),"rotate":0}}
                """.utf8))
        let detail = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        return VideoDetailSwiftUIContainerModel(
            viewModel: detail, initialVideo: video, runtimeSettings: runtime,
            rotationCoordinator: PlaybackRotationCoordinator(), initialContentTab: .detail)
    }
    @MainActor func testFullWidthAspectRatioContainerCollapsesThroughItsActualScrollHost() async throws {
        let dependencies = AppDependencies()
        for (sourceWidth, sourceHeight) in [(1000, 1000), (1200, 900), (1200, 800)] {
            let model = try makeAspectRatioContainerModel(
                dependencies: dependencies, width: sourceWidth, height: sourceHeight)
            let root = VideoDetailSwiftUIContainer(
                viewModel: model.viewModel, model: model, runtimeSettings: model.runtimeSettings,
                rotationCoordinator: model.rotationCoordinator, selectedContentTab: .constant(.detail),
                sheetRoute: .constant(nil), splitColumnOverlay: VideoDetailSplitColumnOverlayController(),
                submitReply: { _, _, _ in }, dependencies: dependencies, onShowNetworkDiagnostics: {},
                onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onReply: { _ in },
                openVideoOwnerRoute: nil, onShowMoreControls: { _ in }, onDismissMoreControls: {},
                onRequestFullscreen: {}, onExitFullscreen: {}, onToggleDanmaku: {}, onShowDanmakuSettings: {},
                onNavigateBack: {})
            let controller = UIHostingController(
                rootView: root.environmentObject(dependencies).environmentObject(dependencies.libraryStore).environment(dependencies.libraryStore)
                    .environmentObject(dependencies.sessionStore))
            let window = try makeWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            let previousWindow = window.windowScene?.windows.first { $0.isKeyWindow }
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                previousWindow?.makeKey()
            }
            try await waitUntil("initial layout for \(sourceWidth)x\(sourceHeight)") {
                model.playerFrame.width > 0 && model.contentState.topInset > 0
            }
            model.updatePlaybackActivityForTesting(true)
            let width = model.playerFrame.width
            let expanded = width * CGFloat(sourceHeight) / CGFloat(sourceWidth)
            let minimum = VideoDetailShellLayout.standardPlayerHeight(forWidth: width)
            XCTAssertEqual(model.playerFrame.height, expanded, accuracy: 0.001)
            controller.view.layoutIfNeeded()
            let scrollView = try XCTUnwrap(detailScrollViews(in: controller.view).first)
            XCTAssertGreaterThanOrEqual(
                scrollView.contentSize.height + scrollView.contentInset.bottom - scrollView.bounds.height,
                expanded - minimum)
            // The production host deliberately ignores offsets until a user drag
            // begins. Drive that public delegate lifecycle instead of bypassing it.
            scrollView.delegate?.scrollViewWillBeginDragging?(scrollView)
            scrollView.setContentOffset(CGPoint(x: 0, y: expanded - minimum + 50), animated: false)
            scrollView.delegate?.scrollViewDidEndDragging?(scrollView, willDecelerate: false)
            try await waitUntil("collapse for \(sourceWidth)x\(sourceHeight)") {
                abs(model.playerFrame.height - minimum) < 0.5
            }
            XCTAssertEqual(model.playerFrame.height, minimum)
            XCTAssertEqual(model.contentState.topInset, expanded, accuracy: 0.001)
            XCTAssertFalse(model.isCollapsedChromeActive)
            scrollView.setContentOffset(.zero, animated: false)
            try await waitUntil("expansion for \(sourceWidth)x\(sourceHeight)") {
                abs(model.playerFrame.height - expanded) < 0.5
            }
            XCTAssertEqual(model.playerFrame.height, expanded, accuracy: 0.001)
        }
    }
    @MainActor private func detailScrollViews(in view: UIView) -> [UIScrollView] {
        let own = (view as? UIScrollView).map { [$0] } ?? []
        return own + view.subviews.flatMap { detailScrollViews(in: $0) }
    }
    @MainActor func testDanmakuCanvasStaysExpandedAcrossCollapseAndPauseButChangesForFullscreen() {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
        let aspect: CGFloat = 9.0 / 16
        let expanded = VideoDetailShellLayout.expandedPlayerHeight(bounds: bounds.size, videoAspectRatio: aspect)
        for playing in [true, false] {
            for height in [expanded, 350, 220, 54] {
                let layout = VideoDetailShellLayout.resolve(
                    bounds: bounds, safeAreaTop: 59, videoAspectRatio: aspect, currentPlayerHeight: height,
                    isPlaybackActive: playing, isLandscape: false, isPortraitFullscreen: false)
                XCTAssertEqual(layout.danmakuCanvasSize, CGSize(width: 390, height: expanded))
                XCTAssertLessThanOrEqual(layout.playerFrame.height, expanded)
            }
        }
        for landscape in [false, true] {
            let fullscreenBounds = landscape ? CGRect(x: 0, y: 0, width: 844, height: 390) : bounds
            let layout = VideoDetailShellLayout.resolve(
                bounds: fullscreenBounds, safeAreaTop: 0, videoAspectRatio: aspect, currentPlayerHeight: 220,
                isPlaybackActive: true, isLandscape: landscape, isPortraitFullscreen: !landscape)
            XCTAssertEqual(layout.danmakuCanvasSize, fullscreenBounds.size)
        }
        let wide = VideoDetailShellLayout.resolve(
            bounds: bounds, safeAreaTop: 59, videoAspectRatio: 16.0 / 9, currentPlayerHeight: 54,
            isPlaybackActive: false, isLandscape: false, isPortraitFullscreen: false)
        XCTAssertEqual(wide.danmakuCanvasSize.height, VideoDetailShellLayout.standardPlayerHeight(forWidth: 390))
    }
    @MainActor func testContentUpdateGateCoalescesDeferredChangesIntoOneRefresh() async {
        let gate = VideoDetailContentUpdateGate()
        gate.receiveUpdate()
        gate.setUpdatesDeferred(true)
        gate.receiveUpdate()
        gate.receiveUpdate()
        XCTAssertEqual(gate.revision, 0)
        gate.setUpdatesDeferred(false)
        XCTAssertEqual(gate.revision, 1)
        gate.setUpdatesDeferred(false)
        XCTAssertEqual(gate.revision, 1)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        XCTAssertEqual(gate.revision, 1)
    }
    @MainActor func testContentRenderStorePublishesOnlyLatestDeferredSnapshot() {
        let store = VideoDetailInteractionRenderStore()
        var publicationCount = 0
        let cancellable = store.objectWillChange.sink { publicationCount += 1 }
        store.setUpdatesDeferred(true)
        store.update(
            interactionState: VideoInteractionState(), interactionMessage: "first", isMutatingInteraction: false,
            isMutatingLike: false, isMutatingCoin: false, isMutatingFavorite: false, isMutatingFollow: false,
            playbackFallbackMessage: nil)
        store.update(
            interactionState: VideoInteractionState(), interactionMessage: "latest", isMutatingInteraction: false,
            isMutatingLike: false, isMutatingCoin: false, isMutatingFavorite: false, isMutatingFollow: false,
            playbackFallbackMessage: nil)
        XCTAssertNil(store.interactionMessage)
        XCTAssertEqual(publicationCount, 0)
        store.setUpdatesDeferred(false)
        XCTAssertEqual(store.interactionMessage, "latest")
        XCTAssertEqual(publicationCount, 1)
        withExtendedLifetime(cancellable) {}
    }
    @MainActor func testPlaybackRenderStorePublishesOnlyLatestDeferredSnapshot() {
        let store = VideoDetailPlaybackRenderStore()
        var publicationCount = 0
        let cancellable = store.objectWillChange.sink { publicationCount += 1 }
        store.setUpdatesDeferred(true)
        store.update(VideoDetailPlaybackRenderSnapshot(historyCID: 1))
        store.update(VideoDetailPlaybackRenderSnapshot(historyCID: 2))
        XCTAssertNil(store.historyCID)
        XCTAssertEqual(publicationCount, 0)
        store.setUpdatesDeferred(false)
        XCTAssertEqual(store.historyCID, 2)
        XCTAssertEqual(publicationCount, 1)
        withExtendedLifetime(cancellable) {}
    }
    @MainActor func testPortraitWidthUsesSmallestAvailableShortSide() {
        XCTAssertEqual(
            PlaybackDetailStableLayout.portraitWidth(
                containerSize: CGSize(width: 844, height: 390), fullscreenSize: CGSize(width: 852, height: 393),
                windowSize: CGSize(width: 375, height: 812)), 375)
    }
    @MainActor func testPortraitWidthWorksWithoutWindowSize() {
        XCTAssertEqual(
            PlaybackDetailStableLayout.portraitWidth(
                containerSize: CGSize(width: 393, height: 852), fullscreenSize: CGSize(width: 852, height: 393),
                windowSize: nil), 393)
    }
    @MainActor func testSharedPlayerAndContentMetrics() {
        XCTAssertEqual(PlaybackDetailPlayerMetrics.standardHeight(for: 393), 221.0625)
        XCTAssertEqual(PlaybackDetailContentMetrics.contentWidth(for: 393), 353)
        XCTAssertEqual(PlaybackDetailContentMetrics.contentWidth(for: 12), 0)
    }
    @MainActor func testUIKitShellLayoutUsesStandardPortraitPlayerAndContentFrames() {
        let layout = PlaybackDetailShellLayout(
            bounds: CGRect(x: 0, y: 0, width: 393, height: 852), safeAreaTop: 59,
            playerHeight: PlaybackDetailShellLayout.standardPlayerHeight(for: 393),
            contentTopInset: PlaybackDetailShellLayout.standardPlayerHeight(for: 393), usesFullscreenLayout: false)
        XCTAssertEqual(layout.playerFrame, CGRect(x: 0, y: 59, width: 393, height: 221))
        XCTAssertEqual(layout.contentFrame, CGRect(x: 0, y: 59, width: 393, height: 793))
        XCTAssertEqual(layout.contentTopInset, 221)
    }
    @MainActor func testUIKitShellLayoutMakesThePlayerTheOnlyLandscapeSurface() {
        let layout = PlaybackDetailShellLayout(
            bounds: CGRect(x: 0, y: 0, width: 852, height: 393), safeAreaTop: 0, playerHeight: 221,
            contentTopInset: 221, usesFullscreenLayout: true)
        XCTAssertEqual(layout.playerFrame, CGRect(x: 0, y: 0, width: 852, height: 393))
        XCTAssertEqual(layout.contentFrame, CGRect(x: 0, y: 393, width: 852, height: 393))
        XCTAssertNil(layout.contentTopInset)
    }
    @MainActor func testVideoDetailShellLayoutReservesExpandedContentInsetDuringCollapse() {
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 393, height: 852), safeAreaTop: 59, videoAspectRatio: 16.0 / 9.0,
            currentPlayerHeight: 54, isPlaybackActive: false, isLandscape: false, isPortraitFullscreen: false)
        XCTAssertEqual(layout.playerFrame.height, VideoDetailShellLayout.standardPlayerHeight(forWidth: 393))
        XCTAssertEqual(
            layout.contentTopInset,
            VideoDetailShellLayout.expandedPlayerHeight(
                bounds: CGSize(width: 393, height: 852), videoAspectRatio: 16.0 / 9.0))
        XCTAssertEqual(layout.contentFrame, CGRect(x: 0, y: 59, width: 393, height: 793))
    }
    @MainActor func testVideoLayoutReservesPortraitTopAndFillsLandscapeRoot() {
        for size in [CGSize(width: 420, height: 912), CGSize(width: 1368, height: 630)] {
            let bounds = CGRect(origin: .zero, size: size)
            let landscape = size.width > size.height
            let layout = VideoDetailShellLayout.resolve(
                bounds: bounds, safeAreaTop: 62, videoAspectRatio: 4.0 / 3.0, currentPlayerHeight: nil,
                isPlaybackActive: true, isLandscape: landscape, isPortraitFullscreen: false)
            if landscape {
                XCTAssertEqual(layout.playerFrame, bounds)
                XCTAssertNil(layout.contentTopInset)
            } else {
                XCTAssertEqual(layout.playerFrame.minY, 62)
                XCTAssertEqual(layout.contentFrame.minY, 62)
                XCTAssertEqual(layout.contentTopInset, layout.playerFrame.height)
            }
        }
    }
    @MainActor func testFullscreenLayoutFreezesContentFrameAtLastEmbeddedSize() {
        // 旋转到横屏时内容区沿用上一次竖屏尺寸：其中的 UIKit 评论表
        // 宽度不变，行高缓存与滚动几何在旋转前后完整存活。
        let embeddedSize = CGSize(width: 393, height: 793)
        let landscape = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 852, height: 393), safeAreaTop: 0, videoAspectRatio: 16.0 / 9.0,
            currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: true, isPortraitFullscreen: false,
            fullscreenContentFrameSize: embeddedSize)
        XCTAssertTrue(landscape.usesFullscreenLayout)
        XCTAssertEqual(landscape.playerFrame, CGRect(x: 0, y: 0, width: 852, height: 393))
        XCTAssertEqual(landscape.contentFrame, CGRect(x: 0, y: 393, width: 393, height: 793))
        let portraitFullscreen = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 393, height: 852), safeAreaTop: 0, videoAspectRatio: 16.0 / 9.0,
            currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: false, isPortraitFullscreen: true,
            fullscreenContentFrameSize: embeddedSize)
        XCTAssertEqual(portraitFullscreen.contentFrame, CGRect(x: 0, y: 852, width: 393, height: 793))
        // 未提供冻结尺寸时退回旧行为（随转场尺寸缩放）。
        let fallback = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 852, height: 393), safeAreaTop: 0, videoAspectRatio: 16.0 / 9.0,
            currentPlayerHeight: nil, isPlaybackActive: true, isLandscape: true, isPortraitFullscreen: false)
        XCTAssertEqual(fallback.contentFrame.width, 852)
    }
    @MainActor func testVideoDetailInitialVideoGeometryUsesPageDimensionWhenTopLevelDimensionIsMissing() {
        let pageDimension = VideoDimension(width: 1080, height: 1920, rotate: nil)
        let video = VideoItem(
            bvid: "BV1initial", aid: nil, title: "竖屏视频", pic: nil, desc: nil, duration: nil, pubdate: nil, owner: nil,
            stat: nil, cid: 1, pages: [VideoPage(cid: 1, page: 1, part: "P1", duration: 1, dimension: pageDimension)],
            dimension: nil, historyResumeTime: nil, historyCID: nil)
        XCTAssertEqual(VideoDetailInitialVideoGeometry.metadataAspectRatio(for: video), 9.0 / 16.0)
    }
    @MainActor func testVideoDetailInteractiveCollapseKeepsPlayingVerticalVideoAtStandardHeight() {
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 420, height: 912), safeAreaTop: 62, videoAspectRatio: 9.0 / 16.0,
            currentPlayerHeight: 0, isPlaybackActive: true, isLandscape: false, isPortraitFullscreen: false)
        XCTAssertEqual(layout.playerFrame.height, VideoDetailShellLayout.standardPlayerHeight(forWidth: 420))
        XCTAssertEqual(
            layout.contentTopInset,
            VideoDetailShellLayout.expandedPlayerHeight(
                bounds: CGSize(width: 420, height: 912), videoAspectRatio: 9.0 / 16.0))
    }
    @MainActor func testVideoDetailInteractiveCollapseKeepsVerticalVideoAtLeastStandardHeightWhenPaused() {
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 420, height: 912), safeAreaTop: 62, videoAspectRatio: 9.0 / 16.0,
            currentPlayerHeight: 0, isPlaybackActive: false, isLandscape: false, isPortraitFullscreen: false)
        XCTAssertEqual(layout.playerFrame.height, VideoDetailShellLayout.standardPlayerHeight(forWidth: 420))
    }
    @MainActor func testInteractiveScrollContentUsesPlayerCollapseDistance() {
        XCTAssertEqual(
            VideoDetailShellLayout.scrollContentMinimumHeight(
                viewportHeight: 812, expandedPlayerHeight: 420,
                minimumPlayerHeight: VideoDetailShellLayout.collapsedToolbarHeight), 1178)
        XCTAssertEqual(
            VideoDetailShellLayout.scrollContentMinimumHeight(
                viewportHeight: 812, expandedPlayerHeight: 40,
                minimumPlayerHeight: VideoDetailShellLayout.collapsedToolbarHeight), 812)
        XCTAssertEqual(
            VideoDetailShellLayout.scrollContentMinimumHeight(
                viewportHeight: 812, expandedPlayerHeight: 420, minimumPlayerHeight: 236), 996)
    }
    @MainActor func testInteractiveScrollMetricsSeparatePlayerCollapseFromContentScroll() {
        let metrics = VideoDetailShellLayout.interactiveScrollMetrics(
            scrollOffset: 120, expandedPlayerHeight: 420, minimumPlayerHeight: 236)
        XCTAssertEqual(metrics.collapseOffset, 120)
        XCTAssertEqual(metrics.contentOffset, 0)
        XCTAssertFalse(metrics.isPlayerCollapsed)
        let collapsed = VideoDetailShellLayout.interactiveScrollMetrics(
            scrollOffset: 240, expandedPlayerHeight: 420, minimumPlayerHeight: 236)
        XCTAssertEqual(collapsed.collapseOffset, 184)
        XCTAssertEqual(collapsed.contentOffset, 56)
        XCTAssertTrue(collapsed.isPlayerCollapsed)
    }
    @MainActor func testInteractiveScrollMetricsKeepTheTotalOffsetContinuousAcrossTheMinimum() {
        let beforeMinimum = VideoDetailShellLayout.interactiveScrollMetrics(
            scrollOffset: 183, expandedPlayerHeight: 420, minimumPlayerHeight: 236)
        let afterMinimum = VideoDetailShellLayout.interactiveScrollMetrics(
            scrollOffset: 185, expandedPlayerHeight: 420, minimumPlayerHeight: 236)
        XCTAssertEqual(beforeMinimum.collapseOffset, 183)
        XCTAssertEqual(beforeMinimum.contentOffset, 0)
        XCTAssertEqual(afterMinimum.collapseOffset, 184)
        XCTAssertEqual(afterMinimum.contentOffset, 1)
    }
    @MainActor func testVideoDetailInteractiveCollapseDoesNotShrinkPlayingLandscapeVideo() {
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 420, height: 912), safeAreaTop: 62, videoAspectRatio: 16.0 / 9.0,
            currentPlayerHeight: VideoDetailShellLayout.collapsedToolbarHeight, isPlaybackActive: true,
            isLandscape: false, isPortraitFullscreen: false)
        XCTAssertEqual(layout.playerFrame.height, VideoDetailShellLayout.standardPlayerHeight(forWidth: 420))
        XCTAssertEqual(layout.contentTopInset, layout.playerFrame.height)
    }
    @MainActor func testVideoDetailPausedLandscapeVideoDoesNotShrinkAndCoversOnlyOnManualUpwardDrag() throws {
        let layout = VideoDetailShellLayout.resolve(
            bounds: CGRect(x: 0, y: 0, width: 420, height: 912), safeAreaTop: 62, videoAspectRatio: 16.0 / 9.0,
            currentPlayerHeight: 0, isPlaybackActive: false, isLandscape: false, isPortraitFullscreen: false)
        let standard = VideoDetailShellLayout.standardPlayerHeight(forWidth: 420)
        XCTAssertEqual(layout.playerFrame.height, standard)
        XCTAssertFalse(
            VideoDetailShellLayout.supportsInteractiveCollapse(videoAspectRatio: 16.0 / 9.0, isPlaybackActive: false))
        XCTAssertFalse(
            VideoDetailShellLayout.supportsInteractiveCollapse(videoAspectRatio: 16.0 / 9.0, isPlaybackActive: true))
        let dependencies = AppDependencies()
        let model = try makeAspectRatioContainerModel(dependencies: dependencies, width: 1920, height: 1080)
        let size = CGSize(width: 420, height: 912)
        let coordinator = model.rotationCoordinator
        model.updatePlaybackActivityForTesting(true)
        let playingLayout = model.layout(in: size, safeAreaTop: 62, rotationCoordinator: coordinator)
        model.synchronize(layout: playingLayout)
        XCTAssertEqual(playingLayout.playerFrame.height, standard)
        // Playing scroll down to 500pt, then pause -> must NOT auto-cover!
        model.handleInteractiveScrollPhase(tab: .detail, phase: .tracking, selectedTab: .detail)
        model.recordContentScrollOffset(tab: .detail, offset: 500, selectedTab: .detail, bounds: size)
        model.handleInteractiveScrollPhase(tab: .detail, phase: .idle, selectedTab: .detail)
        model.updatePlaybackActivityForTesting(false)
        XCTAssertEqual(model.pausedContentCoverOffset, 0, "pausing while already scrolled must not auto-cover")
        XCTAssertEqual(model.contentState.sheetDriver.outerOffset, 0, accuracy: 0.01)
        XCTAssertEqual(
            model.layout(in: size, safeAreaTop: 62, rotationCoordinator: coordinator).playerFrame.height, standard)
        // Inner content scroll while paused without outer sheet drag -> still must NOT cover!
        model.recordContentScrollOffset(tab: .detail, offset: 540, selectedTab: .detail, bounds: size)
        XCTAssertEqual(model.pausedContentCoverOffset, 0)
        // Outer sheet manually dragged up while paused -> slides player out 1:1 to 44pt bar without shrinking player!
        let pausedConfig = model.contentState.sheetDriver.configuration
        let expectedMinTopY = VideoDetailShellLayout.pausedCollapsedBarHeight
        let expectedMaxTravel = standard - expectedMinTopY
        XCTAssertTrue(pausedConfig.isPausedCoverMode)
        XCTAssertEqual(pausedConfig.restingTopY, standard, accuracy: 0.5)
        XCTAssertEqual(pausedConfig.minimumTopY, expectedMinTopY, accuracy: 0.5)
        XCTAssertEqual(pausedConfig.maxTravel, expectedMaxTravel, accuracy: 0.5)
        model.contentState.sheetDriver.updateConfiguration(pausedConfig, targetOuterOffset: 100)
        XCTAssertEqual(model.pausedContentCoverOffset, 100, accuracy: 0.5)
        XCTAssertEqual(
            model.layout(in: size, safeAreaTop: 62, rotationCoordinator: coordinator).playerFrame.height, standard)
        // Continue outer sheet past maxTravel -> clamps at 44pt collapsed resume bar.
        model.contentState.sheetDriver.updateConfiguration(pausedConfig, targetOuterOffset: standard + 100)
        XCTAssertEqual(model.pausedContentCoverOffset, expectedMaxTravel, accuracy: 0.5)
        XCTAssertEqual(
            model.contentVisibleTopY(for: model.layout(in: size, safeAreaTop: 62, rotationCoordinator: coordinator)),
            expectedMinTopY, accuracy: 0.5)
        XCTAssertTrue(model.isStatusBarCoveredBySheet, "full collapse must switch status bar to adaptive contrast")
        // Switching to unvisited comments tab while collapsed keeps comments independent at offset 0 (no blank gap or offset pollution).
        XCTAssertEqual(model.prepareInteractiveSwipeTargetOffset(to: .comments) ?? -1, 0, accuracy: 0.5)
        // Outer sheet moves down -> reveals video 1:1 while preserving inner reading position.
        model.contentState.sheetDriver.updateConfiguration(pausedConfig, targetOuterOffset: expectedMaxTravel - 100)
        XCTAssertEqual(model.pausedContentCoverOffset, expectedMaxTravel - 100, accuracy: 0.5)
        model.contentState.sheetDriver.updateConfiguration(pausedConfig, targetOuterOffset: 0)
        XCTAssertEqual(model.pausedContentCoverOffset, 0, accuracy: 0.5)
        XCTAssertFalse(
            model.isStatusBarCoveredBySheet, "returning to resting state must restore light-on-black status bar")
        // Re-collapse then resume playback -> clears cover cleanly WITHOUT jumping inner scroll offset.
        model.contentState.sheetDriver.updateConfiguration(pausedConfig, targetOuterOffset: expectedMaxTravel)
        XCTAssertEqual(model.pausedContentCoverOffset, expectedMaxTravel, accuracy: 0.5)
        model.updatePlaybackActivityForTesting(true)
        XCTAssertEqual(model.pausedContentCoverOffset, 0, accuracy: 0.5)
        XCTAssertNil(
            model.contentState.scrollAdjustment, "independent sheet must not mutate inner scroll offset on resume")
    }
    @MainActor func testVideoDetailNestedSheetConfigurationGrabberPolicyAndZeroRelativeSlideGeometry() {
        let config = VideoDetailContentSheetConfiguration(
            restingTopY: 240, minimumTopY: 54, standardPlayerHeight: 240, topSafeArea: 62, isPausedCoverMode: true,
            isCompactStacked: true)
        XCTAssertEqual(config.maxTravel, 186)
        XCTAssertEqual(config.pausedTopBarContentInset, 116)
        XCTAssertEqual(config.sheetTopY(forOuterOffset: 0), 240)
        XCTAssertEqual(config.sheetTopY(forOuterOffset: 100), 140)
        XCTAssertEqual(config.sheetTopY(forOuterOffset: 186), 54)
        XCTAssertEqual(config.coverOffset(forOuterOffset: 0), 0)
        XCTAssertEqual(config.coverOffset(forOuterOffset: 120), 120)
        XCTAssertEqual(config.coverOffset(forOuterOffset: 186), 186)
        XCTAssertEqual(config.collapsedHeaderRatio(forOuterOffset: 0), 0, accuracy: 0.001)
        XCTAssertEqual(config.collapsedHeaderRatio(forOuterOffset: 93), 0.5, accuracy: 0.001)
        XCTAssertEqual(config.collapsedHeaderRatio(forOuterOffset: 186), 1.0, accuracy: 0.001)
        XCTAssertFalse(config.usesAdaptiveStatusBarStyle(forOuterOffset: 0))
        XCTAssertFalse(config.usesAdaptiveStatusBarStyle(forOuterOffset: 155))
        XCTAssertTrue(config.usesAdaptiveStatusBarStyle(forOuterOffset: 183))
        XCTAssertTrue(config.usesAdaptiveStatusBarStyle(forOuterOffset: 186))
        XCTAssertFalse(config.usesCollapsedToolbar(forOuterOffset: 155))
        XCTAssertTrue(config.usesCollapsedToolbar(forOuterOffset: 183))
        XCTAssertTrue(config.usesCollapsedToolbar(forOuterOffset: 186))
        XCTAssertTrue(config.usesCollapsedToolbar(forOuterOffset: 176, currentlyVisible: true))
        XCTAssertFalse(config.usesCollapsedToolbar(forOuterOffset: 170, currentlyVisible: true))
        // Vertical video: collapsed toolbar stays hidden until visible player passes standard 16:9 height.
        let verticalConfig = VideoDetailContentSheetConfiguration(
            restingTopY: 500, minimumTopY: 54, standardPlayerHeight: 240, topSafeArea: 62, isPausedCoverMode: true,
            isCompactStacked: true)
        XCTAssertEqual(verticalConfig.maxTravel, 446)
        XCTAssertEqual(verticalConfig.collapsedHeaderRatio(forOuterOffset: 0), 0, accuracy: 0.001)
        XCTAssertEqual(verticalConfig.collapsedHeaderRatio(forOuterOffset: 260), 0, accuracy: 0.001)
        XCTAssertEqual(verticalConfig.collapsedHeaderRatio(forOuterOffset: 353), 0.5, accuracy: 0.001)
        XCTAssertEqual(verticalConfig.collapsedHeaderRatio(forOuterOffset: 446), 1.0, accuracy: 0.001)
        let splitConfig = VideoDetailContentSheetConfiguration(
            restingTopY: 0, minimumTopY: 0, standardPlayerHeight: 0, topSafeArea: 0, isPausedCoverMode: false,
            isCompactStacked: false)
        XCTAssertEqual(splitConfig.collapsedHeaderRatio(forOuterOffset: 0), 0)
        XCTAssertEqual(splitConfig.pausedTopBarContentInset, 0)
        // Snap policy verification: binary velocity-projected snap (never stranded half-collapsed).
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.snapTargetOffset(
                currentOffset: 140, velocityY: -0.5, maxTravel: 186, isPausedCoverMode: true), 0)
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.snapTargetOffset(
                currentOffset: 60, velocityY: 0.5, maxTravel: 186, isPausedCoverMode: true), 186)
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.snapTargetOffset(
                currentOffset: 110, velocityY: 0, maxTravel: 186, isPausedCoverMode: true), 186,
            "releasing past 50% snaps cleanly to full collapse")
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.snapTargetOffset(
                currentOffset: 70, velocityY: 0, maxTravel: 186, isPausedCoverMode: true), 0,
            "releasing before 50% snaps cleanly back to full expand")
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.snapTargetOffset(
                currentOffset: 80, velocityY: 0.15, maxTravel: 186, isPausedCoverMode: true), 186,
            "gentle upward velocity projects past midpoint and snaps to collapse")
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.snapTargetOffset(
                currentOffset: 110, velocityY: -0.15, maxTravel: 186, isPausedCoverMode: true), 0,
            "gentle downward velocity projects below midpoint and snaps to expand")
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.snapTargetOffset(
                currentOffset: 8, velocityY: 0, maxTravel: 186, isPausedCoverMode: true), 0,
            "within edge magnet snaps flush to 0")
        // Live UIKit nested sheet + system `.hard` top edge effect + status bar scrim geometry:
        // moving outerScrollView from 0 -> 186 -> 120 -> 40 -> 0 extends sheetView to y=0 under
        // the navigation bar while preserving 0.00pt relative sliding for every row on screen.
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 862))
        let slideView = UIView()
        let innerScroll = UIScrollView()
        innerScroll.contentSize = CGSize(width: 400, height: 2400)
        innerScroll.contentOffset = CGPoint(x: 0, y: 500)
        slideView.addSubview(innerScroll)
        innerScroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            innerScroll.leadingAnchor.constraint(equalTo: slideView.leadingAnchor),
            innerScroll.trailingAnchor.constraint(equalTo: slideView.trailingAnchor),
            innerScroll.topAnchor.constraint(equalTo: slideView.topAnchor),
            innerScroll.bottomAnchor.constraint(equalTo: slideView.bottomAnchor),
        ])
        let chrome = VideoDetailNestedSheetChrome()
        let driver = VideoDetailContentSheetDriver()
        let scrimView = VideoDetailPausedStatusBarScrimView(frame: CGRect(x: 0, y: 0, width: 400, height: 62))
        scrimView.layoutIfNeeded()
        scrimView.attach(to: driver)
        chrome.install(in: container, wrapping: slideView, innerScrollView: innerScroll)
        chrome.attach(to: driver)
        chrome.layoutDidChange(bounds: container.bounds)
        driver.updateConfiguration(config, targetOuterOffset: 0)
        container.layoutIfNeeded()
        // Touch above resting content origin (62 + 240 = 302) passes through to player.
        XCTAssertNil(chrome.outerScrollView.hitTest(CGPoint(x: 200, y: 240), with: nil))
        XCTAssertNotNil(chrome.outerScrollView.hitTest(CGPoint(x: 200, y: 320), with: nil))
        XCTAssertEqual(chrome.sheetView.layer.cornerRadius, 0)
        XCTAssertEqual(chrome.outerScrollView.subviews.count, 1)
        XCTAssertEqual(
            chrome.sheetView.subviews.count, 1, "sheetView keeps only slideView with no custom bar or grabber")
        XCTAssertTrue(
            innerScroll.topEdgeEffect.isHidden,
            "inner topEdgeEffect stays hidden so outerScrollView owns top .hard effect")
        XCTAssertTrue(
            chrome.outerScrollView.topEdgeEffect.isHidden, "outer topEdgeEffect stays hidden at resting offset 0")
        XCTAssertEqual(innerScroll.contentInset.top, 116, accuracy: 0.01)
        XCTAssertEqual(innerScroll.contentOffset.y + innerScroll.contentInset.top, 500, accuracy: 0.5)
        XCTAssertFalse(scrimView.statusBarBackgroundView.isHidden)
        XCTAssertEqual(scrimView.statusBarBackgroundView.alpha, 1, accuracy: 0.01)
        XCTAssertFalse(scrimView.isUserInteractionEnabled)
        // Track a fixed content point (layout y = 500) relative to visible content origin across collapse & pull-down.
        let topBarInset = config.pausedTopBarContentInset
        let baselineVisibleOrigin = chrome.sheetView.convert(CGPoint(x: 0, y: topBarInset), to: container).y
        let baselineRowScreenY = innerScroll.convert(CGPoint(x: 0, y: 500), to: container).y
        let baselineRelative = baselineRowScreenY - baselineVisibleOrigin
        XCTAssertEqual(baselineVisibleOrigin, 302, accuracy: 0.5)
        for testOffset: CGFloat in [186, 120, 40, 0] {
            driver.updateConfiguration(config, targetOuterOffset: testOffset)
            container.layoutIfNeeded()
            let expectedVisibleOrigin = 302 - testOffset
            let expectedSheetFrameTop = expectedVisibleOrigin - topBarInset
            XCTAssertEqual(
                chrome.sheetView.convert(CGPoint.zero, to: container).y, expectedSheetFrameTop, accuracy: 0.5)
            XCTAssertEqual(
                chrome.sheetView.convert(CGPoint(x: 0, y: topBarInset), to: container).y, expectedVisibleOrigin,
                accuracy: 0.5)
            if testOffset == 186 {
                XCTAssertEqual(chrome.sheetView.convert(CGPoint.zero, to: container).y, 0, accuracy: 0.5)
                XCTAssertFalse(
                    chrome.outerScrollView.topEdgeEffect.isHidden,
                    "collapsed paused sheet activates system topEdgeEffect on outerScrollView")
                XCTAssertEqual(chrome.outerScrollView.topEdgeEffect.style, .hard)
                XCTAssertEqual(
                    chrome.outerScrollView.backgroundColor, .clear,
                    "outerScrollView must stay transparent at full collapse so horizontal tab swipes never occlude the incoming page"
                )
                XCTAssertTrue(innerScroll.topEdgeEffect.isHidden)
                XCTAssertTrue(
                    scrimView.statusBarBackgroundView.isHidden, "scrim hides at full collapse so .hard owns status bar")
            } else if testOffset == 0 {
                XCTAssertTrue(chrome.outerScrollView.topEdgeEffect.isHidden)
                XCTAssertFalse(scrimView.statusBarBackgroundView.isHidden)
                XCTAssertEqual(
                    chrome.sheetView.frame.height, container.bounds.height, accuracy: 0.5,
                    "paused sheet keeps constant full viewport height at rest to avoid Frame-0 UITableView cell bursts")
            }
            let rowScreenY = innerScroll.convert(CGPoint(x: 0, y: 500), to: container).y
            XCTAssertEqual(
                rowScreenY - expectedVisibleOrigin, baselineRelative, accuracy: 0.5,
                "zero relative sliding between visible content origin and inner content across paused slide-out")
        }
        // Pulling downward directly from the navigation bar moves outerOffset 1:1 from 186 -> 106
        // while keeping active sheet height frozen (zero 120Hz subview resizing) and deferring inactive tab sync.
        let inactiveContainer = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 862))
        let inactiveSlide = UIView()
        let inactiveInnerScroll = UIScrollView()
        inactiveSlide.addSubview(inactiveInnerScroll)
        let inactiveChrome = VideoDetailNestedSheetChrome()
        inactiveChrome.install(in: inactiveContainer, wrapping: inactiveSlide, innerScrollView: inactiveInnerScroll)
        inactiveChrome.setActiveTab(false)
        inactiveChrome.attach(to: driver)
        inactiveChrome.layoutDidChange(bounds: inactiveContainer.bounds)
        driver.updateConfiguration(config, targetOuterOffset: 186)
        let collapsedSheetHeight = chrome.sheetView.frame.height
        let inactiveOffsetBeforeDrag = inactiveChrome.outerScrollView.contentOffset.y
        driver.beginHeaderDrag()
        driver.updateHeaderDrag(translationY: 80)
        XCTAssertEqual(driver.outerOffset, 106, accuracy: 0.5)
        XCTAssertEqual(
            chrome.sheetView.frame.height, collapsedSheetHeight, accuracy: 0.5,
            "sheetView height must stay frozen during active 120Hz drag so UITableView/ScrollView never re-layout per frame"
        )
        XCTAssertEqual(
            inactiveChrome.outerScrollView.contentOffset.y, inactiveOffsetBeforeDrag, accuracy: 0.5,
            "inactive hidden tab must defer layout sync during active 120Hz vertical drag")
        XCTAssertEqual(chrome.sheetView.convert(CGPoint(x: 0, y: topBarInset), to: container).y, 196, accuracy: 0.5)
        driver.flushPendingInactiveChromes()
        XCTAssertEqual(
            inactiveChrome.outerScrollView.contentOffset.y, 106, accuracy: 0.5,
            "flushing deferred inactive tabs reconciles outerOffset before tab switch or swipe")
        inactiveChrome.detach()
        // Switching back to playing mode clears pausedTopBarContentInset without jumping virtual scroll offset.
        let playingConfig = VideoDetailContentSheetConfiguration(
            restingTopY: 240, minimumTopY: 240, standardPlayerHeight: 240, topSafeArea: 62, isPausedCoverMode: false,
            isCompactStacked: true)
        driver.updateConfiguration(playingConfig, targetOuterOffset: 0)
        XCTAssertEqual(innerScroll.contentInset.top, 0, accuracy: 0.01)
        XCTAssertEqual(innerScroll.contentOffset.y, 500, accuracy: 0.5)
        XCTAssertTrue(chrome.outerScrollView.topEdgeEffect.isHidden)
        // Inactive tabs must hide their outer scroll view from accessibility so XCUITest / VoiceOver
        // always resolves the active tab's scroll container first.
        chrome.setActiveTab(false)
        XCTAssertTrue(chrome.outerScrollView.accessibilityElementsHidden)
        chrome.setActiveTab(true)
        XCTAssertFalse(chrome.outerScrollView.accessibilityElementsHidden)
    }
    @MainActor func testPausedStatusBarScrimResolvesPageColorSchemeAndAvoidsPrematureFadeOutBeforeFullCollapse() {
        let config = VideoDetailContentSheetConfiguration(
            restingTopY: 248, minimumTopY: 54, standardPlayerHeight: 248, topSafeArea: 62, isPausedCoverMode: true,
            isCompactStacked: true)
        let scrim = VideoDetailPausedStatusBarScrimView(frame: CGRect(x: 0, y: 0, width: 440, height: 62))
        // Simulate RootTabView `.preferredColorScheme(.dark)` forcing dark UIKit traits while page is Light Mode.
        scrim.overrideUserInterfaceStyle = .dark
        scrim.setPageColorScheme(.light)
        scrim.layoutIfNeeded()
        let expectedLightBg = UIColor(VideoDetailTheme.background).resolvedColor(
            with: UITraitCollection(userInterfaceStyle: .light))
        XCTAssertEqual(scrim.statusBarBackgroundView.backgroundColor, expectedLightBg)
        // At ratio 0.95 (before 0.98 root background switch), scrim stays alpha == 1 so `.black` never peeks through.
        scrim.applyPausedHeaderState(outerOffset: config.maxTravel * 0.95, configuration: config)
        XCTAssertFalse(scrim.statusBarBackgroundView.isHidden)
        XCTAssertEqual(scrim.statusBarBackgroundView.alpha, 1, accuracy: 0.001)
        XCTAssertGreaterThan(scrim.blackOverlayViewForTesting.alpha, 0)
        XCTAssertLessThan(scrim.blackOverlayViewForTesting.alpha, 0.15)
        // At ratio 0.98 (exact handoff point), black overlay finishes at 0 while scrim remains solid page background.
        scrim.applyPausedHeaderState(outerOffset: config.maxTravel * 0.98, configuration: config)
        XCTAssertFalse(scrim.statusBarBackgroundView.isHidden)
        XCTAssertEqual(scrim.statusBarBackgroundView.alpha, 1, accuracy: 0.001)
        XCTAssertEqual(scrim.blackOverlayViewForTesting.alpha, 0, accuracy: 0.001)
        // At ratio 1.00, scrim hides cleanly with zero color delta.
        scrim.applyPausedHeaderState(outerOffset: config.maxTravel, configuration: config)
        XCTAssertTrue(scrim.statusBarBackgroundView.isHidden)
        XCTAssertEqual(scrim.blackOverlayViewForTesting.alpha, 0, accuracy: 0.001)
        // Animated collapse step keeps scrim visible during property animation instead of snapping hidden at t = 0.
        scrim.applyPausedHeaderState(outerOffset: config.maxTravel * 0.5, configuration: config)
        scrim.animatePausedHeaderStep(outerOffset: config.maxTravel, configuration: config)
        XCTAssertFalse(scrim.statusBarBackgroundView.isHidden)
        XCTAssertEqual(scrim.blackOverlayViewForTesting.alpha, 0, accuracy: 0.001)
    }
    @MainActor func testPausedCollapsedMidHorizontalSwipeRevealsIncomingCommentsPageWithoutOcclusion() {
        let hostBounds = CGRect(x: 0, y: 0, width: 400, height: 862)
        let rootHost = UIView(frame: hostBounds)
        rootHost.backgroundColor = .black
        let commentsContainer = UIView(frame: hostBounds)
        commentsContainer.backgroundColor = .clear
        let commentsSlide = UIView()
        commentsSlide.backgroundColor = .systemBlue
        let commentsTable = UIScrollView()
        commentsTable.backgroundColor = .clear
        commentsSlide.addSubview(commentsTable)
        let detailContainer = UIView(frame: hostBounds)
        detailContainer.backgroundColor = .clear
        let detailSlide = UIView()
        detailSlide.backgroundColor = .systemRed
        let detailScroll = UIScrollView()
        detailScroll.backgroundColor = .clear
        detailSlide.addSubview(detailScroll)
        // Stack matching ZStack: comments at zIndex 0, active detail on top at zIndex 1.
        rootHost.addSubview(commentsContainer)
        rootHost.addSubview(detailContainer)
        let sheetDriver = VideoDetailContentSheetDriver()
        let commentsChrome = VideoDetailNestedSheetChrome()
        commentsChrome.install(in: commentsContainer, wrapping: commentsSlide, innerScrollView: commentsTable)
        commentsChrome.setActiveTab(false)
        commentsChrome.attach(to: sheetDriver)
        commentsChrome.layoutDidChange(bounds: hostBounds)
        let detailChrome = VideoDetailNestedSheetChrome()
        detailChrome.install(in: detailContainer, wrapping: detailSlide, innerScrollView: detailScroll)
        detailChrome.setActiveTab(true)
        detailChrome.attach(to: sheetDriver)
        detailChrome.layoutDidChange(bounds: hostBounds)
        defer {
            commentsChrome.detach()
            detailChrome.detach()
        }
        let swipeDriver = VideoDetailTabSwipeDriver()
        swipeDriver.registerCommentsViews(slideView: commentsSlide, tableView: commentsTable, isActive: false)
        swipeDriver.registerDetailViews(
            slideView: detailSlide, scrollView: detailScroll, hostingView: nil, isActive: true)
        let pausedConfig = VideoDetailContentSheetConfiguration(
            restingTopY: 240, minimumTopY: 54, standardPlayerHeight: 240, topSafeArea: 62, isPausedCoverMode: true,
            isCompactStacked: true)
        sheetDriver.updateConfiguration(pausedConfig, targetOuterOffset: 0)
        // Simulate active detail outer scroll reaching full paused collapse (186pt), deferring inactive comments sync.
        detailChrome.outerScrollView.contentOffset.y = pausedConfig.maxTravel
        sheetDriver.outerDidScroll(from: detailChrome, offset: pausedConfig.maxTravel)
        detailChrome.refreshTopEdgeEffectBinding(force: true)
        XCTAssertEqual(detailChrome.outerScrollView.backgroundColor, .clear)
        XCTAssertEqual(commentsChrome.outerScrollView.backgroundColor, .clear)
        // Flush inactive tab before interactive horizontal swipe, then drag halfway left (-200pt).
        sheetDriver.flushPendingInactiveChromes()
        XCTAssertEqual(commentsChrome.outerScrollView.contentOffset.y, pausedConfig.maxTravel, accuracy: 0.5)
        XCTAssertEqual(commentsTable.contentInset.top, pausedConfig.pausedTopBarContentInset, accuracy: 0.5)
        swipeDriver.beginInteractiveDrag(
            from: .detail, to: .comments, containerWidth: hostBounds.width, targetScrollOffset: 0)
        swipeDriver.updateInteractiveDrag(
            offset: -hostBounds.width / 2, from: .detail, containerWidth: hostBounds.width)
        rootHost.layoutIfNeeded()
        XCTAssertFalse(detailSlide.isHidden)
        XCTAssertFalse(commentsSlide.isHidden)
        XCTAssertFalse(commentsTable.isHidden)
        // Render the stacked hierarchy and verify both halves are genuinely visible (left=red detail, right=blue comments).
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: hostBounds.size, format: format).image { ctx in
            rootHost.layer.render(in: ctx.cgContext)
        }
        guard let cgImage = image.cgImage, let dataProvider = cgImage.dataProvider, let pixelData = dataProvider.data,
            let ptr = CFDataGetBytePtr(pixelData)
        else {
            XCTFail("Unable to inspect rendered pixels for mid-swipe check")
            return
        }
        let bytesPerRow = cgImage.bytesPerRow
        let bytesPerPixel = max(cgImage.bitsPerPixel / 8, 4)
        func sampleRGB(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
            let offset = y * bytesPerRow + x * bytesPerPixel
            // UIGraphicsImageRenderer CGImage on iOS uses BGRA or RGBA depending on byteOrder;
            // compare channel dominance cleanly using bitmapInfo.
            let isLittle32 = cgImage.bitmapInfo.contains(.byteOrder32Little)
            if isLittle32 { return (r: ptr[offset + 2], g: ptr[offset + 1], b: ptr[offset]) }
            return (r: ptr[offset], g: ptr[offset + 1], b: ptr[offset + 2])
        }
        let leftPixel = sampleRGB(x: 100, y: 400)
        let rightPixel = sampleRGB(x: 300, y: 400)
        XCTAssertGreaterThan(
            Int(leftPixel.r), Int(leftPixel.b) + 80,
            "left half during mid-swipe must show detail (red), got rgb=\(leftPixel)")
        XCTAssertGreaterThan(
            Int(rightPixel.b), Int(rightPixel.r) + 80,
            "right half during mid-swipe must show incoming comments (blue), not occluded black/opaque wall; got rgb=\(rightPixel)"
        )
    }
    @MainActor func testPlaybackNavigationBarTouchPassthroughHidesAndRestoresAccessibility() {
        let navController = UINavigationController(rootViewController: UIViewController())
        let bar = navController.navigationBar
        bar.isUserInteractionEnabled = true
        bar.accessibilityElementsHidden = false
        let passthrough = PlaybackNavigationBarTouchPassthrough()
        passthrough.begin(in: navController)
        XCTAssertFalse(bar.isUserInteractionEnabled)
        XCTAssertTrue(bar.accessibilityElementsHidden)
        // Simulate SwiftUI toolbarColorScheme resetting UINavigationBar attributes mid-scroll.
        bar.isUserInteractionEnabled = true
        bar.accessibilityElementsHidden = false
        passthrough.reapplyIfNeeded()
        XCTAssertFalse(bar.isUserInteractionEnabled)
        XCTAssertTrue(bar.accessibilityElementsHidden)
        passthrough.end()
        XCTAssertTrue(bar.isUserInteractionEnabled)
        XCTAssertFalse(bar.accessibilityElementsHidden)
    }
    @MainActor func testPlaybackNavigationBarTouchPassthroughPreventsOverlappingPoisoning() {
        let navController = UINavigationController(rootViewController: UIViewController())
        let bar = navController.navigationBar
        bar.isUserInteractionEnabled = true
        bar.accessibilityElementsHidden = false
        let firstOwner = PlaybackNavigationBarTouchPassthrough()
        let secondOwner = PlaybackNavigationBarTouchPassthrough()
        firstOwner.begin(in: navController)
        secondOwner.begin(in: navController)
        XCTAssertFalse(bar.isUserInteractionEnabled)
        XCTAssertTrue(bar.accessibilityElementsHidden)
        firstOwner.end()
        XCTAssertFalse(bar.isUserInteractionEnabled)
        XCTAssertTrue(bar.accessibilityElementsHidden)
        secondOwner.end()
        XCTAssertTrue(bar.isUserInteractionEnabled)
        XCTAssertFalse(bar.accessibilityElementsHidden)
    }
    @MainActor func testVerticalSheetScrollViewsYieldHorizontalPansImmediately() {
        XCTAssertFalse(
            VideoDetailContentSheetPolicy.shouldBeginVerticalPan(velocity: CGPoint(x: 240, y: 40), translation: .zero))
        XCTAssertFalse(
            VideoDetailContentSheetPolicy.shouldBeginVerticalPan(velocity: .zero, translation: CGPoint(x: -24, y: 6)))
        XCTAssertTrue(
            VideoDetailContentSheetPolicy.shouldBeginVerticalPan(
                velocity: CGPoint(x: 20, y: -250), translation: CGPoint(x: 2, y: -24)))
        XCTAssertTrue(VideoDetailContentSheetPolicy.shouldBeginVerticalPan(velocity: .zero, translation: .zero))
    }
    @MainActor func testPlaybackRotationCoordinatorCoalescesRequestsAndPublishesStablePhase() {
        let coordinator = PlaybackRotationCoordinator()
        coordinator.activate(isLandscape: false)
        coordinator.beginSystemTransition(toLandscape: true)
        XCTAssertEqual(coordinator.phase, .preparingLandscape)
        XCTAssertFalse(coordinator.requestGeometryUpdate(to: .landscapeLeft, in: nil))
        XCTAssertFalse(coordinator.requestGeometryUpdate(to: .landscapeRight, in: nil))
        XCTAssertFalse(coordinator.requestGeometryUpdate(to: .portrait, in: nil))
        XCTAssertEqual(coordinator.pendingTarget, .portrait)
        XCTAssertEqual(
            coordinator.finishSystemTransition(toLandscape: true, currentOrientation: .landscapeRight), .portrait)
        XCTAssertEqual(coordinator.phase, .landscape)
        XCTAssertFalse(coordinator.isSystemRotationTransitioning)
        XCTAssertTrue(coordinator.isLandscape)
        XCTAssertTrue(coordinator.layoutLandscape)
        XCTAssertTrue(coordinator.chromeLandscape)
    }
    @MainActor func testPlaybackRotationCoordinatorUsesTargetDirectionForLayoutDuringTransition() {
        let coordinator = PlaybackRotationCoordinator()
        coordinator.activate(isLandscape: true)
        coordinator.beginSystemTransition(toLandscape: false)
        XCTAssertTrue(coordinator.isLandscape)
        XCTAssertFalse(coordinator.layoutLandscape)
        XCTAssertTrue(coordinator.chromeLandscape)
        coordinator.finishSystemTransition(toLandscape: false, currentOrientation: .portrait)
        XCTAssertFalse(coordinator.isLandscape)
        XCTAssertFalse(coordinator.layoutLandscape)
        XCTAssertFalse(coordinator.chromeLandscape)
    }
    @MainActor func testSystemRotationNotifiesOuterToolbarWithoutFullscreenButton() async throws {
        let dependencies = AppDependencies()
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                #"{"bvid":"BVRotationToolbarProbe","title":"旋转工具栏测试","dimension":{"width":1920,"height":1080}}"#.utf8))
        let model = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        var visibilityChanges = [Bool]()
        let bridge = VideoDetailRotationBridgeViewController(
            initialVideo: video, viewModel: model, runtimeSettings: runtime, dependencies: dependencies,
            openVideoOwnerRoute: nil, selectedContentTab: .constant(.detail), onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onShowDanmakuSettings: {},
            onPresentPlayerMoreControls: { _, _ in }, onDismissPlayerMoreControls: {}, onReply: { _ in },
            onSystemChromeVisibilityChange: { visibilityChanges.append($0) }, onNavigateBack: {})
        // The callback simulates a compact phone rotation. Avoid inheriting the test
        // runner's Duo cover size, where the status bar is independently hidden.
        bridge.loadViewIfNeeded()
        bridge.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        defer {
            bridge.prepareForDismantle()
            model.stopPlaybackForNavigation()
        }
        let transition = ToolbarRotationTestCoordinator()
        bridge.viewWillTransition(to: CGSize(width: 844, height: 390), with: transition)
        XCTAssertEqual(visibilityChanges, [true], "System rotation must hide the outer toolbar")
        XCTAssertTrue(bridge.prefersStatusBarHidden)
        // Landscape direction changes must keep it hidden without republishing.
        bridge.viewWillTransition(to: CGSize(width: 844, height: 390), with: transition)
        XCTAssertEqual(visibilityChanges, [true])
        bridge.viewWillTransition(to: CGSize(width: 390, height: 844), with: transition)
        XCTAssertEqual(visibilityChanges, [true, false], "Returning to portrait must restore the toolbar")
        XCTAssertFalse(bridge.prefersStatusBarHidden)
        // A rapid reversal should hide it again before the first layout frame.
        bridge.viewWillTransition(to: CGSize(width: 844, height: 390), with: transition)
        XCTAssertEqual(visibilityChanges, [true, false, true])
        bridge.prepareForDismantle()
        // Dismantling defers published state changes to avoid mutating the SwiftUI view graph during teardown.
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        withExtendedLifetime(bridge) {}
        XCTAssertEqual(
            visibilityChanges, [true, false, true, false], "Exiting mid-rotation must release hidden chrome")
    }
    @MainActor func testDuoAndIPadPortraitToLandscapeRotationAutoEntersAndExitsInPlaceFullscreen() throws {
        let dependencies = AppDependencies()
        let libraryStore = dependencies.libraryStore
        let originalAutoFullscreen = libraryStore.videoDetailLandscapeRotationAutoFullscreenEnabled
        defer { libraryStore.setVideoDetailLandscapeRotationAutoFullscreenEnabled(originalAutoFullscreen) }
        libraryStore.setVideoDetailLandscapeRotationAutoFullscreenEnabled(true)
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(libraryStore)
        let video = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                #"{"bvid":"BVDuoAutoFullscreen","title":"Duo自动全屏测试","dimension":{"width":1920,"height":1080}}"#.utf8))
        let model = VideoDetailViewModel(
            seedVideo: video, api: dependencies.api, libraryStore: libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        var navigateBackCount = 0
        let bridge = VideoDetailRotationBridgeViewController(
            initialVideo: video, viewModel: model, runtimeSettings: runtime, dependencies: dependencies,
            openVideoOwnerRoute: nil, selectedContentTab: .constant(.detail), onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onShowDanmakuSettings: {},
            onPresentPlayerMoreControls: { _, _ in }, onDismissPlayerMoreControls: {}, onReply: { _ in },
            onSystemChromeVisibilityChange: { _ in }, onNavigateBack: { navigateBackCount += 1 })
        defer {
            bridge.prepareForDismantle()
            model.stopPlaybackForNavigation()
        }
        bridge.traitOverrides.userInterfaceIdiom = .pad
        bridge.traitOverrides.horizontalSizeClass = .regular
        bridge.traitOverrides.verticalSizeClass = .regular
        bridge.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 1366)
        bridge.loadViewIfNeeded()
        let transition = ToolbarRotationTestCoordinator()
        // Default enabled: portrait -> landscape enters in-place fullscreen.
        bridge.viewWillTransition(to: CGSize(width: 1366, height: 1024), with: transition)
        bridge.view.frame = CGRect(x: 0, y: 0, width: 1366, height: 1024)
        XCTAssertTrue(bridge.prefersStatusBarHidden)
        // First back tap exits in-place fullscreen to landscape split instead of popping the route.
        bridge.navigateBackFromVideoDetail()
        XCTAssertEqual(navigateBackCount, 0)
        // Second back tap pops the route from landscape split.
        bridge.navigateBackFromVideoDetail()
        XCTAssertEqual(navigateBackCount, 1)
        // Rotate back to portrait -> landscape again, then rotate back to portrait: must auto-exit fullscreen.
        bridge.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 1366)
        bridge.viewWillTransition(to: CGSize(width: 1366, height: 1024), with: transition)
        bridge.view.frame = CGRect(x: 0, y: 0, width: 1366, height: 1024)
        bridge.viewWillTransition(to: CGSize(width: 1024, height: 1366), with: transition)
        bridge.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 1366)
        XCTAssertFalse(bridge.prefersStatusBarHidden)
        bridge.navigateBackFromVideoDetail()
        XCTAssertEqual(navigateBackCount, 2)
        // With toggle disabled, portrait -> landscape stays in landscape split (first back tap pops).
        libraryStore.setVideoDetailLandscapeRotationAutoFullscreenEnabled(false)
        bridge.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 1366)
        bridge.viewWillTransition(to: CGSize(width: 1366, height: 1024), with: transition)
        bridge.view.frame = CGRect(x: 0, y: 0, width: 1366, height: 1024)
        bridge.navigateBackFromVideoDetail()
        XCTAssertEqual(navigateBackCount, 3)
    }
    @MainActor func testManualFullscreenDefersSystemChromeHidingUntilSystemTransitionBegins() throws {
        let dependencies = AppDependencies()
        let runtime = VideoDetailRuntimeSettingsStore()
        runtime.bind(dependencies.libraryStore)
        let landscapeVideo = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                #"{"bvid":"BVManualFullscreenTiming","title":"手动全屏时序测试","dimension":{"width":1920,"height":1080}}"#.utf8
            ))
        let landscapeModel = VideoDetailViewModel(
            seedVideo: landscapeVideo, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        var landscapeChromeChanges = [Bool]()
        let landscapeBridge = VideoDetailRotationBridgeViewController(
            initialVideo: landscapeVideo, viewModel: landscapeModel, runtimeSettings: runtime,
            dependencies: dependencies, openVideoOwnerRoute: nil, selectedContentTab: .constant(.detail),
            onShowNetworkDiagnostics: {}, onShowFavoriteFolders: {}, onShowCoinPicker: {},
            onOpenCommentComposer: { _ in }, onShowDanmakuSettings: {}, onPresentPlayerMoreControls: { _, _ in },
            onDismissPlayerMoreControls: {}, onReply: { _ in },
            onSystemChromeVisibilityChange: { landscapeChromeChanges.append($0) }, onNavigateBack: {})
        defer {
            landscapeBridge.prepareForDismantle()
            landscapeModel.stopPlaybackForNavigation()
        }
        landscapeBridge.traitOverrides.userInterfaceIdiom = .phone
        landscapeBridge.traitOverrides.horizontalSizeClass = .compact
        landscapeBridge.view.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        landscapeBridge.loadViewIfNeeded()
        landscapeBridge.requestVideoDetailFullscreen()
        XCTAssertTrue(
            landscapeChromeChanges.isEmpty,
            "Landscape manual fullscreen must wait for viewWillTransition before mutating safe area / toolbar visibility."
        )
        XCTAssertFalse(landscapeBridge.prefersStatusBarHidden)
        let transition = ToolbarRotationTestCoordinator()
        landscapeBridge.viewWillTransition(to: CGSize(width: 874, height: 402), with: transition)
        XCTAssertEqual(landscapeChromeChanges, [true])
        XCTAssertTrue(landscapeBridge.prefersStatusBarHidden)
        let portraitVideo = try JSONDecoder.bili.decode(
            VideoItem.self,
            from: Data(
                #"{"bvid":"BVPortraitManualFullscreen","title":"竖屏全屏测试","dimension":{"width":1080,"height":1920}}"#.utf8
            ))
        let portraitModel = VideoDetailViewModel(
            seedVideo: portraitVideo, api: dependencies.api, libraryStore: dependencies.libraryStore,
            sessionStore: dependencies.sessionStore, sponsorBlockService: dependencies.sponsorBlockService)
        var portraitChromeChanges = [Bool]()
        let portraitBridge = VideoDetailRotationBridgeViewController(
            initialVideo: portraitVideo, viewModel: portraitModel, runtimeSettings: runtime, dependencies: dependencies,
            openVideoOwnerRoute: nil, selectedContentTab: .constant(.detail), onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onShowDanmakuSettings: {},
            onPresentPlayerMoreControls: { _, _ in }, onDismissPlayerMoreControls: {}, onReply: { _ in },
            onSystemChromeVisibilityChange: { portraitChromeChanges.append($0) }, onNavigateBack: {})
        defer {
            portraitBridge.prepareForDismantle()
            portraitModel.stopPlaybackForNavigation()
        }
        portraitBridge.loadViewIfNeeded()
        portraitBridge.requestVideoDetailFullscreen()
        XCTAssertEqual(
            portraitChromeChanges, [true],
            "Portrait fake-fullscreen does not trigger system rotation and must hide chrome immediately.")
        XCTAssertTrue(portraitBridge.prefersStatusBarHidden)
    }
    @MainActor func testLandscapeFullscreenPreservesPortraitSafeAreaInsetsAcrossRotationExit() throws {
        let dependencies = AppDependencies()
        let model = try makeAspectRatioContainerModel(dependencies: dependencies, width: 1920, height: 1080)
        defer { model.viewModel.stopPlaybackForNavigation() }
        let coordinator = model.rotationCoordinator
        coordinator.activate(isLandscape: false)
        let portraitInsets = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        model.applySafeAreaInsetsIfAppropriate(portraitInsets, isPortraitContainer: true)
        XCTAssertEqual(model.rootSafeAreaInsets, portraitInsets)
        XCTAssertEqual(model.contentState.bottomInset, 34)
        // Entering landscape must not overwrite the portrait insets with fullscreen top=0.
        coordinator.beginSystemTransition(toLandscape: true)
        model.beginSystemRotation(toLandscape: true)
        let landscapeInsets = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
        model.applySafeAreaInsetsIfAppropriate(landscapeInsets, isPortraitContainer: false)
        _ = coordinator.finishSystemTransition(toLandscape: true, currentOrientation: .landscapeRight)
        model.finishSystemRotation()
        model.applySafeAreaInsetsIfAppropriate(landscapeInsets, isPortraitContainer: false)
        model.applySafeAreaInsetsIfAppropriate(landscapeInsets, isPortraitContainer: true)
        XCTAssertEqual(model.rootSafeAreaInsets, portraitInsets)
        XCTAssertEqual(model.contentState.bottomInset, 34)
        // Frame 0 of returning to portrait (.preparingPortrait) must keep portrait safeAreaTop.
        coordinator.beginSystemTransition(toLandscape: false)
        model.beginSystemRotation(toLandscape: false)
        let transitionPortraitLayout = model.layout(
            in: CGSize(width: 402, height: 874), safeAreaTop: model.rootSafeAreaInsets.top,
            rotationCoordinator: coordinator)
        XCTAssertEqual(transitionPortraitLayout.playerFrame.minY, 62)
        XCTAssertEqual(transitionPortraitLayout.contentFrame.minY, 62)
        // Transient top=0 while status bar is still animating back must not drop layout to y=0.
        model.applySafeAreaInsetsIfAppropriate(
            UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 0), isPortraitContainer: true)
        XCTAssertEqual(model.rootSafeAreaInsets.top, 62)
        _ = coordinator.finishSystemTransition(toLandscape: false, currentOrientation: .portrait)
        model.finishSystemRotation()
        XCTAssertEqual(model.rootSafeAreaInsets, portraitInsets)
        // Cold-start in landscape (no prior cached portrait insets) still accepts >0 portrait insets mid-exit.
        let coldLandscapeModel = try makeAspectRatioContainerModel(
            dependencies: dependencies, width: 1920, height: 1080)
        defer { coldLandscapeModel.viewModel.stopPlaybackForNavigation() }
        let coldCoordinator = coldLandscapeModel.rotationCoordinator
        coldCoordinator.activate(isLandscape: true)
        coldCoordinator.beginSystemTransition(toLandscape: false)
        coldLandscapeModel.beginSystemRotation(toLandscape: false)
        coldLandscapeModel.applySafeAreaInsetsIfAppropriate(
            UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0), isPortraitContainer: true)
        XCTAssertEqual(coldLandscapeModel.rootSafeAreaInsets.top, 59)
    }
    @MainActor func testPortraitFullscreenDoesNotRequestSystemRotation() {
        let coordinator = PlaybackRotationCoordinator()
        coordinator.activate(isLandscape: false)
        coordinator.setPortraitFullscreen(true)
        XCTAssertEqual(coordinator.phase, .portraitFullscreen)
        XCTAssertTrue(coordinator.isPortraitFullscreen)
        XCTAssertFalse(coordinator.isSystemRotationTransitioning)
        coordinator.setPortraitFullscreen(false)
        XCTAssertEqual(coordinator.phase, .embedded)
        XCTAssertFalse(coordinator.isPortraitFullscreen)
    }
    @MainActor func testPlaybackRotationCoordinatorRecoversToStableStateAfterInterruptedTransition() {
        let coordinator = PlaybackRotationCoordinator()
        coordinator.activate(isLandscape: false)
        coordinator.beginSystemTransition(toLandscape: true)
        coordinator.recover(isLandscape: false)
        XCTAssertEqual(coordinator.phase, .embedded)
        XCTAssertFalse(coordinator.isSystemRotationTransitioning)
        XCTAssertFalse(coordinator.isTransitioning)
        XCTAssertNil(coordinator.pendingTarget)
    }
    @MainActor func testPlaybackRotationCoordinatorDeactivationClearsFullscreenAndRestoresInactiveState() {
        let coordinator = PlaybackRotationCoordinator()
        coordinator.activate(isLandscape: false)
        coordinator.setPortraitFullscreen(true)
        coordinator.deactivate(in: nil)
        XCTAssertEqual(coordinator.phase, .embedded)
        XCTAssertFalse(coordinator.isPortraitFullscreen)
        XCTAssertFalse(coordinator.isViewActive)
        XCTAssertFalse(coordinator.isTransitioning)
    }
    func testRotationPolicyPreservesContentAndFreezesLayoutDuringTransition() {
        let policy = VideoDetailRotationPolicy()
        XCTAssertFalse(policy.hidesContentHost(duringTransitionToLandscape: true))
        XCTAssertFalse(policy.hidesContentHost(duringTransitionToLandscape: false))
        XCTAssertFalse(policy.publishesContentLayoutDuringSystemTransition)
        XCTAssertTrue(policy.hidesPlaybackControlsDuringSystemTransition)
        XCTAssertTrue(policy.usesPrewarmedFastRecovery(hasPrewarmedRotationChrome: true))
        XCTAssertFalse(policy.usesPrewarmedFastRecovery(hasPrewarmedRotationChrome: false))
        XCTAssertTrue(policy.restoresPortraitAfterResolvingPortraitVideo(isCurrentlyLandscape: true))
        XCTAssertFalse(policy.restoresPortraitAfterResolvingPortraitVideo(isCurrentlyLandscape: false))
    }
    func testRotationPolicyPreservesCurrentLandscapeOrUsesDeviceDirection() {
        let policy = VideoDetailRotationPolicy()
        XCTAssertEqual(
            policy.preferredLandscapeInterfaceOrientation(
                currentInterfaceOrientation: .landscapeLeft, deviceOrientation: .landscapeRight), .landscapeLeft)
        XCTAssertEqual(
            policy.preferredLandscapeInterfaceOrientation(
                currentInterfaceOrientation: .portrait, deviceOrientation: .landscapeLeft), .landscapeRight)
        XCTAssertEqual(
            policy.preferredLandscapeInterfaceOrientation(
                currentInterfaceOrientation: .portrait, deviceOrientation: .landscapeRight), .landscapeLeft)
    }
    func testRotationRecoveryWatchdogAllowsCoordinatorAndRecoveryFramesToFinish() {
        let policy = VideoDetailRotationRecoveryPolicy()
        XCTAssertEqual(policy.watchdogDelay(coordinatorDuration: 0), 1.25)
        XCTAssertEqual(policy.watchdogDelay(coordinatorDuration: 0.4), 1.25)
        XCTAssertEqual(policy.watchdogDelay(coordinatorDuration: 1), 1.75)
    }
    func testRotationRecoveryUsesInterfaceOrientationBeforeBoundsFallback() {
        let policy = VideoDetailRotationRecoveryPolicy()
        XCTAssertTrue(
            policy.resolvesLandscape(
                interfaceOrientation: .landscapeLeft, fallbackBounds: CGSize(width: 390, height: 844)))
        XCTAssertFalse(
            policy.resolvesLandscape(interfaceOrientation: .portrait, fallbackBounds: CGSize(width: 844, height: 390)))
        XCTAssertTrue(
            policy.resolvesLandscape(interfaceOrientation: .unknown, fallbackBounds: CGSize(width: 844, height: 390)))
    }
    func testFullscreenStatusControlsOnlyAppearOutsidePortraitFullscreen() {
        XCTAssertTrue(
            VideoDetailSurfaceChromePolicy.showsFullscreenStatusControls(
                usesFullscreenChrome: true, isPortraitFullscreen: false))
        XCTAssertFalse(
            VideoDetailSurfaceChromePolicy.showsFullscreenStatusControls(
                usesFullscreenChrome: true, isPortraitFullscreen: true))
        XCTAssertFalse(
            VideoDetailSurfaceChromePolicy.showsFullscreenStatusControls(
                usesFullscreenChrome: false, isPortraitFullscreen: false))
    }
    func testRotationRequestCoalescerKeepsOnlyLatestTargetDuringTransition() {
        var coalescer = VideoDetailRotationRequestCoalescer()
        coalescer.beginTransition()
        XCTAssertNil(coalescer.submit(.landscapeLeft))
        XCTAssertNil(coalescer.submit(.landscapeRight))
        XCTAssertNil(coalescer.submit(.portrait))
        XCTAssertEqual(coalescer.pendingTarget, .portrait)
        XCTAssertEqual(coalescer.completeTransition(currentOrientation: .landscapeLeft), .portrait)
        XCTAssertFalse(coalescer.isTransitioning)
        XCTAssertNil(coalescer.pendingTarget)
    }
    func testRotationRequestCoalescerDropsSatisfiedTarget() {
        var coalescer = VideoDetailRotationRequestCoalescer()
        coalescer.beginTransition()
        XCTAssertNil(coalescer.submit(.landscapeRight))
        XCTAssertNil(coalescer.completeTransition(currentOrientation: .landscapeRight))
        XCTAssertFalse(coalescer.isTransitioning)
        XCTAssertNil(coalescer.pendingTarget)
    }
    func testRotationRequestCoalescerResetClearsTransitionAndPendingTarget() {
        var coalescer = VideoDetailRotationRequestCoalescer()
        coalescer.beginTransition()
        XCTAssertNil(coalescer.submit(.portrait))
        coalescer.reset()
        XCTAssertFalse(coalescer.isTransitioning)
        XCTAssertNil(coalescer.pendingTarget)
        XCTAssertEqual(coalescer.submit(.landscapeLeft), .landscapeLeft)
    }
    @MainActor func testPageLifecycleActionsDeliverPageAndSceneEvents() {
        var events = [String]()
        let actions = PlaybackDetailPageLifecycleActions(
            onAppear: { events.append("appear") }, onScenePhaseChanged: { phase in events.append("scene=\(phase)") },
            onDisappear: { events.append("disappear") })
        actions.handleAppear()
        actions.handleScenePhaseChanged(.background)
        actions.handleScenePhaseChanged(.active)
        actions.handleDisappear()
        XCTAssertEqual(events, ["appear", "scene=background", "scene=active", "disappear"])
    }
    @MainActor func testPGCPerformanceContextKeepsSeasonIdentityAcrossEpisodeSwitches() {
        let firstEpisode = makeVideo(bvid: "BV-first", seasonID: 46089, episodeID: 1)
        let secondEpisode = makeVideo(bvid: "BV-second", seasonID: 46089, episodeID: 2)
        let firstContext = PlaybackDetailPerformanceContext.video(firstEpisode)
        let secondContext = PlaybackDetailPerformanceContext.video(secondEpisode)
        XCTAssertEqual(firstContext.kind, .pgc)
        XCTAssertEqual(firstContext.pageID, "season-46089")
        XCTAssertEqual(firstContext.key, secondContext.key)
        XCTAssertNotEqual(firstContext.mediaID, secondContext.mediaID)
    }
    @MainActor func testFullscreenGeometryFallsBackToSafeAreaExpansion() {
        let geometry = PlaybackDetailFullscreenGeometry.resolve(
            containerSize: CGSize(width: 375, height: 734),
            safeAreaInsets: EdgeInsets(top: 47, leading: 0, bottom: 34, trailing: 0), localFrame: .zero, window: nil,
            resolveSize: { _, _ in
                XCTFail("Fallback geometry must not resolve a window size")
                return .zero
            })
        XCTAssertEqual(geometry.size, CGSize(width: 375, height: 815))
        XCTAssertEqual(geometry.offset, CGSize(width: 0, height: -47))
    }
    @MainActor func testFullscreenGeometryUsesWindowCoordinateSpaceWhenAvailable() throws {
        let controller = UIViewController()
        let window = try makeWindow(frame: CGRect(x: 40, y: 30, width: 390, height: 844))
        window.rootViewController = controller
        window.layoutIfNeeded()
        let localFrame = CGRect(x: 84, y: 126, width: 300, height: 600)
        let frameInWindow = controller.view.convert(localFrame, from: nil)
        let expectedSize = CGSize(width: 844, height: 390)
        let geometry = PlaybackDetailFullscreenGeometry.resolve(
            containerSize: CGSize(width: 300, height: 600),
            safeAreaInsets: EdgeInsets(top: 10, leading: 5, bottom: 20, trailing: 5), localFrame: localFrame,
            window: window,
            resolveSize: { _, rootView in
                XCTAssertTrue(rootView === controller.view)
                return expectedSize
            })
        XCTAssertEqual(geometry.size, expectedSize)
        XCTAssertEqual(geometry.offset, CGSize(width: -frameInWindow.minX, height: -frameInWindow.minY))
    }
    @MainActor func testLoadedPageRemovesInitialContentAfterLoadedContentAppears() async throws {
        let model = PlaybackDetailLoadedValueModel()
        let recorder = PlaybackDetailLifecycleRecorder()
        let controller = UIHostingController(
            rootView: PlaybackDetailLoadedStateHarness(model: model, recorder: recorder))
        let window = try makeWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await waitUntil { recorder.events.contains("initial appeared") }
        model.value = 1
        try await waitUntil {
            recorder.events.contains("loaded appeared") && recorder.events.contains("initial disappeared")
        }
        let loadedIndex = try XCTUnwrap(recorder.events.firstIndex(of: "loaded appeared"))
        let initialDisappearIndex = try XCTUnwrap(recorder.events.firstIndex(of: "initial disappeared"))
        XCTAssertLessThan(loadedIndex, initialDisappearIndex)
    }
    @MainActor func testPerformanceMonitorDeduplicatesMilestonesButKeepsRotationEvents() {
        let monitor = PlaybackDetailPerformanceMonitor.shared
        let context = PlaybackDetailPerformanceContext.live(roomID: 6, title: "直播测试")
        monitor.resetForTesting()
        defer { monitor.resetForTesting() }
        monitor.begin(context)
        monitor.mark(.loadedContentAppeared, context: context)
        monitor.mark(.loadedContentAppeared, context: context)
        monitor.mark(.fullscreenTransitionStarted, context: context, detail: "to=landscape")
        monitor.mark(.fullscreenTransitionStarted, context: context, detail: "to=portrait")
        let updatedContext = PlaybackDetailPerformanceContext.live(roomID: 6, title: "已加载直播标题")
        monitor.mark(.playerAttached, context: updatedContext)
        let snapshot = monitor.snapshot(for: context)
        XCTAssertEqual(snapshot?.events.filter { $0.milestone == .loadedContentAppeared }.count, 1)
        XCTAssertEqual(snapshot?.events.filter { $0.milestone == .fullscreenTransitionStarted }.count, 2)
        monitor.end(context)
        XCTAssertEqual(monitor.recentSnapshots().first?.events.last?.milestone, .pageDisappeared)
        XCTAssertEqual(monitor.recentSnapshots().first?.context.title, "已加载直播标题")
    }
    private enum LayoutWaitError: Error { case timedOut }
    @MainActor private func waitUntil(
        _ stage: String = "shared layout", timeout: Duration = .seconds(10), file: StaticString = #filePath,
        line: UInt = #line, condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition() {
            guard clock.now < deadline else {
                XCTFail("Timed out waiting for shared playback detail state: \(stage)", file: file, line: line)
                throw LayoutWaitError.timedOut
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    @MainActor private func makeWindow(frame: CGRect) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = frame
        return window
    }
    @MainActor func testVerticalVideoPlayingAndPausedNestedSheetZeroOverlapAndInnerScrollPinning() throws {
        let dependencies = AppDependencies()
        let previousPortraitDefault = dependencies.libraryStore.videoDetailPortraitDefaultStandardAspectEnabled
        dependencies.libraryStore.setVideoDetailPortraitDefaultStandardAspectEnabled(false)
        defer {
            dependencies.libraryStore.setVideoDetailPortraitDefaultStandardAspectEnabled(previousPortraitDefault)
        }
        let model = try makeAspectRatioContainerModel(dependencies: dependencies, width: 1080, height: 1920)
        let size = CGSize(width: 440, height: 956)
        let safeAreaTop: CGFloat = 62
        let coordinator = model.rotationCoordinator
        model.rootSafeAreaInsets = UIEdgeInsets(top: safeAreaTop, left: 0, bottom: 34, right: 0)
        model.updatePlaybackActivityForTesting(true)
        let expectedExpanded = VideoDetailShellLayout.expandedPlayerHeight(bounds: size, videoAspectRatio: 9.0 / 16.0)
        let expectedStandard = VideoDetailShellLayout.standardPlayerHeight(forWidth: size.width)
        let expectedMaxTravel = expectedExpanded - expectedStandard
        // 1. Initial resting layout: playerFrame.height == sheetDriver.restingTopY == 621.4 (0pt overlap, never 581.1).
        let initialLayout = model.layout(in: size, safeAreaTop: safeAreaTop, rotationCoordinator: coordinator)
        model.synchronize(layout: initialLayout)
        let playingConfig = model.contentState.sheetDriver.configuration
        XCTAssertTrue(playingConfig.isCompactStacked)
        XCTAssertFalse(playingConfig.isPausedCoverMode)
        XCTAssertEqual(initialLayout.playerFrame.height, expectedExpanded, accuracy: 0.01)
        XCTAssertEqual(playingConfig.restingTopY, expectedExpanded, accuracy: 0.01)
        XCTAssertEqual(model.contentState.sheetDriver.sheetTopY, initialLayout.playerFrame.height, accuracy: 0.01)
        XCTAssertEqual(playingConfig.minimumTopY, expectedStandard, accuracy: 0.01)
        XCTAssertEqual(playingConfig.maxTravel, expectedMaxTravel, accuracy: 0.01)
        // 2. Dragging outer sheet up collapses playing vertical player 1:1 with zero overlap.
        for outerOffset in [CGFloat(120), CGFloat(240), expectedMaxTravel] {
            model.contentState.sheetDriver.updateConfiguration(playingConfig, targetOuterOffset: outerOffset)
            let layout = model.layout(in: size, safeAreaTop: safeAreaTop, rotationCoordinator: coordinator)
            model.synchronize(layout: layout)
            XCTAssertEqual(
                layout.playerFrame.height, model.contentState.sheetDriver.sheetTopY, accuracy: 0.5,
                "outerOffset=\(outerOffset) must keep player bottom flush with sheet top")
        }
        XCTAssertEqual(
            model.layout(in: size, safeAreaTop: safeAreaTop, rotationCoordinator: coordinator).playerFrame.height,
            expectedStandard, accuracy: 0.5)
        // 3. After collapsing to 16:9, inner scroll (0 -> 200) must keep player pinned at 16:9 instead of re-expanding.
        model.recordContentScrollOffset(tab: .detail, offset: 200, selectedTab: .detail, bounds: size)
        let afterInnerScrollLayout = model.layout(in: size, safeAreaTop: safeAreaTop, rotationCoordinator: coordinator)
        XCTAssertEqual(afterInnerScrollLayout.playerFrame.height, expectedStandard, accuracy: 0.5)
        XCTAssertEqual(model.contentState.sheetDriver.sheetTopY, expectedStandard, accuracy: 0.5)
        // 4. Switching to Comments while collapsed preserves Comments' independent offset 0 (no 373pt jump).
        XCTAssertEqual(model.prepareInteractiveSwipeTargetOffset(to: .comments) ?? -1, 0, accuracy: 0.5)
        model.handleSelectedTabChange(.comments, bounds: size, rotationCoordinator: coordinator)
        XCTAssertNil(
            model.contentState.scrollAdjustment, "nested-sheet tab switch must not emit collapse-distance jump")
        // 5. Pausing while collapsed keeps restingTopY at 16:9 (248pt) and collapses cleanly to 44pt bar.
        model.updatePlaybackActivityForTesting(false)
        let pausedFromCollapsedConfig = model.contentState.sheetDriver.configuration
        XCTAssertTrue(pausedFromCollapsedConfig.isPausedCoverMode)
        XCTAssertEqual(pausedFromCollapsedConfig.restingTopY, expectedStandard, accuracy: 0.5)
        XCTAssertEqual(
            pausedFromCollapsedConfig.minimumTopY, VideoDetailShellLayout.pausedCollapsedBarHeight, accuracy: 0.5)
        // 6. Resuming after exiting fullscreen restores resting vertical height with zero gap.
        model.updatePlaybackActivityForTesting(true)
        model.prepareForInPlaceFullscreenPortraitExit()
        let restoredLayout = model.layout(in: size, safeAreaTop: safeAreaTop, rotationCoordinator: coordinator)
        model.synchronize(layout: restoredLayout)
        XCTAssertEqual(restoredLayout.playerFrame.height, expectedExpanded, accuracy: 0.5)
        XCTAssertEqual(model.contentState.sheetDriver.sheetTopY, expectedExpanded, accuracy: 0.5)
        // 7. Pausing at full vertical height keeps restingTopY == 621.4 and fades 44pt bar only below 16:9.
        model.updatePlaybackActivityForTesting(false)
        let pausedFullConfig = model.contentState.sheetDriver.configuration
        XCTAssertEqual(pausedFullConfig.restingTopY, expectedExpanded, accuracy: 0.5)
        XCTAssertEqual(pausedFullConfig.collapsedHeaderRatio(forOuterOffset: 0), 0, accuracy: 0.001)
        XCTAssertEqual(pausedFullConfig.collapsedHeaderRatio(forOuterOffset: expectedMaxTravel), 0, accuracy: 0.001)
        XCTAssertEqual(
            pausedFullConfig.collapsedHeaderRatio(forOuterOffset: pausedFullConfig.maxTravel), 1, accuracy: 0.001)
    }
    @MainActor func testVerticalVideoContainerMaintainsZeroOverlapThroughActualScrollHost() async throws {
        let dependencies = AppDependencies()
        let previousPortraitDefault = dependencies.libraryStore.videoDetailPortraitDefaultStandardAspectEnabled
        dependencies.libraryStore.setVideoDetailPortraitDefaultStandardAspectEnabled(false)
        defer {
            dependencies.libraryStore.setVideoDetailPortraitDefaultStandardAspectEnabled(previousPortraitDefault)
        }
        let model = try makeAspectRatioContainerModel(dependencies: dependencies, width: 1080, height: 1920)
        model.rootSafeAreaInsets = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        let root = VideoDetailSwiftUIContainer(
            viewModel: model.viewModel, model: model, runtimeSettings: model.runtimeSettings,
            rotationCoordinator: model.rotationCoordinator, selectedContentTab: .constant(.detail),
            sheetRoute: .constant(nil), splitColumnOverlay: VideoDetailSplitColumnOverlayController(),
            submitReply: { _, _, _ in }, dependencies: dependencies, onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onReply: { _ in },
            openVideoOwnerRoute: nil, onShowMoreControls: { _ in }, onDismissMoreControls: {}, onRequestFullscreen: {},
            onExitFullscreen: {}, onToggleDanmaku: {}, onShowDanmakuSettings: {}, onNavigateBack: {})
        let controller = UIHostingController(
            rootView: root.environmentObject(dependencies).environmentObject(dependencies.libraryStore).environment(dependencies.libraryStore)
                .environmentObject(dependencies.sessionStore))
        controller.safeAreaRegions = []
        let window = try makeWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 956))
        let previousWindow = window.windowScene?.windows.first { $0.isKeyWindow }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        let expectedExpanded = VideoDetailShellLayout.expandedPlayerHeight(
            bounds: CGSize(width: 440, height: 956), videoAspectRatio: 9.0 / 16.0)
        let expectedStandard = VideoDetailShellLayout.standardPlayerHeight(forWidth: 440)
        try await waitUntil("vertical initial layout") {
            model.playerFrame.width > 0 && abs(model.playerFrame.height - expectedExpanded) < 0.5
                && abs(model.contentState.sheetDriver.sheetTopY - expectedExpanded) < 0.5
        }
        model.updatePlaybackActivityForTesting(true)
        controller.view.layoutIfNeeded()
        XCTAssertEqual(model.playerFrame.height, expectedExpanded, accuracy: 0.5)
        XCTAssertEqual(model.contentState.sheetDriver.sheetTopY, model.playerFrame.height, accuracy: 0.5)
        let outerScrollView = try XCTUnwrap(
            detailScrollViews(in: controller.view).first { $0 is VideoDetailSheetOuterScrollView }
                as? VideoDetailSheetOuterScrollView)
        let sheetView = try XCTUnwrap(outerScrollView.sheetView)
        let sheetTopInWindow = sheetView.convert(CGPoint.zero, to: window).y
        XCTAssertEqual(
            sheetTopInWindow, model.playerFrame.maxY, accuracy: 0.5,
            "resting vertical video sheet top in window must align flush with playerFrame.maxY (0pt overlap)")
        let travel = expectedExpanded - expectedStandard
        outerScrollView.delegate?.scrollViewWillBeginDragging?(outerScrollView)
        outerScrollView.setContentOffset(CGPoint(x: 0, y: travel), animated: false)
        outerScrollView.delegate?.scrollViewDidEndDragging?(outerScrollView, willDecelerate: false)
        try await waitUntil("vertical collapse to 16:9") { abs(model.playerFrame.height - expectedStandard) < 0.5 }
        XCTAssertEqual(model.contentState.sheetDriver.sheetTopY, expectedStandard, accuracy: 0.5)
        let collapsedSheetTopInWindow = sheetView.convert(CGPoint.zero, to: window).y
        XCTAssertEqual(collapsedSheetTopInWindow, model.playerFrame.maxY, accuracy: 0.5)
        // Scrolling inner detail list while collapsed must keep player pinned at 16:9.
        model.recordContentScrollOffset(
            tab: .detail, offset: 180, selectedTab: .detail, bounds: CGSize(width: 440, height: 956))
        controller.view.layoutIfNeeded()
        XCTAssertEqual(model.playerFrame.height, expectedStandard, accuracy: 0.5)
        XCTAssertEqual(model.contentState.sheetDriver.sheetTopY, expectedStandard, accuracy: 0.5)
    }
    @MainActor func testPausingInLandscapeFullscreenAndReturningToPortraitPreservesStandardInlinePlayerHeight() throws {
        let dependencies = AppDependencies()
        let model = try makeAspectRatioContainerModel(dependencies: dependencies, width: 1920, height: 1080)
        defer { model.viewModel.stopPlaybackForNavigation() }
        let coordinator = model.rotationCoordinator
        coordinator.activate(isLandscape: false)

        let portraitSize = CGSize(width: 430, height: 932)
        let expectedInlineHeight = VideoDetailShellLayout.standardPlayerHeight(forWidth: portraitSize.width)
        model.updatePlaybackActivityForTesting(true)
        let initialLayout = model.layout(
            in: portraitSize, safeAreaTop: 62, safeAreaBottom: 34, horizontalSizeClass: .compact,
            rotationCoordinator: coordinator)
        model.synchronize(layout: initialLayout)
        XCTAssertEqual(initialLayout.playerFrame.height, expectedInlineHeight, accuracy: 0.5)

        // Enter landscape fullscreen and pause playback there.
        model.setFullscreenStageActive(true)
        coordinator.reconcileStableState(isLandscape: true)
        let landscapeSize = CGSize(width: 932, height: 430)
        let landscapeLayout = model.layout(
            in: landscapeSize, safeAreaTop: 0, safeAreaBottom: 21, horizontalSizeClass: .compact,
            rotationCoordinator: coordinator)
        model.synchronize(layout: landscapeLayout)
        XCTAssertEqual(landscapeLayout.playerFrame.height, 430, accuracy: 0.5)

        model.updatePlaybackActivityForTesting(false)

        // Return to portrait while still paused: content must align flush with portrait inline player height (~242pt),
        // not retain the 430pt landscape height.
        model.prepareForInPlaceFullscreenPortraitExit()
        coordinator.reconcileStableState(isLandscape: false)
        model.setFullscreenStageActive(false)
        let portraitPausedLayout = model.layout(
            in: portraitSize, safeAreaTop: 62, safeAreaBottom: 34, horizontalSizeClass: .compact,
            rotationCoordinator: coordinator)
        model.synchronize(layout: portraitPausedLayout)
        XCTAssertEqual(portraitPausedLayout.playerFrame.height, expectedInlineHeight, accuracy: 0.5)
        XCTAssertEqual(model.contentState.sheetDriver.configuration.restingTopY, expectedInlineHeight, accuracy: 0.5)
        XCTAssertEqual(model.contentVisibleTopY(for: portraitPausedLayout), expectedInlineHeight, accuracy: 0.5)
    }
    @MainActor func testPortraitDefaultStandardAspectStartsAtTop16x9PullsDownToExpandAndPullsUpBackTo16x9() async throws {
        let dependencies = AppDependencies()
        let previousPortraitDefault = dependencies.libraryStore.videoDetailPortraitDefaultStandardAspectEnabled
        dependencies.libraryStore.setVideoDetailPortraitDefaultStandardAspectEnabled(true)
        defer {
            dependencies.libraryStore.setVideoDetailPortraitDefaultStandardAspectEnabled(previousPortraitDefault)
        }
        let model = try makeAspectRatioContainerModel(dependencies: dependencies, width: 1080, height: 1920)
        defer { model.viewModel.stopPlaybackForNavigation() }
        model.rootSafeAreaInsets = UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)
        let root = VideoDetailSwiftUIContainer(
            viewModel: model.viewModel, model: model, runtimeSettings: model.runtimeSettings,
            rotationCoordinator: model.rotationCoordinator, selectedContentTab: .constant(.detail),
            sheetRoute: .constant(nil), splitColumnOverlay: VideoDetailSplitColumnOverlayController(),
            submitReply: { _, _, _ in }, dependencies: dependencies, onShowNetworkDiagnostics: {},
            onShowFavoriteFolders: {}, onShowCoinPicker: {}, onOpenCommentComposer: { _ in }, onReply: { _ in },
            openVideoOwnerRoute: nil, onShowMoreControls: { _ in }, onDismissMoreControls: {}, onRequestFullscreen: {},
            onExitFullscreen: {}, onToggleDanmaku: {}, onShowDanmakuSettings: {}, onNavigateBack: {})
        let controller = UIHostingController(
            rootView: root.environmentObject(dependencies).environmentObject(dependencies.libraryStore).environment(dependencies.libraryStore)
                .environmentObject(dependencies.sessionStore))
        controller.safeAreaRegions = []
        let window = try makeWindow(frame: CGRect(x: 0, y: 0, width: 440, height: 956))
        let previousWindow = window.windowScene?.windows.first { $0.isKeyWindow }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        let expectedExpanded = VideoDetailShellLayout.expandedPlayerHeight(
            bounds: CGSize(width: 440, height: 956), videoAspectRatio: 9.0 / 16.0)
        let expectedStandard = VideoDetailShellLayout.standardPlayerHeight(forWidth: 440)
        let expectedTravel = expectedExpanded - expectedStandard

        // Initial paused frame must already sit at top 16:9 with zero tall-portrait flash.
        try await waitUntil("portrait default 16:9 initial layout") {
            model.playerFrame.width > 0 && abs(model.playerFrame.height - expectedStandard) < 0.5
                && abs(model.contentState.sheetDriver.sheetTopY - expectedStandard) < 0.5
                && model.videoSheetContext.belowVideoDetentHeight != nil
        }
        XCTAssertEqual(model.videoSheetContext.belowVideoDetentHeight, 620)
        XCTAssertNil(model.videoSheetContext.portraitVideoSheetMaxFraction)

        // Starting playback must keep the video at top 16:9 (outerOffset == maxTravel), ready for pull-down expansion.
        model.updatePlaybackActivityForTesting(true)
        controller.view.layoutIfNeeded()
        try await waitUntil("portrait default 16:9 active playback") {
            abs(model.playerFrame.height - expectedStandard) < 0.5
                && abs(model.contentState.sheetDriver.outerOffset - expectedTravel) < 0.5
        }
        let outerScrollView = try XCTUnwrap(
            detailScrollViews(in: controller.view).first { $0 is VideoDetailSheetOuterScrollView }
                as? VideoDetailSheetOuterScrollView)
        let sheetView = try XCTUnwrap(outerScrollView.sheetView)
        XCTAssertEqual(outerScrollView.contentOffset.y, expectedTravel, accuracy: 0.5)
        XCTAssertEqual(sheetView.convert(CGPoint.zero, to: window).y, model.playerFrame.maxY, accuracy: 0.5)
        XCTAssertEqual(model.videoSheetContext.belowVideoDetentHeight, 620)

        // Pull down at top (outerOffset: maxTravel -> 0) expands video window to full portrait height.
        outerScrollView.delegate?.scrollViewWillBeginDragging?(outerScrollView)
        outerScrollView.setContentOffset(.zero, animated: false)
        outerScrollView.delegate?.scrollViewDidEndDragging?(outerScrollView, willDecelerate: false)
        try await waitUntil("portrait pull-down expansion") {
            abs(model.playerFrame.height - expectedExpanded) < 0.5
                && model.videoSheetContext.belowVideoDetentHeight == nil
        }
        XCTAssertEqual(sheetView.convert(CGPoint.zero, to: window).y, model.playerFrame.maxY, accuracy: 0.5)
        XCTAssertEqual(model.videoSheetContext.portraitVideoSheetMaxFraction, 0.65)

        // Pause & resume while expanded must preserve expanded height.
        model.updatePlaybackActivityForTesting(false)
        model.updatePlaybackActivityForTesting(true)
        controller.view.layoutIfNeeded()
        XCTAssertEqual(model.playerFrame.height, expectedExpanded, accuracy: 0.5)

        // Pull up (outerOffset: 0 -> maxTravel) collapses back to minimum top 16:9 area and restores flush sheet height.
        outerScrollView.delegate?.scrollViewWillBeginDragging?(outerScrollView)
        outerScrollView.setContentOffset(CGPoint(x: 0, y: expectedTravel), animated: false)
        outerScrollView.delegate?.scrollViewDidEndDragging?(outerScrollView, willDecelerate: false)
        try await waitUntil("portrait pull-up collapse back to 16:9") {
            abs(model.playerFrame.height - expectedStandard) < 0.5
                && model.videoSheetContext.belowVideoDetentHeight == 620
        }
        XCTAssertEqual(sheetView.convert(CGPoint.zero, to: window).y, model.playerFrame.maxY, accuracy: 0.5)
        XCTAssertNil(model.videoSheetContext.portraitVideoSheetMaxFraction)
    }
    @MainActor func testPausedNestedSheetSimultaneousPanAndSeamlessUpDownRelay() {
        final class SimulatedDragScrollView: UIScrollView {
            var simulatedDragging = false
            override var isDragging: Bool { simulatedDragging || super.isDragging }
            override var isTracking: Bool { simulatedDragging || super.isTracking }
        }
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 862))
        let slideView = UIView()
        let innerScroll = SimulatedDragScrollView()
        innerScroll.contentSize = CGSize(width: 400, height: 2400)
        slideView.addSubview(innerScroll)
        innerScroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            innerScroll.leadingAnchor.constraint(equalTo: slideView.leadingAnchor),
            innerScroll.trailingAnchor.constraint(equalTo: slideView.trailingAnchor),
            innerScroll.topAnchor.constraint(equalTo: slideView.topAnchor),
            innerScroll.bottomAnchor.constraint(equalTo: slideView.bottomAnchor),
        ])
        let chrome = VideoDetailNestedSheetChrome()
        let driver = VideoDetailContentSheetDriver()
        chrome.install(in: container, wrapping: slideView, innerScrollView: innerScroll)
        chrome.attach(to: driver)
        chrome.layoutDidChange(bounds: container.bounds)
        defer { chrome.detach() }

        let pausedConfig = VideoDetailContentSheetConfiguration(
            restingTopY: 240, minimumTopY: 54, standardPlayerHeight: 240, topSafeArea: 62, isPausedCoverMode: true,
            isCompactStacked: true)
        driver.updateConfiguration(pausedConfig, targetOuterOffset: 0)
        container.layoutIfNeeded()

        let unrelatedPan = UIPanGestureRecognizer()
        XCTAssertEqual(chrome.outerScrollView.allowsSimultaneousNestedScroll?(), true)
        XCTAssertTrue(
            chrome.outerScrollView.gestureRecognizer(
                chrome.outerScrollView.panGestureRecognizer,
                shouldRecognizeSimultaneouslyWith: innerScroll.panGestureRecognizer),
            "paused cover mode must allow simultaneous vertical pan with the active inner scroll view for seamless relay"
        )
        XCTAssertFalse(
            chrome.outerScrollView.gestureRecognizer(
                chrome.outerScrollView.panGestureRecognizer, shouldRecognizeSimultaneouslyWith: unrelatedPan),
            "horizontal/external pan gestures must remain mutually exclusive")

        // Seamless UP relay: scrolling outer to maxTravel unlocks inner scroll without lifting finger.
        chrome.outerScrollView.contentOffset.y = pausedConfig.maxTravel
        chrome.scrollViewDidScroll(chrome.outerScrollView)
        XCTAssertTrue(chrome.isOuterPinnedAtTopForInnerScrollForTesting)

        // While outer is pinned at maxTravel, inner can advance downward freely.
        innerScroll.simulatedDragging = true
        innerScroll.contentOffset.y = -innerScroll.contentInset.top + 120
        chrome.coordinateInnerDidScroll(innerScroll)
        XCTAssertTrue(chrome.isOuterPinnedAtTopForInnerScrollForTesting)
        XCTAssertEqual(innerScroll.contentOffset.y + innerScroll.contentInset.top, 120, accuracy: 0.5)

        // Non-dragging top bounce (e.g. fast flick to top of comments) must NOT accidentally expand player.
        innerScroll.simulatedDragging = false
        innerScroll.contentOffset.y = -innerScroll.contentInset.top - 12
        chrome.coordinateInnerDidScroll(innerScroll)
        XCTAssertTrue(chrome.isOuterPinnedAtTopForInnerScrollForTesting)

        // Seamless DOWN relay: active finger drag past top hands off back to outer expansion immediately.
        innerScroll.simulatedDragging = true
        innerScroll.contentOffset.y = -innerScroll.contentInset.top - 12
        chrome.coordinateInnerDidScroll(innerScroll)
        XCTAssertFalse(chrome.isOuterPinnedAtTopForInnerScrollForTesting)
        XCTAssertEqual(innerScroll.contentOffset.y + innerScroll.contentInset.top, 0, accuracy: 0.5)
        innerScroll.simulatedDragging = false

        // Playing mode (maxTravel == 0) disables simultaneous nested pan so player remains locked.
        let playingConfig = VideoDetailContentSheetConfiguration(
            restingTopY: 240, minimumTopY: 240, standardPlayerHeight: 240, topSafeArea: 62, isPausedCoverMode: false,
            isCompactStacked: true)
        driver.updateConfiguration(playingConfig, targetOuterOffset: 0)
        XCTAssertEqual(chrome.outerScrollView.allowsSimultaneousNestedScroll?(), false)
        XCTAssertFalse(
            chrome.outerScrollView.gestureRecognizer(
                chrome.outerScrollView.panGestureRecognizer,
                shouldRecognizeSimultaneouslyWith: innerScroll.panGestureRecognizer))
    }

    @MainActor func testPausedSnapNormalizedSpringVelocityAndNativeDecelerationGate() {
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.normalizedSpringInitialVelocity(
                velocityPointsPerSecond: 600, remainingDistance: 100), 6, accuracy: 0.001)
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.normalizedSpringInitialVelocity(
                velocityPointsPerSecond: 4000, remainingDistance: 50), 18, accuracy: 0.001,
            "extreme flick velocity clamps to 18 to avoid overshoot")
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.normalizedSpringInitialVelocity(
                velocityPointsPerSecond: -500, remainingDistance: 100), 0, accuracy: 0.001,
            "opposite-direction velocity zeros out instead of launching away from target")
        XCTAssertEqual(
            VideoDetailContentSheetPolicy.normalizedSpringInitialVelocity(
                velocityPointsPerSecond: 500, remainingDistance: 0.1), 0, accuracy: 0.001)

        XCTAssertTrue(
            VideoDetailContentSheetPolicy.usesNativeDecelerationForMidTravelFlick(
                currentOffset: 60, targetOffset: 186, velocityY: 0.8))
        XCTAssertTrue(
            VideoDetailContentSheetPolicy.usesNativeDecelerationForMidTravelFlick(
                currentOffset: 120, targetOffset: 0, velocityY: -0.7))
        XCTAssertFalse(
            VideoDetailContentSheetPolicy.usesNativeDecelerationForMidTravelFlick(
                currentOffset: 110, targetOffset: 186, velocityY: 0.12),
            "slow release should use spring takeover instead of sluggish native deceleration")
        XCTAssertFalse(
            VideoDetailContentSheetPolicy.usesNativeDecelerationForMidTravelFlick(
                currentOffset: 110, targetOffset: 186, velocityY: -0.1),
            "opposite-direction velocity should use spring takeover")
    }

    @MainActor func testPausedCollapsedBarCrossfadeColorsAndDeferredInactiveFlush() {
        let config = VideoDetailContentSheetConfiguration(
            restingTopY: 248, minimumTopY: 54, standardPlayerHeight: 248, topSafeArea: 62, isPausedCoverMode: true,
            isCompactStacked: true)
        let driver = VideoDetailContentSheetDriver()
        let bar = VideoDetailPausedCollapsedBarView(frame: CGRect(x: 0, y: 0, width: 400, height: 116))
        bar.overrideUserInterfaceStyle = .dark
        bar.configure(
            driver: driver, pageColorScheme: .light, topSafeArea: 62, titleStore: nil, fallbackTitle: "测试标题",
            playbackClock: nil, onResumePlayback: {}, onExpandPausedPlayer: {})
        bar.layoutIfNeeded()
        defer { bar.detach() }

        // Expanded (ratio == 0): hidden & non-interactive.
        bar.applyPausedHeaderState(outerOffset: 0, configuration: config)
        XCTAssertTrue(bar.isHidden)
        XCTAssertEqual(bar.alpha, 0, accuracy: 0.001)
        XCTAssertFalse(bar.isUserInteractionEnabled)
        XCTAssertTrue(bar.accessibilityElementsHidden)

        // Mid-crossfade (ratio == 0.85): smoothly fading in, still non-interactive until >= 0.94.
        bar.applyPausedHeaderState(outerOffset: config.maxTravel * 0.85, configuration: config)
        XCTAssertFalse(bar.isHidden)
        XCTAssertGreaterThan(bar.alpha, 0.1)
        XCTAssertLessThan(bar.alpha, 0.95)
        XCTAssertFalse(bar.isUserInteractionEnabled)

        // Fully collapsed (ratio == 1.0): opaque & interactive.
        bar.applyPausedHeaderState(outerOffset: config.maxTravel, configuration: config)
        XCTAssertFalse(bar.isHidden)
        XCTAssertEqual(bar.alpha, 1, accuracy: 0.001)
        XCTAssertTrue(bar.isUserInteractionEnabled)
        XCTAssertFalse(bar.accessibilityElementsHidden)

        // Hidden inactive tab must not eagerly sync on scroll end; only syncs on explicit flush or tab activation.
        let activeContainer = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 862))
        let activeSlide = UIView()
        let activeInner = UIScrollView()
        activeSlide.addSubview(activeInner)
        let activeChrome = VideoDetailNestedSheetChrome()
        activeChrome.install(in: activeContainer, wrapping: activeSlide, innerScrollView: activeInner)
        activeChrome.setActiveTab(true)
        activeChrome.attach(to: driver)
        activeChrome.layoutDidChange(bounds: activeContainer.bounds)

        let inactiveContainer = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 862))
        let inactiveSlide = UIView()
        let inactiveInner = UIScrollView()
        inactiveSlide.addSubview(inactiveInner)
        let inactiveChrome = VideoDetailNestedSheetChrome()
        inactiveChrome.install(in: inactiveContainer, wrapping: inactiveSlide, innerScrollView: inactiveInner)
        inactiveChrome.setActiveTab(false)
        inactiveChrome.attach(to: driver)
        inactiveChrome.layoutDidChange(bounds: inactiveContainer.bounds)
        defer {
            activeChrome.detach()
            inactiveChrome.detach()
        }

        driver.updateConfiguration(config, targetOuterOffset: 0)
        // Inactive tab with non-zero bounds defers inset sync until flush or activation.
        XCTAssertEqual(inactiveInner.contentInset.top, 0, accuracy: 0.01)
        activeChrome.outerScrollView.contentOffset.y = config.maxTravel
        driver.outerDidScroll(from: activeChrome, offset: config.maxTravel)
        activeChrome.scrollViewDidEndDecelerating(activeChrome.outerScrollView)
        XCTAssertEqual(
            inactiveChrome.outerScrollView.contentOffset.y, 0, accuracy: 0.5,
            "scroll end must not eagerly flush hidden inactive tab on the settling frame")
        driver.flushPendingInactiveChromes()
        XCTAssertEqual(inactiveChrome.outerScrollView.contentOffset.y, config.maxTravel, accuracy: 0.5)
        XCTAssertEqual(inactiveInner.contentInset.top, config.pausedTopBarContentInset, accuracy: 0.5)
    }

    @MainActor func testPausedCollapsedBarTransparentAndBindsNativeHardTopEdgeEffectWithTrueColorScheme() {
        let config = VideoDetailContentSheetConfiguration(
            restingTopY: 248, minimumTopY: 54, standardPlayerHeight: 248, topSafeArea: 62, isPausedCoverMode: true,
            isCompactStacked: true)
        let hostBounds = CGRect(x: 0, y: 0, width: 400, height: 862)
        let container = UIView(frame: hostBounds)
        let slideView = UIView()
        let innerScroll = UIScrollView()
        slideView.addSubview(innerScroll)

        let driver = VideoDetailContentSheetDriver()
        let chrome = VideoDetailNestedSheetChrome()
        chrome.install(in: container, wrapping: slideView, innerScrollView: innerScroll)
        chrome.setActiveTab(true)
        chrome.attach(to: driver)
        chrome.layoutDidChange(bounds: hostBounds)

        let bar = VideoDetailPausedCollapsedBarView(frame: CGRect(x: 0, y: 0, width: 400, height: 116))
        // Simulate RootTabView dark status-bar contrast override while actual page is Light Mode.
        bar.overrideUserInterfaceStyle = .dark
        chrome.outerScrollView.overrideUserInterfaceStyle = .dark
        driver.setPageColorScheme(.light)
        bar.configure(
            driver: driver, pageColorScheme: .light, topSafeArea: 62, titleStore: nil, fallbackTitle: "测试标题",
            playbackClock: nil, onResumePlayback: {}, onExpandPausedPlayer: {})
        bar.layoutIfNeeded()
        defer {
            bar.detach()
            chrome.detach()
        }

        // Transparent bar (no opaque background slab blocking `.hard` blur) + Light appearance isolation.
        XCTAssertEqual(bar.backgroundColor, .clear)
        XCTAssertFalse(bar.isOpaque)
        XCTAssertEqual(bar.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(chrome.outerScrollView.overrideUserInterfaceStyle, .light)

        // Expanded state: `.hard` top edge stays hidden and no interaction is attached.
        driver.updateConfiguration(config, targetOuterOffset: 0)
        XCTAssertTrue(chrome.outerScrollView.topEdgeEffect.isHidden)
        XCTAssertNil(chrome.boundTopEdgeContainerViewForTesting)
        XCTAssertFalse(bar.interactions.contains { $0 is UIScrollEdgeElementContainerInteraction })

        // Collapsed state via live outer scroll: `.hard` activates immediately and binds directly to `bar`.
        chrome.outerScrollView.contentOffset.y = config.maxTravel
        chrome.scrollViewDidScroll(chrome.outerScrollView)
        XCTAssertFalse(bar.isHidden)
        XCTAssertEqual(bar.alpha, 1, accuracy: 0.001)
        XCTAssertFalse(chrome.outerScrollView.topEdgeEffect.isHidden)
        XCTAssertEqual(chrome.outerScrollView.topEdgeEffect.style, .hard)
        XCTAssertTrue(chrome.boundTopEdgeContainerViewForTesting === bar)
        XCTAssertTrue(
            bar.interactions.contains { interaction in
                guard let edge = interaction as? UIScrollEdgeElementContainerInteraction else { return false }
                return edge.scrollView === chrome.outerScrollView && edge.edge == .top
            },
            "collapsed bar must host UIScrollEdgeElementContainerInteraction for native .hard topEdgeEffect")

        // Switching page color scheme to Dark propagates cleanly to both bar and outerScrollView.
        driver.setPageColorScheme(.dark)
        bar.configure(
            driver: driver, pageColorScheme: .dark, topSafeArea: 62, titleStore: nil, fallbackTitle: "测试标题",
            playbackClock: nil, onResumePlayback: {}, onExpandPausedPlayer: {})
        XCTAssertEqual(bar.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(chrome.outerScrollView.overrideUserInterfaceStyle, .dark)

        // Expanding back to 0 detaches interaction and hides topEdgeEffect cleanly.
        driver.updateConfiguration(config, targetOuterOffset: 0)
        XCTAssertTrue(chrome.outerScrollView.topEdgeEffect.isHidden)
        XCTAssertNil(chrome.boundTopEdgeContainerViewForTesting)
        XCTAssertFalse(bar.interactions.contains { $0 is UIScrollEdgeElementContainerInteraction })
    }

    @MainActor func testBottomEdgeEffectToolbarFollowsHostAppearanceAcrossTabsAndRestoresOnDetach() throws {
        let window = try makeWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 862))
        // Light-mode playback: RootTabView darkens the whole window so the status bar text stays white over the video.
        window.overrideUserInterfaceStyle = .dark
        let rootController = UIViewController()
        let previousWindow = window.windowScene?.windows.first { $0.isKeyWindow }
        window.rootViewController = rootController
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        let toolbar = UIToolbar(frame: CGRect(x: 0, y: 813, width: 400, height: 49))
        let detailHost = UIScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 862))
        let commentsHost = UIScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 862))
        // Build 816 keeps the light page appearance on the scroll views that host the bottom edge effect.
        detailHost.overrideUserInterfaceStyle = .light
        commentsHost.overrideUserInterfaceStyle = .light
        for view in [detailHost, commentsHost, toolbar] { rootController.view.addSubview(view) }
        XCTAssertEqual(toolbar.traitCollection.userInterfaceStyle, .dark)

        // #79: the toolbar that contains the effect takes the host's light appearance instead of the dark window's.
        let detailBinding = VideoDetailBottomEdgeEffectBinding()
        let commentsBinding = VideoDetailBottomEdgeEffectBinding()
        detailBinding.update(scrollView: detailHost, container: toolbar, enabled: true, isActiveContent: true)
        XCTAssertTrue(detailBinding.isBoundToVisibleContainer)
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .light)
        toolbar.updateTraitsIfNeeded()
        XCTAssertEqual(toolbar.traitCollection.userInterfaceStyle, .light)

        // Switching tabs hands the toolbar over without dropping back to the dark window appearance.
        commentsBinding.update(scrollView: commentsHost, container: toolbar, enabled: true, isActiveContent: true)
        detailBinding.update(scrollView: detailHost, container: toolbar, enabled: true, isActiveContent: false)
        XCTAssertFalse(detailBinding.isBoundToVisibleContainer)
        XCTAssertTrue(commentsBinding.isBoundToVisibleContainer)
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .light)

        // A page appearance change follows the active host.
        commentsHost.overrideUserInterfaceStyle = .dark
        commentsBinding.update(scrollView: commentsHost, container: toolbar, enabled: true, isActiveContent: true)
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .dark)

        // Leaving the page restores the toolbar's own appearance setting.
        commentsBinding.detach()
        detailBinding.detach()
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .unspecified)
        toolbar.updateTraitsIfNeeded()
        XCTAssertEqual(toolbar.traitCollection.userInterfaceStyle, .dark)
    }

    @MainActor func testBottomEdgeEffectRestoresPreviousOwnerAfterCancelledNavigation() {
        let toolbar = UIToolbar()
        let firstHost = UIScrollView()
        firstHost.overrideUserInterfaceStyle = .light
        let secondHost = UIScrollView()
        secondHost.overrideUserInterfaceStyle = .dark
        let first = VideoDetailBottomEdgeEffectBinding()
        first.update(scrollView: firstHost, container: toolbar, enabled: true)
        var second: VideoDetailBottomEdgeEffectBinding? = VideoDetailBottomEdgeEffectBinding()
        second?.update(scrollView: secondHost, container: toolbar, enabled: true)
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .dark)
        second = nil
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .light)
        XCTAssertFalse(toolbar.interactions.contains {
            ($0 as? UIScrollEdgeElementContainerInteraction)?.scrollView === secondHost
        })
        first.detach()
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .unspecified)

        // Leaving the page must not overwrite a style explicitly set by a subsequent destination.
        first.update(scrollView: firstHost, container: toolbar, enabled: true)
        toolbar.overrideUserInterfaceStyle = .dark
        first.detach()
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .dark)
    }

    @MainActor func testBottomEdgeEffectToolbarAppearanceIsReleasedWhileVideoPageIsOffScreen() throws {
        let hostBounds = CGRect(x: 0, y: 0, width: 400, height: 862)
        let window = try makeWindow(frame: hostBounds)
        window.overrideUserInterfaceStyle = .dark
        let pageController = UIViewController()
        let navigation = UINavigationController(rootViewController: pageController)
        navigation.setToolbarHidden(false, animated: false)
        let previousWindow = window.windowScene?.windows.first { $0.isKeyWindow }
        window.rootViewController = navigation
        window.makeKeyAndVisible()
        navigation.view.layoutIfNeeded()
        let container = UIView(frame: hostBounds)
        pageController.view.addSubview(container)
        let slideView = UIView()
        let innerScroll = UIScrollView()
        slideView.addSubview(innerScroll)
        let driver = VideoDetailContentSheetDriver()
        let chrome = VideoDetailNestedSheetChrome()
        chrome.install(in: container, wrapping: slideView, innerScrollView: innerScroll)
        chrome.setActiveTab(true)
        chrome.attach(to: driver)
        driver.setPageColorScheme(.light)
        chrome.layoutDidChange(bounds: hostBounds)
        defer {
            chrome.configureBottomEdgeEffect(enabled: false, isActiveContent: false)
            chrome.detach()
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        let toolbar = try XCTUnwrap(navigation.toolbar)
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .unspecified)
        func boundInteractionCount() -> Int {
            toolbar.interactions.filter {
                ($0 as? UIScrollEdgeElementContainerInteraction)?.scrollView === chrome.outerScrollView
            }.count
        }

        // On screen: the navigation toolbar holding the bottom edge effect takes the light page appearance.
        chrome.configureBottomEdgeEffect(enabled: true, isActiveContent: true)
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(boundInteractionCount(), 1)

        // Off screen (another page pushed over the video page): the shared toolbar gets its own setting back.
        container.removeFromSuperview()
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(boundInteractionCount(), 0)

        // Back on screen: the page holds the toolbar again.
        pageController.view.addSubview(container)
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(boundInteractionCount(), 1)

        // Leaving the page for good restores the toolbar.
        chrome.configureBottomEdgeEffect(enabled: false, isActiveContent: false)
        XCTAssertEqual(toolbar.overrideUserInterfaceStyle, .unspecified)
    }

    @MainActor func testPausedCollapsedTopEdgeEffectWaitsUntilWindowMatchesPageAppearance() async throws {
        let config = VideoDetailContentSheetConfiguration(
            restingTopY: 248, minimumTopY: 54, standardPlayerHeight: 248, topSafeArea: 62, isPausedCoverMode: true,
            isCompactStacked: true)
        let hostBounds = CGRect(x: 0, y: 0, width: 400, height: 862)
        let window = try makeWindow(frame: hostBounds)
        // The page is light, but the window is still dark for status-bar contrast while the paused sheet collapses.
        window.overrideUserInterfaceStyle = .dark
        let rootController = UIViewController()
        let previousWindow = window.windowScene?.windows.first { $0.isKeyWindow }
        window.rootViewController = rootController
        window.makeKeyAndVisible()
        let container = UIView(frame: hostBounds)
        rootController.view.addSubview(container)
        let slideView = UIView()
        let innerScroll = UIScrollView()
        slideView.addSubview(innerScroll)
        let driver = VideoDetailContentSheetDriver()
        let chrome = VideoDetailNestedSheetChrome()
        chrome.install(in: container, wrapping: slideView, innerScrollView: innerScroll)
        chrome.setActiveTab(true)
        chrome.attach(to: driver)
        chrome.layoutDidChange(bounds: hostBounds)
        let bar = VideoDetailPausedCollapsedBarView(frame: CGRect(x: 0, y: 0, width: 400, height: 116))
        rootController.view.addSubview(bar)
        driver.setPageColorScheme(.light)
        bar.configure(
            driver: driver, pageColorScheme: .light, topSafeArea: 62, titleStore: nil, fallbackTitle: "测试标题",
            playbackClock: nil, onResumePlayback: {}, onExpandPausedPlayer: {})
        bar.layoutIfNeeded()
        defer {
            bar.detach()
            chrome.detach()
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        driver.updateConfiguration(config, targetOuterOffset: 0)

        // Keep dragging after the outer sheet reaches its limit. The native `.hard` topEdgeEffect stays bound
        // immediately on the transparent collapsed bar regardless of the window's status-bar appearance override.
        chrome.scrollViewWillBeginDragging(chrome.outerScrollView)
        chrome.outerScrollView.contentOffset.y = config.maxTravel
        chrome.scrollViewDidScroll(chrome.outerScrollView)
        innerScroll.contentOffset.y = -innerScroll.contentInset.top + 120
        XCTAssertTrue(driver.isScrollInteracting)
        XCTAssertFalse(bar.isHidden)
        XCTAssertEqual(bar.backgroundColor, .clear)
        XCTAssertEqual(bar.titleBackdropForTesting, .clear)
        XCTAssertFalse(chrome.outerScrollView.topEdgeEffect.isHidden)
        XCTAssertEqual(chrome.outerScrollView.topEdgeEffect.style, .hard)
        XCTAssertTrue(chrome.boundTopEdgeContainerViewForTesting === bar)

        chrome.scrollViewDidEndDragging(chrome.outerScrollView, willDecelerate: false)
        window.overrideUserInterfaceStyle = .light
        XCTAssertEqual(bar.backgroundColor, .clear)
        XCTAssertEqual(bar.titleBackdropForTesting, .clear)
        XCTAssertFalse(chrome.outerScrollView.topEdgeEffect.isHidden)
        XCTAssertEqual(chrome.outerScrollView.topEdgeEffect.style, .hard)
        XCTAssertTrue(chrome.boundTopEdgeContainerViewForTesting === bar)
        container.removeFromSuperview()
        XCTAssertNil(chrome.boundTopEdgeContainerViewForTesting)
        rootController.view.addSubview(container)
        XCTAssertTrue(chrome.boundTopEdgeContainerViewForTesting === bar)
        rootController.overrideUserInterfaceStyle = .dark
        XCTAssertEqual(bar.backgroundColor, .clear)
        XCTAssertFalse(chrome.outerScrollView.topEdgeEffect.isHidden)
        XCTAssertEqual(chrome.outerScrollView.topEdgeEffect.style, .hard)
        XCTAssertTrue(chrome.boundTopEdgeContainerViewForTesting === bar)
        rootController.overrideUserInterfaceStyle = .unspecified
    }

    private func makeVideo(bvid: String, seasonID: Int, episodeID: Int) -> VideoItem {
        VideoItem(
            bvid: bvid, aid: nil, title: "测试番剧", pic: nil, desc: nil, duration: nil, pubdate: nil, owner: nil,
            stat: nil, cid: nil, pages: nil, dimension: nil, pgcSeasonID: seasonID, pgcEpisodeID: episodeID)
    }
}

@MainActor private final class PlaybackDetailLoadedValueModel: ObservableObject { @Published var value: Int? }

@MainActor private final class PlaybackDetailLifecycleRecorder {
    private(set) var events: [String] = []
    func record(_ event: String) { events.append(event) }
}

private struct PlaybackDetailLoadedStateHarness: View {
    @ObservedObject var model: PlaybackDetailLoadedValueModel
    let recorder: PlaybackDetailLifecycleRecorder
    var body: some View {
        PlaybackDetailLoadedStatePage(model.value) { _ in
            Color.green.onAppear { recorder.record("loaded appeared") }
        } initialContent: {
            Color.gray.onAppear { recorder.record("initial appeared") }.onDisappear {
                recorder.record("initial disappeared")
            }
        }
    }
}

/// Drives the real rotation callback without rotating the test runner's window.
@MainActor private final class ToolbarRotationTestCoordinator: NSObject, UIViewControllerTransitionCoordinator {
    let isAnimated = true
    let presentationStyle = UIModalPresentationStyle.none
    let initiallyInteractive = false
    let isInterruptible = false
    let isInteractive = false
    let isCancelled = false
    let transitionDuration: TimeInterval = 0.3
    let percentComplete: CGFloat = 0
    let completionVelocity: CGFloat = 1
    let completionCurve = UIView.AnimationCurve.easeInOut
    let containerView = UIView()
    let targetTransform = CGAffineTransform.identity
    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? { nil }
    func view(forKey key: UITransitionContextViewKey) -> UIView? { nil }
    func animate(
        alongsideTransition animation: ((any UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((any UIViewControllerTransitionCoordinatorContext) -> Void)?
    ) -> Bool {
        // Keep the transition pending so the test can drive consecutive targets.
        true
    }
    func animateAlongsideTransition(
        in view: UIView?, animation: ((any UIViewControllerTransitionCoordinatorContext) -> Void)?,
        completion: ((any UIViewControllerTransitionCoordinatorContext) -> Void)?
    ) -> Bool { true }
    func notifyWhenInteractionEnds(_ handler: @escaping (any UIViewControllerTransitionCoordinatorContext) -> Void) {}
    func notifyWhenInteractionChanges(_ handler: @escaping (any UIViewControllerTransitionCoordinatorContext) -> Void) {
    }
}
