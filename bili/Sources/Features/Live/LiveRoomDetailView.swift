import Combine
import SwiftUI
import UIKit

struct LiveRoomDetailView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let seedRoom: LiveRoom
    var usesTransparentNavigationBar = false
    @StateObject private var holder = LiveRoomViewModelHolder()
    @State private var hidesSystemChrome = false
    @State private var isShowingPortraitPlaybackSettings = false
    @State private var isShowingPortraitCast = false
    @State private var danmakuComposerTarget: VideoDetailDanmakuComposerTarget?
    @State private var videoSheetContext: AppVideoSheetContext = .defaultCompact
    @State private var activeFeedbackNotice: LiveRoomFeedbackNotice?
    @State private var feedbackNoticeTask: Task<Void, Never>?
    @State private var localNoticeSequence = -1
    var body: some View {
        PlaybackDetailPageHost(
            hidesSystemChrome: $hidesSystemChrome, background: .black, hidesBackButton: true,
            statusBarStyle: .lightContent, performanceContext: .live(seedRoom), lifecycleActions: pageLifecycleActions
        ) {
            PlaybackDetailLoadedStatePage(holder.viewModel, performanceContext: .live(seedRoom)) { viewModel in
                LiveRoomShellRepresentable(
                    viewModel: viewModel, usesTransparentNavigationBar: usesTransparentNavigationBar,
                    hidesSystemChrome: $hidesSystemChrome,
                    onVideoSheetContextChange: { nextContext in
                        if videoSheetContext != nextContext { videoSheetContext = nextContext }
                    }).ignoresSafeArea()
            } initialContent: {
                LiveRoomInitialPlaceholder(room: seedRoom).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(.container, edges: .trailing)
                    .playbackUnderTransparentNavigationBar(usesTransparentNavigationBar)
            }
        }.toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    _ = performMiniPlayerHandoffIfNeeded(force: false)
                    dismiss()
                } label: {
                    Label("返回", systemImage: "chevron.backward")
                }.tint(.primary).accessibilityLabel("返回").accessibilityIdentifier("ui.live.back")
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            if let viewModel = holder.viewModel {
                LiveRoomToolbarQuickActions(viewModel: viewModel)
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    LiveRoomToolbarSendDanmakuAction {
                        openDanmakuComposer(for: viewModel)
                    }
                }.sharedBackgroundVisibility(.automatic)
            }
        }.environment(\.appVideoSheetContext, videoSheetContext)
            .toolbarBackground(.automatic, for: .bottomBar)
            .toolbarVisibility(hidesSystemChrome ? .hidden : .visible, for: .bottomBar)
            .toolbarVisibility(usesTransparentNavigationBar && !hidesSystemChrome ? .visible : .hidden,
                for: .navigationBar)
            .task(id: seedRoom.id) { configureAndStartPlaybackIfNeeded() }
            .onChange(of: holder.viewModel?.isShowingPortraitPlaybackSettings ?? false, initial: true) { _, isShowing in
                if isShowingPortraitPlaybackSettings != isShowing { isShowingPortraitPlaybackSettings = isShowing }
            }.onChange(of: isShowingPortraitPlaybackSettings) { _, isShowing in
                if let viewModel = holder.viewModel, viewModel.isShowingPortraitPlaybackSettings != isShowing {
                    viewModel.isShowingPortraitPlaybackSettings = isShowing
                }
                if !isShowing {
                    guard let viewModel = holder.viewModel, viewModel.pendingInAppMiniPlayerAfterSettingsDismiss else {
                        return
                    }
                    viewModel.pendingInAppMiniPlayerAfterSettingsDismiss = false
                    viewModel.requestInAppMiniPlayer()
                }
            }.appFullWidthVideoSheet(
                isPresented: $isShowingPortraitPlaybackSettings,
                context: videoSheetContext,
                kind: .mediumOrLarge,
                anchorsToSplitCommentsColumn: true
            ) {
                if let viewModel = holder.viewModel {
                    LiveRoomPortraitPlaybackSettings(viewModel: viewModel).softTopScrollEdgeContainer()
                }
            }.onChange(of: holder.viewModel?.isShowingPortraitCast ?? false, initial: true) { _, isShowing in
                if isShowingPortraitCast != isShowing { isShowingPortraitCast = isShowing }
            }.onChange(of: isShowingPortraitCast) { _, isShowing in
                if let viewModel = holder.viewModel, viewModel.isShowingPortraitCast != isShowing {
                    viewModel.isShowingPortraitCast = isShowing
                }
            }.appPlayerCastVideoSheet(
                isPresented: $isShowingPortraitCast,
                context: videoSheetContext
            ) {
                if let viewModel = holder.viewModel {
                    PlayerCastSheet(
                        request: .liveRoom(
                            viewModel: viewModel,
                            onHostCastExitNotice: { message in
                                showCastExitNotice(message)
                            }
                        ),
                        onClose: { isShowingPortraitCast = false }
                    )
                }
            }.onChange(of: holder.viewModel?.feedbackNotice) { _, nextNotice in
                guard let nextNotice else { return }
                presentFeedbackNotice(nextNotice, minimumDurationSeconds: nil)
            }.overlay(alignment: .top) {
                if let activeFeedbackNotice {
                    Button {
                        dismissFeedbackNotice()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: activeFeedbackNotice.systemImage)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text(activeFeedbackNotice.message)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                                .lineLimit(3)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .frame(minHeight: 40)
                        .biliGlassEffect(interactive: false, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .padding(.top, 10)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .accessibilityLabel(activeFeedbackNotice.message)
                    .accessibilityHint("轻点关闭提示")
                    .accessibilityIdentifier("live.room.feedbackNotice")
                }
            }.animation(reduceMotion ? nil : .snappy(duration: 0.22), value: activeFeedbackNotice).background {
                ZStack {
                    LiveRoomNavigationExitObserver(onConfirmedNavigationExit: {
                        feedbackNoticeTask?.cancel()
                        feedbackNoticeTask = nil
                        danmakuComposerTarget = nil
                        _ = performMiniPlayerHandoffIfNeeded(force: false)
                    }).frame(width: 0, height: 0).allowsHitTesting(false)
                    if let viewModel = holder.viewModel {
                        VideoDetailDanmakuComposerPresenter(
                            target: $danmakuComposerTarget,
                            style: Binding(
                                get: { dependencies.libraryStore.danmakuSendStyle },
                                set: { dependencies.libraryStore.setDanmakuSendStyle($0) }
                            ),
                            initialDraft: viewModel.liveDanmakuDraft,
                            isVIPAccount: dependencies.sessionStore.isInteractionAccountVIP,
                            isLoggedIn: dependencies.sessionStore.isLoggedIn,
                            horizontalPadding: dependencies.libraryStore.standardPageHorizontalInset,
                            onDraftChange: { viewModel.liveDanmakuDraft = $0 },
                            onSubmit: { message, style in
                                try await viewModel.sendLiveDanmaku(message: message, style: style)
                            },
                            onDismiss: { _, _ in }
                        )
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                    }
                }
            }
    }
    private func openDanmakuComposer(for viewModel: LiveRoomViewModel) {
        let resolvedRoomID = max(viewModel.roomID, seedRoom.roomID)
        danmakuComposerTarget = VideoDetailDanmakuComposerTarget(
            cid: resolvedRoomID,
            bvid: "LIVE-\(resolvedRoomID)",
            progressMilliseconds: Int(Date().timeIntervalSince1970) % 10_000,
            wasPlayingBeforeOpen: false
        )
    }
    private func showCastExitNotice(_ message: String) {
        localNoticeSequence -= 1
        let notice = LiveRoomFeedbackNotice(
            id: localNoticeSequence,
            message: message,
            systemImage: "airplayvideo"
        )
        presentFeedbackNotice(notice, minimumDurationSeconds: 4.0)
    }
    private func presentFeedbackNotice(_ notice: LiveRoomFeedbackNotice, minimumDurationSeconds: Double?) {
        feedbackNoticeTask?.cancel()
        activeFeedbackNotice = notice
        AccessibilityNotification.Announcement(notice.message).post()
        let baseDuration = PlaybackSettingsLayoutPolicy.toastDurationSeconds(
            isVoiceOverRunning: UIAccessibility.isVoiceOverRunning,
            isSwitchControlRunning: UIAccessibility.isSwitchControlRunning)
        let duration = max(baseDuration, minimumDurationSeconds ?? 0)
        feedbackNoticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            dismissFeedbackNotice()
        }
    }
    private func dismissFeedbackNotice() {
        feedbackNoticeTask?.cancel()
        feedbackNoticeTask = nil
        if reduceMotion {
            activeFeedbackNotice = nil
        } else {
            withAnimation(.snappy(duration: 0.2)) { activeFeedbackNotice = nil }
        }
    }
    private var pageLifecycleActions: PlaybackDetailPageLifecycleActions {
        PlaybackDetailPageLifecycleActions(
            onAppear: { holder.viewModel?.resumePlaybackAfterCoveredNavigationIfNeeded() },
            onScenePhaseChanged: { phase in
                guard let viewModel = holder.viewModel else { return }
                switch phase {
                case .active: viewModel.resumeLiveDanmakuIfNeeded()
                case .background: viewModel.suspendLiveDanmaku()
                default: break
                }
            }, onDisappear: {
                if !holder.transferredToMiniPlayer, !holder.transferToMiniPlayerIfPossible(
                        room: seedRoom, api: dependencies.api, libraryStore: dependencies.libraryStore)
                { holder.viewModel?.stopPlaybackForNavigation() }
            })
    }
    private func configureAndStartPlaybackIfNeeded() {
        holder.configure(room: seedRoom, api: dependencies.api, libraryStore: dependencies.libraryStore)
        holder.viewModel?.onRequestInAppMiniPlayer = {
            let exitFullscreen = holder.viewModel?.onRequestExitFullscreenForListenMode
            holder.requestInAppMiniPlayerOnExit = true
            _ = performMiniPlayerHandoffIfNeeded(force: true)
            exitFullscreen?()
            AppOrientationLock.restorePortrait()
            dismiss()
        }
        holder.viewModel?.resumePlaybackAfterCoveredNavigationIfNeeded()
    }
    @discardableResult private func performMiniPlayerHandoffIfNeeded(force: Bool) -> Bool {
        if holder.transferredToMiniPlayer { return true }
        return holder.transferToMiniPlayerIfPossible(
            room: seedRoom, api: dependencies.api, libraryStore: dependencies.libraryStore, force: force)
    }
}

