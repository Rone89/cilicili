import AVKit
import Combine
import CoreGraphics
import SwiftUI
import UIKit

/// Keep recovery reachable before a surface exists and while the last video's surface is retained.
@MainActor private struct PortraitFeedRecoveryOverlay: View {
    @ObservedObject var store: VideoDetailPlayerPlaceholderRenderStore
    @ObservedObject var session: PortraitFeedSession
    let viewModel: VideoDetailViewModel
    let collapse: () -> Void
    @State private var retrying = false

    private var failure: String? {
        if let message = store.failedMessage { return message }
        guard store.selectedPlayVariant == nil else { return nil }
        if case .failed(let message) = store.playURLState { return message }
        return nil
    }

    var body: some View {
        if let failure, session.isPresentationActive {
            VStack(spacing: 16) {
                Label("视频加载失败", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(failure).font(.footnote).lineLimit(4).multilineTextAlignment(.center)
                HStack(spacing: 16) {
                    Button(retrying ? "重试中…" : "重试") {
                        guard !retrying else { return }
                        retrying = true
                        let bvid = viewModel.detail.bvid
                        Task { @MainActor in
                            defer { retrying = false }
                            guard session.isPresentationActive, viewModel.detail.bvid == bvid else { return }
                            await viewModel.retryPortraitFeedPlayback()
                        }
                    }.disabled(retrying).accessibilityIdentifier("video.portrait.retry")
                    if session.neighbor(.next) != nil {
                        Button("下一条") { session.pageWithoutPlayer(.next) }
                            .accessibilityIdentifier("video.portrait.skip")
                    }
                }.buttonStyle(.bordered)
                Button("收起到视频详情", action: collapse)
                    .accessibilityIdentifier("video.portrait.collapseAfterFailure")
            }
            .foregroundStyle(.white).tint(.white).padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black)
        }
    }
}

