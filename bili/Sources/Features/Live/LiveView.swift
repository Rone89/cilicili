import SwiftUI

struct LiveView: View {
    @StateObject private var holder = LiveViewModelHolder()
    @StateObject private var titleState = FeedChromeTitleState()

    var body: some View {
        LiveFeedScreenContent(holder: holder, showsNativeToolbar: true)
        .environment(\.feedChromeTitleState, titleState)
        .contentMargins(.top, 12, for: .scrollContent)
        .rootFloatingFeedTitle(
            AppTab.live.title,
            state: titleState,
            accessibilityID: "live.feed.title"
        )
        .toolbarVisibility(.visible, for: .navigationBar)
        .toolbarTitleDisplayMode(.inline)
        .navigationTitle("")
    }
}

struct LiveFeedScreenContent: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @ObservedObject var holder: LiveViewModelHolder
    var showsNativeToolbar = false

    var body: some View {
        if let viewModel = holder.viewModel {
            LiveFeedView(
                viewModel: viewModel,
                showsNativeToolbar: showsNativeToolbar,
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
