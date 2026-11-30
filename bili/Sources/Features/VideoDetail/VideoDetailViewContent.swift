import SwiftUI

struct VideoDetailViewContent: View {
    @State private var danmakuComposerRequestID = 0
    @State private var hidesBottomToolbarForInlineOverlay = false
    let seedVideo: VideoItem
    @ObservedObject var holder: VideoDetailViewModelHolder
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
    @Binding var pendingCommentAnchor: VideoCommentAnchor?
    @Binding var hidesSystemChrome: Bool
    @Binding var usesAdaptiveStatusBarStyle: Bool
    @Binding var isPausedCollapsedToolbarVisible: Bool
    @Binding var isShowingDanmakuSettings: Bool
    @Binding var isShowingFavoriteFolders: Bool
    @Binding var isShowingCoinPicker: Bool
    @Binding var isShowingNetworkDiagnostics: Bool
    let collapsedHeaderBridge: VideoDetailCollapsedHeaderBridge
    let onNavigateBack: () -> Void
    let lifecycleActions: VideoDetailViewContentLifecycleActions

    var body: some View {
        PlaybackDetailLoadedStatePage(
            holder.viewModel,
            performanceContext: .video(seedVideo)
        ) { viewModel in
            VideoDetailViewContentResolver(
                seedVideo: seedVideo,
                runtimeSettings: runtimeSettings,
                viewModel: viewModel,
                selectedContentTab: $selectedContentTab,
                sheetRoute: $sheetRoute,
                pendingCommentAnchor: $pendingCommentAnchor,
                hidesSystemChrome: $hidesSystemChrome,
                hidesBottomToolbarForInlineOverlay: $hidesBottomToolbarForInlineOverlay,
                usesAdaptiveStatusBarStyle: $usesAdaptiveStatusBarStyle,
                isPausedCollapsedToolbarVisible: $isPausedCollapsedToolbarVisible,
                isShowingDanmakuSettings: $isShowingDanmakuSettings,
                isShowingFavoriteFolders: $isShowingFavoriteFolders,
                isShowingCoinPicker: $isShowingCoinPicker,
                isShowingNetworkDiagnostics: $isShowingNetworkDiagnostics,
                collapsedHeaderBridge: collapsedHeaderBridge,
                danmakuComposerRequestID: danmakuComposerRequestID,
                onNavigateBack: onNavigateBack
            )
        } initialContent: {
            VideoDetailInitialContentResolver(
                seedVideo: seedVideo,
                selectedContentTab: $selectedContentTab,
                runtimeSettings: runtimeSettings.snapshot,
                lifecycleActions: lifecycleActions
            )
        }
        .environment(\.videoDetailHasOuterBottomBar, true)
        .modifier(VideoDetailBottomToolbarModifier(
            isHidden: hidesSystemChrome || hidesBottomToolbarForInlineOverlay,
            isPausedCollapsedToolbarVisible: isPausedCollapsedToolbarVisible && !hidesSystemChrome,
            selection: $selectedContentTab,
            onOpenDanmakuComposer: { danmakuComposerRequestID += 1 },
            collapsedToolbarTitleStore: holder.viewModel?.descriptionRenderStore,
            collapsedToolbarFallbackTitle: seedVideo.title,
            onResumeFromCollapsedToolbar: {
                collapsedHeaderBridge.onResumePlayback?()
            },
            onExpandFromCollapsedToolbar: {
                collapsedHeaderBridge.onExpandPausedPlayer?()
            }
        ))
        .environment(\.navigationHistoryBackAction, onNavigateBack)
    }
}
