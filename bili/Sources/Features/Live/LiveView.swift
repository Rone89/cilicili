import SwiftUI

struct LiveView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @StateObject private var holder = LiveViewModelHolder()
    @StateObject private var titleState = FeedChromeTitleState()

    private var isLoading: Bool {
        guard let viewModel = holder.viewModel else { return false }
        return viewModel.isRefreshing || (viewModel.rooms.isEmpty && viewModel.state.isLoading)
    }

    var body: some View {
        LiveFeedScreenContent(holder: holder)
        .environment(\.feedChromeTitleState, titleState)
        .contentMargins(.top, 12, for: .scrollContent)
        .rootFloatingFeedTitle(
            AppTab.live.title,
            state: titleState,
            accessibilityID: "live.feed.title"
        )
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                LiveRefreshToolbarButton(
                    isLoading: isLoading,
                    onRefresh: refresh
                )
            }
        }
        .toolbarVisibility(.visible, for: .navigationBar)
        .toolbarTitleDisplayMode(.inline)
        .navigationTitle("")
    }

    private func refresh() {
        if holder.viewModel == nil {
            holder.configure(api: dependencies.api)
        }
        Task { await holder.refresh() }
    }
}

struct LiveFeedScreenContent: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @ObservedObject var holder: LiveViewModelHolder

    var body: some View {
        if let viewModel = holder.viewModel {
            LiveFeedView(
                viewModel: viewModel,
                showsNativeRefreshButton: false,
                followedViewModel: holder.followedViewModel,
                refreshAction: holder.refresh
            )
        } else {
            ScrollView {
                LiveFeedSkeletonList()
                    .padding(.horizontal, LibraryStore.standardPageHorizontalInset)
            }
            .rootFloatingTabBarContentPadding()
            .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
            .background(Color(.systemBackground))
            .task { holder.configure(api: dependencies.api) }
        }
    }
}
