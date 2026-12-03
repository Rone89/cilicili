import SwiftUI

extension EnvironmentValues {
    @Entry var videoDetailUsesTransparentNavigationBar = false
}

struct VideoDetailView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigationHistoryContext) private var navigationHistory
    @Environment(\.videoDetailUsesTransparentNavigationBar) private var usesTransparentNavigationBar
    let seedVideo: VideoItem
    private let playbackOptions: VideoDetailPlaybackOptions
    private let explicitInitialContentTab: VideoDetailContentTab?
    private let onRequestClose: (() -> Void)?
    private let onPopOne: (() -> Void)?

    @StateObject private var holder = VideoDetailViewModelHolder()
    @StateObject private var runtimeSettings = VideoDetailRuntimeSettingsStore()
    @State private var presentationState: VideoDetailViewPresentationState
    @State private var hasAppliedInitialDefaultTab = false
    @State private var pendingCommentAnchor: VideoCommentAnchor?
    @State private var hidesSystemChrome = false
    @State private var usesAdaptiveStatusBarStyle = false
    @State private var isPausedCollapsedToolbarVisible = false
    @State private var collapsedHeaderBridge = VideoDetailCollapsedHeaderBridge()

    init(
        seedVideo: VideoItem,
        playbackOptions: VideoDetailPlaybackOptions = VideoDetailPlaybackOptions(),
        initialCommentAnchor: VideoCommentAnchor? = nil,
        initialContentTab: VideoDetailContentTab? = nil,
        onRequestClose: (() -> Void)? = nil,
        onPopOne: (() -> Void)? = nil
    ) {
        self.seedVideo = seedVideo
        self.playbackOptions = playbackOptions
        self.explicitInitialContentTab = initialContentTab
        self.onRequestClose = onRequestClose
        self.onPopOne = onPopOne
        let resolvedInitialTab = VideoDetailViewPresentationState.resolveInitialContentTab(
            explicitTab: initialContentTab,
            initialCommentAnchor: initialCommentAnchor,
            defaultTab: LibraryStore.storedVideoDetailDefaultContentTab()
        )
        _presentationState = State(
            initialValue: VideoDetailViewPresentationState(selectedContentTab: resolvedInitialTab)
        )
        _pendingCommentAnchor = State(initialValue: initialCommentAnchor)
    }

    var body: some View {
        PlaybackDetailPageHost(
            hidesSystemChrome: $hidesSystemChrome,
            background: isPausedCollapsedToolbarVisible && !hidesSystemChrome
                ? VideoDetailTheme.background
                : .black,
            navigationBarBackgroundVisibility: isPausedCollapsedToolbarVisible && !hidesSystemChrome
                ? .automatic
                : .hidden,
            hidesBackButton: true,
            statusBarStyle: usesAdaptiveStatusBarStyle ? .default : .lightContent,
            performanceContext: .video(seedVideo),
            lifecycleActions: pageLifecycleActions
        ) {
            VideoDetailViewContent(
                seedVideo: seedVideo,
                holder: holder,
                runtimeSettings: runtimeSettings,
                selectedContentTab: $presentationState.selectedContentTab,
                sheetRoute: $presentationState.sheetRoute,
                pendingCommentAnchor: $pendingCommentAnchor,
                hidesSystemChrome: $hidesSystemChrome,
                usesAdaptiveStatusBarStyle: $usesAdaptiveStatusBarStyle,
                isPausedCollapsedToolbarVisible: $isPausedCollapsedToolbarVisible,
                isShowingDanmakuSettings: $presentationState.isShowingDanmakuSettings,
                isShowingFavoriteFolders: $presentationState.isShowingFavoriteFolders,
                isShowingCoinPicker: $presentationState.isShowingCoinPicker,
                isShowingNetworkDiagnostics: $presentationState.isShowingNetworkDiagnostics,
                collapsedHeaderBridge: collapsedHeaderBridge,
                onNavigateBack: popOneVideoLevel,
                lifecycleActions: contentLifecycleActions
            )
            .environment(\.markRelatedVideoNavigation) { video in
                #if DEBUG
                if let cid = video.cid {
                    PlayerMetricsLog.markRelatedCandidateClicked(bvid: video.bvid, cid: cid)
                }
                #endif
                holder.viewModel?.markRelatedVideoNavigation()
            }
        }
        .toolbarVisibility(
            (usesTransparentNavigationBar || isPausedCollapsedToolbarVisible) && !hidesSystemChrome
                ? .visible
                : .hidden,
            for: .navigationBar
        )
        .scrollEdgeEffectStyle(
            isPausedCollapsedToolbarVisible && !hidesSystemChrome ? .hard : nil,
            for: .top
        )
        .navigationHistoryTitle(seedVideo.title)
        .environment(\.navigationHistoryBackAction, historyBackAction)
    }

    private var historyBackAction: (() -> Void)? {
        return { popOneVideoLevel() }
    }

    private var contentLifecycleActions: VideoDetailViewContentLifecycleActions {
        VideoDetailViewContentLifecycleActions(
            configureViewModel: {
                if !hasAppliedInitialDefaultTab {
                    hasAppliedInitialDefaultTab = true
                    let resolvedTab = VideoDetailViewPresentationState.resolveInitialContentTab(
                        explicitTab: explicitInitialContentTab,
                        initialCommentAnchor: pendingCommentAnchor,
                        defaultTab: dependencies.libraryStore.videoDetailDefaultContentTab
                    )
                    if presentationState.selectedContentTab != resolvedTab {
                        presentationState.selectedContentTab = resolvedTab
                    }
                }
                viewActions.configureViewModel()
            }
        )
    }

    private var pageLifecycleActions: PlaybackDetailPageLifecycleActions {
        PlaybackDetailPageLifecycleActions(
            onAppear: {
                guard let viewModel = holder.viewModel else { return }
                Task { await viewModel.resumePlaybackAfterCoveredNavigationIfNeeded() }
            },
            onDisappear: {
                let performanceTestMediaURLs = holder.viewModel?.performanceTestMediaURLs ?? []
                holder.viewModel?.stopPlaybackForNavigation()
                guard playbackOptions == .performanceTest else { return }
                clearPerformanceTestCache(
                    bvid: seedVideo.bvid,
                    mediaURLs: performanceTestMediaURLs
                )
            }
        )
    }

    private func clearPerformanceTestCache(bvid: String, mediaURLs: Set<String>) {
        let application = UIApplication.shared
        let backgroundTaskID = application.beginBackgroundTask(withName: "cc.bili.playback-performance-test-cache")
        Task(priority: .utility) {
            await ResourceCacheCenter.clearPlaybackPerformanceTestCache(
                bvid: bvid,
                mediaURLs: mediaURLs,
                api: dependencies.api
            )
            await MainActor.run {
                guard backgroundTaskID != .invalid else { return }
                application.endBackgroundTask(backgroundTaskID)
            }
        }
    }

    private var resolvedPopOne: (() -> Void)? {
        if let onPopOne {
            return onPopOne
        }
        if let navigationHistory {
            return {
                if !navigationHistory.path.wrappedValue.isEmpty {
                    navigationHistory.popOne()
                } else {
                    dismiss()
                }
            }
        }
        return nil
    }

    private var viewActions: VideoDetailViewActions {
        VideoDetailViewActionsBuilder(
            seedVideo: seedVideo,
            playbackOptions: playbackOptions,
            dependencies: dependencies,
            holder: holder,
            dismiss: dismiss,
            onRequestClose: onRequestClose,
            onPopOne: resolvedPopOne
        )
        .actions
    }

    private func dismissVideoDetail() {
        viewActions.dismissVideoDetail(presentationState: $presentationState)
    }

    private func popOneVideoLevel() {
        viewActions.popOneVideoLevel(presentationState: $presentationState)
    }
}