struct LiveRoomShellRepresentable: UIViewControllerRepresentable {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    @Environment(\.navigationHistoryContext) private var navigationHistory
    let viewModel: LiveRoomViewModel
    let usesTransparentNavigationBar: Bool
    @Binding var hidesSystemChrome: Bool
    var onVideoSheetContextChange: (AppVideoSheetContext) -> Void = { _ in }
    func makeUIViewController(context _: Context) -> LiveRoomShellViewController {
        let chromeVisibility = $hidesSystemChrome
        return LiveRoomShellViewController(viewModel: viewModel, dependencies: dependencies,
            usesTransparentNavigationBar: usesTransparentNavigationBar,
            onSystemChromeVisibilityChange: { isHidden in
                DispatchQueue.main.async {
                    if chromeVisibility.wrappedValue != isHidden {
                        chromeVisibility.wrappedValue = isHidden
                    }
                }
            },
            onOpenAnchorProfile: { owner in
                if let openVideoOwnerRoute {
                    openVideoOwnerRoute(owner)
                } else { navigationHistory?.path.wrappedValue.append(owner) }
            },
            onVideoSheetContextChange: onVideoSheetContextChange)
    }
    func updateUIViewController(_: LiveRoomShellViewController, context _: Context) {}
    static func dismantleUIViewController(_ controller: LiveRoomShellViewController, coordinator _: Void) {
        controller.dismantleSurfaceHostIfNeeded()
        controller.restoreNavigationBarInteraction()
    }
}

