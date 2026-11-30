import SwiftUI

struct VideoDetailViewContentResolver: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var libraryStore: LibraryStore
    @EnvironmentObject private var sessionStore: SessionStore
    let seedVideo: VideoItem
    @ObservedObject var runtimeSettings: VideoDetailRuntimeSettingsStore
    @ObservedObject var viewModel: VideoDetailViewModel
    @Binding var selectedContentTab: VideoDetailContentTab
    @Binding var sheetRoute: VideoDetailSheetRoute?
    @Binding var pendingCommentAnchor: VideoCommentAnchor?
    @Binding var hidesSystemChrome: Bool
    @Binding var hidesBottomToolbarForInlineOverlay: Bool
    @Binding var usesAdaptiveStatusBarStyle: Bool
    @Binding var isPausedCollapsedToolbarVisible: Bool
    @Binding var isShowingDanmakuSettings: Bool
    @Binding var isShowingFavoriteFolders: Bool
    @Binding var isShowingCoinPicker: Bool
    @Binding var isShowingNetworkDiagnostics: Bool
    let collapsedHeaderBridge: VideoDetailCollapsedHeaderBridge
    let danmakuComposerRequestID: Int
    let onNavigateBack: () -> Void
    @State private var commentComposerTarget: DynamicCommentComposerTarget?
    @State private var danmakuComposerTarget: VideoDetailDanmakuComposerTarget?
    @State private var danmakuBlockedAlertMessage: String?
    @State private var danmakuToastMessage: String?
    @State private var danmakuToastTask: Task<Void, Never>?
    @StateObject private var commentComposerDrafts = RichCommentDraftStore()
    @StateObject private var splitColumnOverlay = VideoDetailSplitColumnOverlayController()

    var body: some View {
        VideoDetailShellRepresentable(
            seedVideo: seedVideo,
            viewModel: viewModel,
            runtimeSettings: runtimeSettings,
            selectedContentTab: $selectedContentTab,
            sheetRoute: $sheetRoute,
            hidesSystemChrome: $hidesSystemChrome,
            hidesBottomToolbarForInlineOverlay: $hidesBottomToolbarForInlineOverlay,
            usesAdaptiveStatusBarStyle: $usesAdaptiveStatusBarStyle,
            isPausedCollapsedToolbarVisible: $isPausedCollapsedToolbarVisible,
            isShowingDanmakuSettings: $isShowingDanmakuSettings,
            isShowingFavoriteFolders: $isShowingFavoriteFolders,
            isShowingCoinPicker: $isShowingCoinPicker,
            isShowingNetworkDiagnostics: $isShowingNetworkDiagnostics,
            collapsedHeaderBridge: collapsedHeaderBridge,
            splitColumnOverlay: splitColumnOverlay,
            submitReply: videoCommentSubmitAction,
            onOpenCommentComposer: openCommentComposer(for:),
            onOpenDanmakuComposer: openDanmakuComposer,
            onNavigateBack: onNavigateBack
        )
        .ignoresSafeArea()
        .onChange(of: danmakuComposerRequestID) { _, _ in
            openDanmakuComposer()
        }
        .onChange(of: viewModel.transientFeedbackToast) { _, toast in
            guard let toast else { return }
            showDanmakuToast(toast.message)
        }
        .overlay(alignment: .top) {
            if let danmakuToastMessage {
                Text(danmakuToastMessage)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .biliGlassEffect(interactive: false, in: Capsule())
                    .padding(.top, 58)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("video.detail.danmaku.toast")
            }
        }
        .animation(.snappy(duration: 0.22), value: danmakuToastMessage)
        .alert(
            "无法发送弹幕",
            isPresented: Binding(
                get: { danmakuBlockedAlertMessage != nil },
                set: { if !$0 { danmakuBlockedAlertMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) {
                danmakuBlockedAlertMessage = nil
            }
        } message: {
            Text(danmakuBlockedAlertMessage ?? "")
        }
        .videoDetailSheets(
            viewModel: viewModel,
            libraryStore: dependencies.libraryStore,
            splitColumnOverlay: splitColumnOverlay,
            sheetState: VideoDetailSheetState(
                route: $sheetRoute,
                isShowingFavoriteFolders: $isShowingFavoriteFolders,
                isShowingCoinPicker: $isShowingCoinPicker,
                isShowingDanmakuSettings: $isShowingDanmakuSettings,
                isShowingNetworkDiagnostics: $isShowingNetworkDiagnostics
            ),
            submitReply: videoCommentSubmitAction,
            submitReplyWithMetadata: videoCommentSubmitWithMetadataAction
        )
        .commentActionModals(
            coordinator: viewModel.commentActionCoordinator,
            libraryStore: dependencies.libraryStore,
            onToast: showDanmakuToast
        )
        .background {
            ZStack {
                RichCommentComposerPresenter(
                    target: $commentComposerTarget,
                    draft: commentComposerDraftBinding,
                    api: dependencies.api,
                    horizontalPadding: dependencies.libraryStore.standardPageHorizontalInset,
                    contentTarget: CommentLikeTarget(
                        oid: viewModel.commentTarget?.oid, type: viewModel.commentTarget?.type, referer: ""
                    ),
                    extras: viewModel.makeRichCommentComposerExtras(),
                    submit: { target, message, pictures in
                        try await submitComment(
                            target: target,
                            message: message,
                            pictures: pictures,
                            metadata: .empty
                        )
                    },
                    submitWithMetadata: { target, message, pictures, metadata in
                        try await submitComment(
                            target: target,
                            message: message,
                            pictures: pictures,
                            metadata: metadata
                        )
                    }
                )

                VideoDetailDanmakuComposerPresenter(
                    target: $danmakuComposerTarget,
                    style: danmakuSendStyleBinding,
                    initialDraft: viewModel.danmakuDraft(for: danmakuComposerTarget?.cid ?? viewModel.selectedCID),
                    isVIPAccount: sessionStore.isInteractionAccountVIP,
                    isLoggedIn: sessionStore.isLoggedIn,
                    horizontalPadding: dependencies.libraryStore.standardPageHorizontalInset,
                    onDraftChange: { text in
                        viewModel.updateDanmakuDraft(text, for: danmakuComposerTarget?.cid ?? viewModel.selectedCID)
                    },
                    onSubmit: { message, style in
                        let progress = danmakuComposerTarget?.progressMilliseconds
                            ?? max(0, Int(((viewModel.stablePlayerViewModel?.currentTime ?? 0) * 1_000).rounded()))
                        _ = try await viewModel.sendVideoDanmaku(
                            message: message,
                            progressMilliseconds: progress,
                            style: style
                        )
                    },
                    onDismiss: handleDanmakuComposerDismiss
                )
            }
            .environment(\.videoDetailSplitColumnOverlay, splitColumnOverlay)
            .allowsHitTesting(false)
        }
        .onDisappear {
            danmakuToastTask?.cancel()
            danmakuToastTask = nil
        }
        .task(id: "\(viewModel.detail.aid ?? 0)-\(libraryStore.accountFavoriteChangeRevision)-\(sessionStore.interactionAccountCredentialVersion)-\(sessionStore.accountConfigurationVersion)") {
            await viewModel.loadFavoriteFoldersForCurrentVideo(forceRefresh: true)
        }
        .task(id: commentAnchorTaskID) {
            await presentPendingCommentIfPossible()
        }
    }

    private var danmakuSendStyleBinding: Binding<DanmakuSendStylePreference> {
        Binding(
            get: { libraryStore.danmakuSendStyle },
            set: { libraryStore.setDanmakuSendStyle($0) }
        )
    }

    private func openDanmakuComposer() {
        guard danmakuComposerTarget == nil else { return }
        guard !viewModel.isVideoListenModeEnabled else { return }
        guard let cid = viewModel.selectedCID, cid > 0, !viewModel.detail.bvid.isEmpty else { return }
        if viewModel.isDanmakuClosedByOwner {
            danmakuBlockedAlertMessage = "UP 主已关闭弹幕"
            return
        }
        let player = viewModel.stablePlayerViewModel
        let wasPlaying = player?.isPlaying == true
        let progressMilliseconds = max(0, Int(((player?.currentTime ?? 0) * 1_000).rounded()))
        if wasPlaying {
            player?.pause()
        }
        danmakuComposerTarget = VideoDetailDanmakuComposerTarget(
            cid: cid,
            bvid: viewModel.detail.bvid,
            progressMilliseconds: progressMilliseconds,
            wasPlayingBeforeOpen: wasPlaying
        )
    }

    private func handleDanmakuComposerDismiss(
        _ dismissedTarget: VideoDetailDanmakuComposerTarget,
        didSend: Bool
    ) {
        if dismissedTarget.wasPlayingBeforeOpen {
            viewModel.stablePlayerViewModel?.play()
        }
        if didSend {
            let isLandscape = UIScreen.main.bounds.width > UIScreen.main.bounds.height
            let message = (!isLandscape && libraryStore.danmakuSettings.hidesInPortrait)
                ? "弹幕已发送（竖屏已开启隐藏弹幕）"
                : "弹幕已发送"
            showDanmakuToast(message)
        }
    }

    private func showDanmakuToast(_ message: String) {
        danmakuToastTask?.cancel()
        danmakuToastMessage = message
        danmakuToastTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(2_200))
            guard !Task.isCancelled else { return }
            danmakuToastMessage = nil
            danmakuToastTask = nil
        }
    }

    private func openCommentComposer(for comment: Comment?) {
        guard viewModel.commentTarget != nil else { return }
        if let control = viewModel.commentListState.subjectControl, control.inputDisable {
            showDanmakuToast(control.rootText ?? "当前评论区暂不支持发表评论")
            return
        }
        commentComposerTarget = comment.map { .reply(root: $0, parent: $0) } ?? .dynamic
    }

    private var videoCommentSubmitAction:
        (
            DynamicCommentComposerTarget,
            String,
            [DynamicCommentImage]?
        ) async throws -> Void
    {
        { target, message, pictures in
            try await submitComment(target: target, message: message, pictures: pictures, metadata: .empty)
        }
    }

    private var videoCommentSubmitWithMetadataAction:
        (
            DynamicCommentComposerTarget,
            String,
            [DynamicCommentImage]?,
            RichCommentSubmissionMetadata
        ) async throws -> Void
    {
        { target, message, pictures, metadata in
            try await submitComment(target: target, message: message, pictures: pictures, metadata: metadata)
        }
    }

    private func commentComposerDraftBinding(
        for target: DynamicCommentComposerTarget
    ) -> Binding<RichCommentDraft> {
        commentComposerDrafts.binding(for: target)
    }

    private func submitComment(
        target composerTarget: DynamicCommentComposerTarget,
        message: String,
        pictures: [DynamicCommentImage]?,
        metadata: RichCommentSubmissionMetadata
    ) async throws {
        try await viewModel.submitCommentDraft(
            target: composerTarget,
            message: message,
            pictures: pictures,
            metadata: metadata
        )
    }

    private var commentAnchorTaskID: String {
        guard let pendingCommentAnchor else { return "none" }
        return [
            String(pendingCommentAnchor.rootID),
            pendingCommentAnchor.secondaryID.map(String.init) ?? "-",
            viewModel.commentTarget?.contextKey ?? "pending-detail",
        ].joined(separator: "|")
    }

    @MainActor
    private func presentPendingCommentIfPossible() async {
        guard let pendingCommentAnchor,
            viewModel.commentTarget != nil
        else {
            return
        }

        let anchor = pendingCommentAnchor
        let loadedThread = await viewModel.loadCommentRoot(for: anchor)
        guard !Task.isCancelled,
            self.pendingCommentAnchor == anchor
        else {
            return
        }

        self.pendingCommentAnchor = nil
        selectedContentTab = .comments
        guard let loadedThread else { return }
        sheetRoute = .commentThread(
            VideoDetailCommentThreadSheetPresentation(
                rootComment: loadedThread.rootComment,
                secondaryID: loadedThread.focusedReplyID
            )
        )
    }
}

struct VideoDetailInitialContentResolver: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.videoDetailUsesTransparentNavigationBar) private var usesTransparentNavigationBar
    let seedVideo: VideoItem
    @Binding var selectedContentTab: VideoDetailContentTab
    let runtimeSettings: VideoDetailRuntimeSettingsSnapshot
    let lifecycleActions: VideoDetailViewContentLifecycleActions

    var body: some View {
        initialContent
            .playbackUnderTransparentNavigationBar(usesTransparentNavigationBar)
            .task { lifecycleActions.configureInitialViewModelIfNeeded() }
    }

    private var initialContent: some View {
        VideoDetailInitialContent(
            seedVideo: seedVideo,
            selectedContentTab: $selectedContentTab,
            runtimeSettings: runtimeSettings
        )
        .environment(
            \.videoDetailStandardHorizontalInset,
            dependencies.libraryStore.standardPageHorizontalInset
        )
        .environment(
            \.videoDetailActionButtonStyle,
            dependencies.libraryStore.videoDetailActionButtonStyle
        )
    }
}