@MainActor private struct VideoDetailInteractivePlayerLayer: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @ObservedObject var model: VideoDetailSwiftUIContainerModel
    @ObservedObject var rotationCoordinator: PlaybackRotationCoordinator
    let viewModel: VideoDetailViewModel
    let size: CGSize
    let safeAreaTop, safeAreaBottom, safeAreaLeading, safeAreaTrailing: CGFloat
    let dependencies: AppDependencies
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    var onOpenDanmakuComposer: () -> Void = {}
    var body: some View {
        let layout = model.layout(
            in: size, safeAreaTop: safeAreaTop, safeAreaBottom: safeAreaBottom, safeAreaLeading: safeAreaLeading,
            safeAreaTrailing: safeAreaTrailing, horizontalSizeClass: horizontalSizeClass,
            rotationCoordinator: rotationCoordinator)
        let suppressesRotationAnimation = rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
        let isMiniPlayerTransferred = model.isTransferredToSystemMiniPlayer || viewModel.didTransferToSystemMiniPlayer
        let isCompactInlineSurface =
            layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
            && model.surfacePlayerViewModel != nil && !isMiniPlayerTransferred
        ZStack(alignment: .topLeading) {
            if !isCompactInlineSurface {
                Color.black.frame(width: layout.playerStageFrame.width, height: layout.playerStageFrame.height)
                    .position(x: layout.playerStageFrame.midX, y: layout.playerStageFrame.midY).allowsHitTesting(false)
                    .disablingRotationTransaction(suppressesRotationAnimation).zIndex(1)
            }
            if let playerViewModel = model.surfacePlayerViewModel, !isMiniPlayerTransferred {
                let pageColorScheme = appContentColorScheme ?? inheritedColorScheme
                VideoDetailShellSurfaceRepresentable(
                    playerViewModel: playerViewModel, detailViewModel: viewModel, dependencies: dependencies,
                    runtimeSettings: runtimeSettings, rotationCoordinator: rotationCoordinator,
                    videoAspectRatio: model.videoAspectRatio,
                    danmakuCanvasSize: (layout.usesFullscreenLayout || model.isFullscreenStageActive
                        || rotationCoordinator.isInPlaceFullscreen) ? nil : layout.danmakuCanvasSize,
                    isBareSurfaceTransitionActive: model.isBareSurfaceTransitionActive,
                    retainsChromeDuringBareSurfaceTransition: model.retainsChromeDuringBareSurfaceTransition,
                    isCollapsedChromeActive: false, pageColorScheme: pageColorScheme,
                    sheetDriver: layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
                        ? model.contentState.sheetDriver : nil,
                    onSurfaceHostChanged: { [weak model] host in
                        model?.activeSurfaceHost = host
                        host?.onSurfaceHostDismantled = { [weak model] in
                            if let host {
                                model?.onActiveSurfaceHostDismantled?(host)
                            }
                            if model?.activeSurfaceHost === host {
                                model?.activeSurfaceHost = nil
                            }
                        }
                    },
                    onShowMoreControls: onShowMoreControls,
                    onDismissMoreControls: onDismissMoreControls, onRequestFullscreen: onRequestFullscreen,
                    onExitFullscreen: onExitFullscreen, onToggleDanmaku: onToggleDanmaku,
                    onShowDanmakuSettings: onShowDanmakuSettings, onOpenDanmakuComposer: onOpenDanmakuComposer
                ).environment(\.colorScheme, .dark).frame(
                    width: layout.playerFrame.width, height: layout.playerFrame.height
                ).position(x: layout.playerFrame.midX, y: layout.playerFrame.midY).disablingRotationTransaction(
                    suppressesRotationAnimation
                ).zIndex(2)
            } else if isMiniPlayerTransferred {
                ZStack {
                    Color.black
                    if let snapshot = viewModel.playbackTransitionSnapshot {
                        Image(uiImage: snapshot.image).resizable().aspectRatio(contentMode: .fit)
                    }
                }.clipped().frame(width: layout.playerFrame.width, height: layout.playerFrame.height).position(
                    x: layout.playerFrame.midX, y: layout.playerFrame.midY
                ).allowsHitTesting(false).disablingRotationTransaction(suppressesRotationAnimation).zIndex(2)
            } else {
                Group {
                    if let episodeID = viewModel.detail.pgcEpisodeID {
                        VideoDetailPgcResolutionPlaceholder(
                            store: viewModel.playbackRenderStore.placeholderStore, episodeID: episodeID,
                            retry: { await viewModel.load() })
                    } else {
                        PlayerLoadingPlaceholder(
                            progress: 0.08, message: "加载视频信息", isFinishing: false, showsProgress: false
                        ).allowsHitTesting(false)
                    }
                }.frame(width: layout.playerFrame.width, height: layout.playerFrame.height).position(
                    x: layout.playerFrame.midX, y: layout.playerFrame.midY
                ).disablingRotationTransaction(suppressesRotationAnimation).zIndex(2)
            }
            if let session = viewModel.portraitFeed, viewModel.isPortraitFeedPresentationActive,
                !isMiniPlayerTransferred, !rotationCoordinator.layoutLandscape
            {
                PortraitFeedRecoveryOverlay(
                    store: viewModel.playbackRenderStore.placeholderStore, session: session,
                    viewModel: viewModel, collapse: onExitFullscreen
                ).frame(width: layout.playerFrame.width, height: layout.playerFrame.height)
                    .position(x: layout.playerFrame.midX, y: layout.playerFrame.midY).zIndex(3)
            }
        }.frame(width: size.width, height: size.height, alignment: .topLeading).onChange(of: layout, initial: true) {
            _, newLayout in
            guard newLayout.contentFrame.height > 0 || newLayout.playerFrame.height > 0 else { return }
            let expectedFullscreen = newLayout.usesFullscreenLayout || model.isFullscreenStageActive
            let expectedPortraitFeedSheet =
                viewModel.isPortraitFeedPresentationActive && !model.isFullscreenStageActive && size.height > size.width
            guard
                newLayout.playerFrame != model.playerFrame || newLayout.contentTopInset != model.contentState.topInset
                    || newLayout.contentFrame != model.splitContentFrame
                    || (newLayout.adaptiveMode == .twoColumnSplit) != model.isTwoColumnSplitActive
                    || model.videoSheetContext.usesFullscreenLayout != expectedFullscreen
                    || model.videoSheetContext.isPortraitFeedPresentationActive != expectedPortraitFeedSheet
                    || model.videoSheetContext.playerBottomY <= 0
            else { return }
            model.scheduleLayoutSynchronization(newLayout)
        }.onChange(of: model.isFullscreenStageActive) { _, _ in
            guard layout.contentFrame.height > 0 || layout.playerFrame.height > 0 else { return }
            model.scheduleLayoutSynchronization(layout)
        }
    }
}

