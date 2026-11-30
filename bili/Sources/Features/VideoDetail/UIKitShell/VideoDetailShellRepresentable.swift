import SwiftUI

/// 把 SwiftUI 详情页和最小 UIKit 旋转桥接包回父级 SwiftUI 页面。
///
/// binding 与内容区回调从 SwiftUI 侧透传；播放器竖屏“更多”菜单由详情页
/// 最外层 SwiftUI sheet 宿主呈现，与评论回复共用同一条路由。
struct VideoDetailShellRepresentable: UIViewControllerRepresentable {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @Environment(\.videoDetailUsesTransparentNavigationBar) private var usesTransparentNavigationBar
    let seedVideo: VideoItem
    let viewModel: VideoDetailViewModel
    let runtimeSettings: VideoDetailRuntimeSettingsStore
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
    @Binding var hidesSystemChrome: Bool
    @Binding var hidesBottomToolbarForInlineOverlay: Bool
    @Binding var usesAdaptiveStatusBarStyle: Bool
    @Binding var isPausedCollapsedToolbarVisible: Bool
    @Binding var isShowingDanmakuSettings: Bool
    @Binding var isShowingFavoriteFolders: Bool
    @Binding var isShowingCoinPicker: Bool
    @Binding var isShowingNetworkDiagnostics: Bool
    let collapsedHeaderBridge: VideoDetailCollapsedHeaderBridge
    let splitColumnOverlay: VideoDetailSplitColumnOverlayController
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let onOpenCommentComposer: (Comment?) -> Void
    let onOpenDanmakuComposer: () -> Void
    let onNavigateBack: () -> Void

    func makeUIViewController(context: Context) -> VideoDetailRotationBridgeViewController {
        // 新路径绕过 PlaybackScene，需自己 bind runtimeSettings，
        // 否则内容区设置（诊断按钮/进度条等）取默认值。
        runtimeSettings.bind(dependencies.libraryStore)
        let systemChromeVisibility = $hidesSystemChrome
        let inlineOverlayBottomToolbarHidden = $hidesBottomToolbarForInlineOverlay
        let adaptiveStatusBarStyle = $usesAdaptiveStatusBarStyle
        let pausedCollapsedToolbarVisible = $isPausedCollapsedToolbarVisible
        let controller = VideoDetailRotationBridgeViewController(
            initialVideo: seedVideo,
            viewModel: viewModel,
            runtimeSettings: runtimeSettings,
            dependencies: dependencies,
            openVideoOwnerRoute: openVideoOwnerRoute,
            selectedContentTab: $selectedContentTab,
            sheetRoute: $sheetRoute,
            splitColumnOverlay: splitColumnOverlay,
            submitReply: submitReply,
            onShowNetworkDiagnostics: { isShowingNetworkDiagnostics = true },
            onShowFavoriteFolders: { isShowingFavoriteFolders = true },
            onShowCoinPicker: { isShowingCoinPicker = true },
            onOpenCommentComposer: onOpenCommentComposer,
            onOpenDanmakuComposer: onOpenDanmakuComposer,
            onShowDanmakuSettings: { isShowingDanmakuSettings = true },
            onPresentPlayerMoreControls: { playerViewModel, onDismiss in
                guard sheetRoute == nil else {
                    onDismiss()
                    return
                }
                sheetRoute = .moreControls(
                    VideoDetailMoreControlsSheetPresentation(
                        playerViewModel: playerViewModel,
                        onDismiss: onDismiss
                    )
                )
            },
            onDismissPlayerMoreControls: {
                guard case .some(.moreControls(let presentation)) = sheetRoute else { return }
                presentation.finish()
                sheetRoute = nil
            },
            onReply: { comment in
                guard sheetRoute == nil else { return }
                sheetRoute = .commentThread(
                    VideoDetailCommentThreadSheetPresentation(
                        rootComment: comment,
                        secondaryID: nil
                    )
                )
            },
            onReplyInThread: { rootComment, targetReply in
                guard sheetRoute == nil else { return }
                sheetRoute = .commentThread(
                    VideoDetailCommentThreadSheetPresentation(
                        rootComment: rootComment,
                        secondaryID: targetReply.id,
                        targetReply: targetReply,
                        opensDialogDirectly: VideoDetailCommentReplyDialogEligibility.canShowDialog(
                            for: targetReply,
                            rootComment: rootComment
                        )
                    )
                )
            },
            onSystemChromeVisibilityChange: { isHidden in
                systemChromeVisibility.wrappedValue = isHidden
            },
            onInlineOverlayBottomToolbarHiddenChange: { isHidden in
                DispatchQueue.main.async {
                    guard inlineOverlayBottomToolbarHidden.wrappedValue != isHidden else { return }
                    inlineOverlayBottomToolbarHidden.wrappedValue = isHidden
                }
            },
            onStatusBarCoveredBySheetChange: { isCovered in
                DispatchQueue.main.async {
                    guard adaptiveStatusBarStyle.wrappedValue != isCovered else { return }
                    adaptiveStatusBarStyle.wrappedValue = isCovered
                }
            },
            onPausedCollapsedToolbarVisibilityChange: { isVisible in
                DispatchQueue.main.async {
                    guard pausedCollapsedToolbarVisible.wrappedValue != isVisible else { return }
                    pausedCollapsedToolbarVisible.wrappedValue = isVisible
                }
            },
            collapsedHeaderBridge: collapsedHeaderBridge,
            usesTransparentNavigationBar: usesTransparentNavigationBar,
            onNavigateBack: onNavigateBack
        )
        controller.updateNavigationHistory(navigationHistory)
        return controller
    }

    func updateUIViewController(
        _ controller: VideoDetailRotationBridgeViewController,
        context _: Context
    ) {
        controller.updateNavigateBackAction(onNavigateBack)
        controller.updateSelectedContentTab($selectedContentTab)
        controller.updateSheetRoute($sheetRoute)
        controller.scheduleNavigationHistoryUpdate(navigationHistory)
    }

    static func dismantleUIViewController(
        _ uiViewController: VideoDetailRotationBridgeViewController,
        coordinator _: Void
    ) {
        uiViewController.prepareForDismantle()
    }
}
