import SwiftUI
import UIKit

struct LiveRoomDetailView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    let seedRoom: LiveRoom
    var usesTransparentNavigationBar = false
    @StateObject private var holder = LiveRoomViewModelHolder()
    @State private var hidesSystemChrome = false
    @State private var isShowingPortraitPlaybackSettings = false

    var body: some View {
        PlaybackDetailPageHost(
            hidesSystemChrome: $hidesSystemChrome,
            background: VideoDetailTheme.background,
            hidesBackButton: true,
            statusBarStyle: .lightContent,
            performanceContext: .live(seedRoom),
            lifecycleActions: pageLifecycleActions
        ) {
            PlaybackDetailLoadedStatePage(
                holder.viewModel,
                performanceContext: .live(seedRoom)
            ) { viewModel in
                LiveRoomShellRepresentable(
                    viewModel: viewModel,
                    usesTransparentNavigationBar: usesTransparentNavigationBar,
                    hidesSystemChrome: $hidesSystemChrome
                )
                .ignoresSafeArea()
            } initialContent: {
                LiveRoomInitialPlaceholder(room: seedRoom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .playbackUnderTransparentNavigationBar(usesTransparentNavigationBar)
            }
        }
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button {
                    _ = performMiniPlayerHandoffIfNeeded(force: false)
                    dismiss()
                } label: {
                    Image(systemName: "chevron.backward")
                }
                .tint(.primary)
                .accessibilityLabel("返回")
                .accessibilityIdentifier("ui.live.back")
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            if let viewModel = holder.viewModel {
                LiveRoomToolbarQuickActions(viewModel: viewModel)
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) {
                    LiveRoomMoreMenu(viewModel: viewModel)
                }
            }
        }
        .toolbarVisibility(hidesSystemChrome ? .hidden : .visible, for: .bottomBar)
        .toolbarVisibility(usesTransparentNavigationBar && !hidesSystemChrome ? .visible : .hidden, for: .navigationBar)
        .task(id: seedRoom.id) {
            configureAndStartPlaybackIfNeeded()
        }
        .onChange(of: holder.viewModel?.isShowingPortraitPlaybackSettings ?? false, initial: true) { _, isShowing in
            if isShowingPortraitPlaybackSettings != isShowing {
                isShowingPortraitPlaybackSettings = isShowing
            }
        }
        .onChange(of: isShowingPortraitPlaybackSettings) { _, isShowing in
            if let viewModel = holder.viewModel, viewModel.isShowingPortraitPlaybackSettings != isShowing {
                viewModel.isShowingPortraitPlaybackSettings = isShowing
            }
        }
        .sheet(
            isPresented: $isShowingPortraitPlaybackSettings,
            onDismiss: {
                guard let viewModel = holder.viewModel,
                      viewModel.pendingInAppMiniPlayerAfterSettingsDismiss
                else { return }
                viewModel.pendingInAppMiniPlayerAfterSettingsDismiss = false
                viewModel.requestInAppMiniPlayer()
            }
        ) {
            if let viewModel = holder.viewModel {
                LiveRoomPortraitPlaybackSettings(viewModel: viewModel)
                    .softTopScrollEdgeContainer()
                    .videoDetailBelowPlayerSheetDetents(fallback: [.medium, .large])
                    .presentationDragIndicator(.visible)
            }
        }
        .background {
            LiveRoomNavigationExitObserver(
                onConfirmedNavigationExit: {
                    _ = performMiniPlayerHandoffIfNeeded(force: false)
                }
            )
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        }
    }

    private var pageLifecycleActions: PlaybackDetailPageLifecycleActions {
        PlaybackDetailPageLifecycleActions(
            onAppear: {
                holder.viewModel?.resumePlaybackAfterCoveredNavigationIfNeeded()
            },
            onScenePhaseChanged: { phase in
                guard let viewModel = holder.viewModel else { return }
                switch phase {
                case .active:
                    viewModel.resumeLiveDanmakuIfNeeded()
                case .background:
                    viewModel.suspendLiveDanmaku()
                default:
                    break
                }
            },
            onDisappear: {
                if !holder.transferredToMiniPlayer,
                   !holder.transferToMiniPlayerIfPossible(
                       room: seedRoom,
                       api: dependencies.api,
                       libraryStore: dependencies.libraryStore
                   ) {
                    holder.viewModel?.stopPlaybackForNavigation()
                }
            }
        )
    }

    private func configureAndStartPlaybackIfNeeded() {
        holder.configure(
            room: seedRoom,
            api: dependencies.api,
            libraryStore: dependencies.libraryStore
        )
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

    @discardableResult
    private func performMiniPlayerHandoffIfNeeded(force: Bool) -> Bool {
        if holder.transferredToMiniPlayer {
            return true
        }
        return holder.transferToMiniPlayerIfPossible(
            room: seedRoom,
            api: dependencies.api,
            libraryStore: dependencies.libraryStore,
            force: force
        )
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

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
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
                    Task { @MainActor [weak self] in
                        self?.onConfirmedNavigationExit()
                    }
                }
            } else {
                onConfirmedNavigationExit()
            }
        }

        private var isRemovedOrLeavingNavigationHierarchy: Bool {
            if navigationController?.isBeingDismissed == true {
                return true
            }
            var cursor: UIViewController? = self
            while let controller = cursor {
                if controller.isMovingFromParent || controller.isBeingDismissed {
                    return true
                }
                if controller.parent is UINavigationController || controller.parent is UITabBarController {
                    break
                }
                cursor = controller.parent
            }
            return false
        }
    }
}