struct LiveRoomInitialPlaceholder: View {
    let room: LiveRoom
    var body: some View {
        GeometryReader { proxy in
            let hidesStatusBarBackdrop = AdaptiveLayoutPolicy.hidesPlaybackStatusBarOnDuoFoldedCover(
                containerSize: proxy.size,
                safeAreaInsets: proxy.safeAreaInsets
            )
            LivePlayerLoadingPlaceholder(
                title: room.title.nilIfEmpty ?? "正在进入直播间", subtitle: room.uname.nilIfEmpty ?? "准备直播信息"
            ).frame(maxWidth: .infinity).aspectRatio(16 / 9, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(VideoDetailTheme.background)
                .overlay(alignment: .top) {
                    VideoDetailStatusBarBackdrop(isHidden: hidesStatusBarBackdrop)
                }
        }
    }
}

struct LivePlayerLoadingPlaceholder: View {
    let title, subtitle: String
    var body: some View {
        ZStack {
            Color.black
            DelayedLoadingContent {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    VStack(spacing: 4) {
                        Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1).minimumScaleFactor(0.82)
                        Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1).minimumScaleFactor(0.78)
                    }.padding(.horizontal, 24)
                }
            }
        }
    }
}

struct LivePlayerOfflinePlaceholder: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    let title: String
    let anchorName: String
    let coverURL: URL?
    let liveTimeText: String?
    let onRefresh: () -> Void
    let onOpenAnchorProfile: (() -> Void)?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.08, green: 0.09, blue: 0.13), Color(red: 0.04, green: 0.05, blue: 0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                if !reduceTransparency, let coverURL {
                    CachedRemoteImage(url: coverURL, targetPixelSize: 320, animatesAppearance: false) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.clear
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .blur(radius: 24)
                    .opacity(0.36)
                }
                Color.black.opacity(reduceTransparency ? 0.65 : 0.45)

                VStack(spacing: 10) {
                    LiveRoomStatusBadge(isLive: false, style: .onMedia)
                    Text(anchorName.isEmpty ? "主播暂未开播" : "\(anchorName) 暂未开播")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                        .padding(.horizontal, 24)
                    if let subtitle = offlineSubtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.76))
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 28)
                    }
                    HStack(spacing: 10) {
                        Button {
                            Haptics.light()
                            onRefresh()
                        } label: {
                            Label("刷新状态", systemImage: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 34)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(.white)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())

                        if let onOpenAnchorProfile {
                            Button {
                                Haptics.light()
                                onOpenAnchorProfile()
                            } label: {
                                Label("访问主页", systemImage: "person.crop.circle")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .frame(minHeight: 34)
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .tint(appTintFillColor)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                    }
                }
                .padding(.vertical, 12)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .onAppear { AccessibilityNotification.Announcement("主播当前未开播").post() }
    }

    private var offlineSubtitle: String? {
        if let liveTimeText, !liveTimeText.isEmpty, liveTimeText != "0000-00-00 00:00:00" {
            return "上次开播：\(liveTimeText)"
        }
        return title.nilIfEmpty
    }
}