@MainActor struct VideoDetailSwiftUIContainer: View {
    @Environment(\.displayScale) private var displayScale
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appThemeTintColor) private var appTintColor
    let viewModel: VideoDetailViewModel
    @ObservedObject var model: VideoDetailSwiftUIContainerModel
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var rotationCoordinator: PlaybackRotationCoordinator
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
    let splitColumnOverlay: VideoDetailSplitColumnOverlayController
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let dependencies: AppDependencies
    let onShowNetworkDiagnostics: () -> Void
    let onShowFavoriteFolders: () -> Void
    let onShowCoinPicker: () -> Void
    let onOpenCommentComposer: (Comment?) -> Void
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let openVideoOwnerRoute: ((VideoOwner) -> Void)?
    let onShowMoreControls: (@escaping () -> Void) -> Void
    let onDismissMoreControls: () -> Void
    let onRequestFullscreen: () -> Void
    let onExitFullscreen: () -> Void
    let onToggleDanmaku: () -> Void
    let onShowDanmakuSettings: () -> Void
    var onOpenDanmakuComposer: () -> Void = {}
    let onNavigateBack: () -> Void
    var body: some View {
        let effectivePageColorScheme = model.pageColorScheme ?? appContentColorScheme ?? inheritedColorScheme
        GeometryReader { proxy in
            let layout = model.layout(
                in: proxy.size, safeAreaTop: model.rootSafeAreaInsets.top,
                safeAreaBottom: model.rootSafeAreaInsets.bottom, safeAreaLeading: model.rootSafeAreaInsets.left,
                safeAreaTrailing: model.rootSafeAreaInsets.right, horizontalSizeClass: horizontalSizeClass,
                rotationCoordinator: rotationCoordinator)
            let isCompactStacked = layout.adaptiveMode == .compactStacked && !layout.usesFullscreenLayout
            let isTwoColumnSplit = layout.adaptiveMode == .twoColumnSplit && !layout.usesFullscreenLayout
            let contentHorizontalInset = AdaptiveLayoutPolicy.horizontalInset(
                for: layout.contentFrame.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: layout.contentFrame.height, adaptiveEnabled: true)
            let commentsTrailingInset = AdaptiveLayoutPolicy.videoDetailCommentsTrailingInset(
                for: UIApplication.shared.playbackDetailForegroundKeyWindow, baseInset: contentHorizontalInset,
                containerSize: proxy.size, userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
                adaptiveMode: layout.adaptiveMode, barAxis: runtimeSettings.duoBarAxis)
            let detailHorizontalInset = AdaptiveLayoutPolicy.horizontalInset(
                for: layout.detailContentFrame.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: layout.detailContentFrame.height, adaptiveEnabled: true)
            let stageBounds = CGSize(width: layout.contentFrame.width, height: proxy.size.height)
            let compactTopExtension = isCompactStacked ? max(model.rootSafeAreaInsets.top, 0) : 0
            let contentHostHeight = layout.contentFrame.height + compactTopExtension
            let contentHostMidY = (layout.contentFrame.minY - compactTopExtension) + contentHostHeight / 2
            let _ = model.usesVerticalRailInTwoColumnSplit
            let usesVerticalRailInSplit = AdaptiveLayoutPolicy.usesVerticalRailForTwoColumnVideoDetail(
                for: UIApplication.shared.playbackDetailForegroundKeyWindow, containerSize: proxy.size,
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom,
                barAxis: dependencies.libraryStore.duoBarAxis)
            let splitBottomSafeArea: CGFloat = {
                if !usesVerticalRailInSplit,
                    let windowBottom = UIApplication.shared.playbackDetailForegroundKeyWindow?.safeAreaInsets.bottom
                {
                    return max(windowBottom, 0)
                }
                return max(model.rootSafeAreaInsets.bottom, 0)
            }()
            let skipsHiddenDetailChrome =
                viewModel.isPortraitFeedPresentationActive
                && viewModel.portraitFeed?.allowsVerticalPaging == true
                && layout.usesFullscreenLayout
            ZStack(alignment: .topLeading) {
                if isTwoColumnSplit {
                    VideoDetailSplitDetailPane(
                        dependencies: dependencies, viewModel: viewModel, updateGate: model.contentUpdateGate,
                        runtimeSettings: runtimeSettings, state: model.contentState,
                        layoutWidth: layout.detailContentFrame.width, standardHorizontalInset: detailHorizontalInset,
                        bottomInset: max(model.rootSafeAreaInsets.bottom, 16),
                        onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                        onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
                        openVideoOwnerRoute: openVideoOwnerRoute,
                        onOpenDanmakuComposer: VideoDetailSplitCommentsChromePolicy
                            .showsDanmakuInSplitDetailActionStrip(usesVerticalRail: usesVerticalRailInSplit)
                            ? onOpenDanmakuComposer : nil
                    ).frame(width: layout.detailContentFrame.width, height: layout.detailContentFrame.height)
                        .position(x: layout.detailContentFrame.midX, y: layout.detailContentFrame.midY)
                        .disablingRotationTransaction(rotationCoordinator.isTransitioning || layout.usesFullscreenLayout)
                        .zIndex(1)
                    VideoDetailSplitCommentsPane(
                        viewModel: viewModel, state: model.contentState,
                        standardHorizontalInset: contentHorizontalInset,
                        topSafeArea: max(model.rootSafeAreaInsets.top, 0),
                        bottomInset: VideoDetailSplitCommentsChromePolicy.commentsBottomInset(
                            bottomSafeArea: splitBottomSafeArea,
                            usesVerticalRail: usesVerticalRailInSplit),
                        onOpenCommentComposer: onOpenCommentComposer, onReply: onReply,
                        onReplyInThread: onReplyInThread, openVideoOwnerRoute: openVideoOwnerRoute
                    ).frame(width: layout.contentFrame.width, height: layout.contentFrame.height)
                        .position(x: layout.contentFrame.midX, y: layout.contentFrame.midY)
                        .disablingRotationTransaction(rotationCoordinator.isTransitioning || layout.usesFullscreenLayout)
                        .zIndex(1)
                    let hairlineWidth = 1 / max(displayScale, 1)
                    Rectangle()
                        .fill(Color(uiColor: .separator))
                        .frame(width: hairlineWidth, height: proxy.size.height)
                        .position(x: layout.contentFrame.minX, y: proxy.size.height / 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .zIndex(3)
                    let splitTopSafeArea = max(model.rootSafeAreaInsets.top, 0)
                    if splitTopSafeArea > 0.5 {
                        Color.black
                            .frame(width: proxy.size.width, height: splitTopSafeArea)
                            .position(x: proxy.size.width / 2, y: splitTopSafeArea / 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                            .zIndex(3.1)
                    }
                } else if !skipsHiddenDetailChrome {
                    VideoDetailShellContentView(
                        viewModel: viewModel, updateGate: model.contentUpdateGate, runtimeSettings: runtimeSettings,
                        state: model.contentState, layoutWidth: layout.contentFrame.width,
                        placesTopInsetInScrollContent: true, standardHorizontalInset: contentHorizontalInset,
                        commentsTrailingInset: commentsTrailingInset,
                        interactiveMinimumPlayerHeight: model.interactiveScrollContentMinimumPlayerHeight(
                            forWidth: layout.contentFrame.width),
                        selectedContentTab: $selectedContentTab, onShowNetworkDiagnostics: onShowNetworkDiagnostics,
                        onShowFavoriteFolders: onShowFavoriteFolders, onShowCoinPicker: onShowCoinPicker,
                        onOpenCommentComposer: onOpenCommentComposer, onReply: onReply,
                        onReplyInThread: onReplyInThread, openVideoOwnerRoute: openVideoOwnerRoute,
                        onSelectedTabChange: { tab in
                            if layout.adaptiveMode == .compactStacked,
                                !model.contentState.sheetDriver.configuration.isCompactStacked
                            {
                                model.prepareInteractiveTabChange(to: tab, bounds: stageBounds)
                            }
                            DispatchQueue.main.async {
                                model.handleSelectedTabChange(
                                    tab, bounds: stageBounds, rotationCoordinator: rotationCoordinator)
                            }
                        },
                        onSelectionWillChange: { tab in
                            guard layout.adaptiveMode == .compactStacked,
                                !model.contentState.sheetDriver.configuration.isCompactStacked
                            else { return }
                            model.prepareInteractiveTabChange(to: tab, bounds: stageBounds)
                        },
                        onScrollOffsetChange: { tab, offset in
                            guard layout.adaptiveMode == .compactStacked else { return }
                            model.recordContentScrollOffset(
                                tab: tab, offset: offset, selectedTab: selectedContentTab, bounds: stageBounds)
                        },
                        onScrollPhaseChange: { tab, phase in
                            guard layout.adaptiveMode == .compactStacked else { return }
                            model.handleInteractiveScrollPhase(tab: tab, phase: phase, selectedTab: selectedContentTab)
                        }
                    ).frame(width: layout.contentFrame.width, height: contentHostHeight).position(
                        x: layout.contentFrame.midX, y: contentHostMidY
                    ).opacity(layout.usesFullscreenLayout ? 0 : 1).allowsHitTesting(
                        !layout.usesFullscreenLayout && !model.contentState.suppressesInteractiveContentActions
                    ).disablingRotationTransaction(rotationCoordinator.isTransitioning || layout.usesFullscreenLayout)
                        .zIndex(1)
                }
                VideoDetailInteractivePlayerLayer(
                    model: model, rotationCoordinator: rotationCoordinator, viewModel: viewModel, size: proxy.size,
                    safeAreaTop: model.rootSafeAreaInsets.top, safeAreaBottom: model.rootSafeAreaInsets.bottom,
                    safeAreaLeading: model.rootSafeAreaInsets.left, safeAreaTrailing: model.rootSafeAreaInsets.right,
                    dependencies: dependencies, runtimeSettings: runtimeSettings,
                    onShowMoreControls: onShowMoreControls, onDismissMoreControls: onDismissMoreControls,
                    onRequestFullscreen: onRequestFullscreen, onExitFullscreen: onExitFullscreen,
                    onToggleDanmaku: onToggleDanmaku, onShowDanmakuSettings: onShowDanmakuSettings,
                    onOpenDanmakuComposer: onOpenDanmakuComposer
                ).zIndex(2)
                if isCompactStacked, !skipsHiddenDetailChrome {
                    let topSafeArea = max(model.rootSafeAreaInsets.top, 0)
                    let pageScheme = effectivePageColorScheme
                    if topSafeArea > 0.5 {
                        VideoDetailPausedStatusBarScrimRepresentable(
                            sheetDriver: model.contentState.sheetDriver,
                            pageColorScheme: pageScheme
                        ).frame(width: layout.contentFrame.width, height: topSafeArea).position(
                            x: layout.contentFrame.midX, y: topSafeArea / 2
                        ).allowsHitTesting(false).disablingRotationTransaction(
                            rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
                        ).zIndex(3)
                    }
                    let collapsedBarHeight = topSafeArea + VideoDetailShellLayout.pausedCollapsedBarHeight
                    VideoDetailPausedCollapsedBarRepresentable(
                        sheetDriver: model.contentState.sheetDriver,
                        pageColorScheme: pageScheme,
                        topSafeArea: topSafeArea,
                        titleStore: viewModel.descriptionRenderStore,
                        fallbackTitle: viewModel.detail.title,
                        playbackClock: model.activePlayerViewModel?.playbackClock ?? model.surfacePlayerViewModel?.playbackClock,
                        onResumePlayback: { model.resumePlaybackFromCollapsedHeader() },
                        onExpandPausedPlayer: { model.expandPausedPlayerFromCollapsedHeader() }
                    ).frame(width: layout.contentFrame.width, height: collapsedBarHeight).position(
                        x: layout.contentFrame.midX, y: collapsedBarHeight / 2
                    ).disablingRotationTransaction(
                        rotationCoordinator.isTransitioning || layout.usesFullscreenLayout
                    ).zIndex(3.1)
                }
                if isTwoColumnSplit, !usesVerticalRailInSplit, !model.contentState.hidesBottomToolbar {
                    VideoDetailSplitColumnBottomToolbar(
                        commentsStore: viewModel.commentsRenderStore,
                        navigationHistory: model.navigationHistory,
                        horizontalPadding: contentHorizontalInset,
                        bottomSafeArea: splitBottomSafeArea,
                        columnWidth: layout.contentFrame.width,
                        onNavigateBack: nil,
                        onOpenCommentComposer: { onOpenCommentComposer(nil) },
                        onOpenDanmakuComposer: VideoDetailSplitCommentsChromePolicy
                            .showsDanmakuInSplitCommentsBottomToolbar(usesVerticalRail: usesVerticalRailInSplit)
                            ? onOpenDanmakuComposer : nil
                    ).frame(width: layout.contentFrame.width).frame(
                        width: layout.contentFrame.width, height: layout.contentFrame.height, alignment: .bottom
                    ).position(x: layout.contentFrame.midX, y: layout.contentFrame.midY).zIndex(4)
                }
            }.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading).onAppear {
                model.bindSplitColumnOverlay(splitColumnOverlay)
                if layout.contentFrame.height > 0 || layout.playerFrame.height > 0 {
                    model.scheduleLayoutSynchronization(layout)
                }
                DispatchQueue.main.async {
                    model.updateCollapsedChrome(bounds: stageBounds)
                }
            }.onDisappear {
                model.unbindSplitColumnOverlay(splitColumnOverlay)
            }
        }.environment(
            \.appContentColorScheme,
            viewModel.isPortraitFeedPresentationActive ? .dark : effectivePageColorScheme
        )
            .environment(\.videoDetailSplitColumnOverlay, splitColumnOverlay).environment(
            \.appVideoSheetContext, splitColumnOverlay.videoSheetContext
        ).environment(
            \.navigationHistoryContext, model.navigationHistory
        ).environment(
            \.navigationHistoryBackAction,
            model.navigationHistory != nil ? .init(onNavigateBack) : nil
        ).environment(
            \.videoDetailActionButtonStyle, dependencies.libraryStore.videoDetailActionButtonStyle
        ).environment(
            \.showsVideoDetailActionCounts,
            VideoDetailActionStripLayoutPolicy.effectiveShowsActionCounts(
                settingEnabled: runtimeSettings.showsActionCounts,
                userInterfaceIdiom: UIDevice.current.userInterfaceIdiom)
        ).environment(
            \.commentBodyCollapseLineLimit, runtimeSettings.commentBodyCollapseLineLimit
        ).environment(\.commentInlineReplyExpandThreshold, runtimeSettings.commentInlineReplyExpandThreshold)
            .environment(\.bottomScrollEdgeBlurEnabled, runtimeSettings.bottomScrollEdgeBlurEnabled)
    }
}

@MainActor extension View {
    fileprivate func disablingRotationTransaction(_ isDisabled: Bool) -> some View {
        transaction { transaction in if isDisabled { transaction.animation = nil } }
    }
}

