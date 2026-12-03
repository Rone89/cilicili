import SwiftUI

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
        .sheet(isPresented: $isShowingPortraitPlaybackSettings) {
            if let viewModel = holder.viewModel {
                LiveRoomPortraitPlaybackSettings(viewModel: viewModel)
                    .softTopScrollEdgeContainer()
                    .videoDetailBelowPlayerSheetDetents(fallback: [.medium, .large])
                    .presentationDragIndicator(.visible)
            }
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
                if !holder.transferToMiniPlayerIfPossible(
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
            holder.requestInAppMiniPlayerOnExit = true
            AppOrientationLock.restorePortrait()
            dismiss()
        }
        holder.viewModel?.resumePlaybackAfterCoveredNavigationIfNeeded()
    }

}