struct LivePlayerFailurePlaceholder: View {
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    let message: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("直播加载失败").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.95))
            Text(message).font(.footnote).foregroundStyle(.white.opacity(0.82)).multilineTextAlignment(.center)
                .lineLimit(3).padding(.horizontal, 28)
            Button {
                Haptics.light()
                retry()
            } label: {
                Label("重试", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).frame(minHeight: 36)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.regular).tint(appTintFillColor)
                .frame(minHeight: 44).contentShape(Rectangle())
        }.onAppear { AccessibilityNotification.Announcement("直播加载失败").post() }
    }
}

@MainActor final class LiveRoomViewModelHolder: ObservableObject {
    @Published var viewModel: LiveRoomViewModel?
    private var cancellable: AnyCancellable?
    private var cleanupPlayback: (@Sendable () -> Void)?
    private var lastSnapshot: LiveRoomToolbarSnapshot?
    private(set) var transferredToMiniPlayer = false
    var requestInAppMiniPlayerOnExit = false
    var surfacePlacementProvider: (() -> (frameInWindow: CGRect?, window: UIWindow?))?
    var surfaceTransferPrepareHandler: (() -> Void)?
    func configure(room: LiveRoom, api: BiliAPIClient, libraryStore: LibraryStore) {
        guard viewModel == nil else { return }
        let retainedSession = SystemMiniPlayerCoordinator.shared.claimLiveSessionIfMatching(roomID: room.roomID)
        let viewModel = LiveRoomViewModel(seedRoom: room, api: api, libraryStore: libraryStore)
        if let retainedSession {
            viewModel.adoptRetainedPlayerViewModel(
                retainedSession.playerViewModel, isRestoringUserInterface: retainedSession.isRestoringUserInterface)
        }
        self.viewModel = viewModel
        cleanupPlayback = { [weak self, viewModel] in
            Task { @MainActor [weak self, viewModel] in
                guard self?.transferredToMiniPlayer != true else { return }
                viewModel.stopPlaybackForNavigation()
            }
        }
        lastSnapshot = LiveRoomToolbarSnapshot(viewModel)
        cancellable = viewModel.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self, weak viewModel] in
                guard let self, let viewModel else { return }
                let snapshot = LiveRoomToolbarSnapshot(viewModel)
                guard snapshot != self.lastSnapshot else { return }
                self.lastSnapshot = snapshot
                self.objectWillChange.send()
            }
        }
    }
    func transferToMiniPlayerIfPossible(
        room: LiveRoom, api: BiliAPIClient, libraryStore: LibraryStore, force: Bool = false,
        preferredFrameInWindow: CGRect? = nil, preferredWindow: UIWindow? = nil) -> Bool {
        guard !transferredToMiniPlayer,
            force || requestInAppMiniPlayerOnExit || libraryStore.autoPictureInPictureOnExitEnabled, let viewModel,
            let playerViewModel = viewModel.playerViewModel else { return false }
        if force, playerViewModel.playbackContentMode == .video, !playerViewModel.isPlaying { playerViewModel.play() }
        guard SystemMiniPlayerCoordinator.shared.canStartMiniPlayer(for: playerViewModel) else { return false }
        let placeholderVideo = VideoItem(
            bvid: "LIVE-\(room.roomID)", aid: nil, title: viewModel.title.isEmpty ? room.title : viewModel.title,
            pic: room.cover, desc: nil, duration: nil, pubdate: nil, owner: viewModel.anchorOwner, stat: nil, cid: nil,
            pages: nil, dimension: nil, isChargingExclusive: false)
        let session = SystemMiniPlayerCoordinator.RetainedSession(
            video: placeholderVideo, selectedCID: nil, playVariants: [], selectedPlayVariant: nil,
            currentPlayURLData: nil, isDanmakuEnabled: viewModel.isDanmakuEnabled, hasResolvedDetailMetadata: true,
            stablePlayerIdentity: "live-\(room.roomID)", playerViewModel: playerViewModel,
            recordsPlaybackHistory: false, api: api, libraryStore: libraryStore, liveRoom: room)
        let placement = (preferredFrameInWindow == nil && preferredWindow == nil)
            ? (surfacePlacementProvider?() ?? viewModel.surfaceWindowPlacementProvider?()) : nil
        surfaceTransferPrepareHandler?()
        viewModel.prepareForSystemMiniPlayerTransfer()
        guard SystemMiniPlayerCoordinator.shared.beginMiniPlayer(
                with: session, preferredFrameInWindow: preferredFrameInWindow ?? placement?.frameInWindow,
                preferredWindow: preferredWindow ?? placement?.window) else {
            viewModel.didTransferToSystemMiniPlayer = false
            return false
        }
        if force, playerViewModel.playbackContentMode == .video, !playerViewModel.isPlaying { playerViewModel.play() }
        transferredToMiniPlayer = true
        surfacePlacementProvider = nil
        surfaceTransferPrepareHandler = nil
        viewModel.detachPlaybackForMiniPlayerTransfer()
        return true
    }
    deinit { cleanupPlayback?() }
}

