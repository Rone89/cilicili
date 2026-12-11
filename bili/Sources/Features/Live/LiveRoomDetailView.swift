import Combine
import SwiftUI
import UIKit

struct LiveRoomDetailView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.disablesDuoVerticalBar) private var disablesDuoVerticalBar
    @Environment(\.usesDuoVerticalBar) private var envUsesDuoVerticalBar
    let seedRoom: LiveRoom
    var usesTransparentNavigationBar = false
    @StateObject private var holder = LiveRoomViewModelHolder()
    @State private var hidesSystemChrome = false
    @State private var isShowingPortraitPlaybackSettings = false
    @State private var isShowingPortraitCast = false
    @State private var usesVerticalRightRail = false
    @State private var videoSheetContext: AppVideoSheetContext = .defaultCompact
    @State private var castExitNoticeMessage: String?
    @State private var castExitNoticeTask: Task<Void, Never>?
    var body: some View {
        let isVerticalRightRail = !disablesDuoVerticalBar && (envUsesDuoVerticalBar || usesVerticalRightRail)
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
        }.onGeometryChange(for: Bool.self) { proxy in
            AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                containerSize: proxy.size, safeAreaInsets: proxy.safeAreaInsets)
                || AdaptiveLayoutPolicy.usesVerticalTrailingChromeRail(
                    for: UIApplication.shared.playbackDetailForegroundKeyWindow)
        } action: { nextValue in
            if usesVerticalRightRail != nextValue { usesVerticalRightRail = nextValue }
        }.onChange(of: envUsesDuoVerticalBar) { _, nextValue in
            usesVerticalRightRail = nextValue
        }.onChange(of: disablesDuoVerticalBar) { _, isDisabled in
            if isDisabled { usesVerticalRightRail = false }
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
                if isVerticalRightRail {
                    ToolbarSpacer(.fixed, placement: .bottomBar)
                } else {
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                }
                ToolbarItem(placement: .bottomBar) { LiveRoomMoreMenu(viewModel: viewModel) }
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
            }.overlay(alignment: .top) {
                if let castExitNoticeMessage {
                    Text(castExitNoticeMessage)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .biliGlassEffect(interactive: false, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(.horizontal, 20)
                        .padding(.top, 58)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("live.room.cast.exitNotice")
                }
            }.animation(reduceMotion ? nil : .snappy(duration: 0.22), value: castExitNoticeMessage).background {
                LiveRoomNavigationExitObserver(onConfirmedNavigationExit: {
                    castExitNoticeTask?.cancel()
                    castExitNoticeTask = nil
                    _ = performMiniPlayerHandoffIfNeeded(force: false)
                }).frame(width: 0, height: 0).allowsHitTesting(false)
            }
    }
    private func showCastExitNotice(_ message: String) {
        castExitNoticeTask?.cancel()
        castExitNoticeMessage = message
        AccessibilityNotification.Announcement(message).post()
        castExitNoticeTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(4_000))
            guard !Task.isCancelled else { return }
            castExitNoticeMessage = nil
            castExitNoticeTask = nil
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
        LivePlayerLoadingPlaceholder(
            title: room.title.nilIfEmpty ?? "正在进入直播间", subtitle: room.uname.nilIfEmpty ?? "准备直播信息"
        ).frame(maxWidth: .infinity).aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(VideoDetailTheme.background)
            .overlay(alignment: .top) {
                VideoDetailStatusBarBackdrop(
                    isHidden: AdaptiveLayoutPolicy.isDuoFoldedCoverDisplay(
                        for: UIApplication.shared.playbackDetailForegroundKeyWindow))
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