private struct LiveRoomToolbarSnapshot: Equatable {
    let roomID: Int
    let title: String
    let anchorOwner: VideoOwner
    let liveTimeText: String?
    let isLive, isFollowingAnchor, isMutatingAnchorFollow: Bool
    let anchorUIDForFollow: Int?
    let isShowingPortraitPlaybackSettings: Bool
    let isShowingPortraitCast: Bool
    let feedbackNoticeID: Int?
    init(_ viewModel: LiveRoomViewModel) {
        roomID = viewModel.roomID
        title = viewModel.title
        anchorOwner = viewModel.anchorOwner
        liveTimeText = viewModel.liveTimeText
        isLive = viewModel.isLive
        isFollowingAnchor = viewModel.isFollowingAnchor
        isMutatingAnchorFollow = viewModel.isMutatingAnchorFollow
        anchorUIDForFollow = viewModel.anchorUIDForFollow
        isShowingPortraitPlaybackSettings = viewModel.isShowingPortraitPlaybackSettings
        isShowingPortraitCast = viewModel.isShowingPortraitCast
        feedbackNoticeID = viewModel.feedbackNotice?.id
    }
}

private struct LiveRoomNavigationExitObserver: UIViewControllerRepresentable {
    let onConfirmedNavigationExit: () -> Void
    func makeUIViewController(context: Context) -> ObserverViewController {
        ObserverViewController(onConfirmedNavigationExit: onConfirmedNavigationExit)
    }
    func updateUIViewController(_ uiViewController: ObserverViewController, context: Context) {
        uiViewController.onConfirmedNavigationExit = onConfirmedNavigationExit
    }
    final class ObserverViewController: UIViewController {
        var onConfirmedNavigationExit: () -> Void
        init(onConfirmedNavigationExit: @escaping () -> Void) {
            self.onConfirmedNavigationExit = onConfirmedNavigationExit
            super.init(nibName: nil, bundle: nil)
        }
        @available(*, unavailable) required init?(coder _: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        override func loadView() {
            view = UIView()
            view.isHidden = true
            view.isUserInteractionEnabled = false
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard isRemovedOrLeavingNavigationHierarchy else { return }
            if let transitionCoordinator, transitionCoordinator.isInteractive {
                transitionCoordinator.notifyWhenInteractionChanges { [weak self] context in
                    guard !context.isCancelled else { return }
                    Task { @MainActor [weak self] in self?.onConfirmedNavigationExit() }
                }
            } else { onConfirmedNavigationExit() }
        }
        private var isRemovedOrLeavingNavigationHierarchy: Bool {
            if navigationController?.isBeingDismissed == true { return true }
            var cursor: UIViewController? = self
            while let controller = cursor {
                if controller.isMovingFromParent || controller.isBeingDismissed { return true }
                if controller.parent is UINavigationController || controller.parent is UITabBarController { break }
                cursor = controller.parent
            }
            return false
        }
    }
}
