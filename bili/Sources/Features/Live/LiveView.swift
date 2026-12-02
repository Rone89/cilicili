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
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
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
            GeometryReader { proxy in
                let safeSize = AdaptiveLayoutPolicy.safeContentSize(for: proxy)
                let trailingClearance = AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
                let horizontalInset = AdaptiveLayoutPolicy.horizontalInset(
                    for: safeSize.width,
                    horizontalSizeClass: horizontalSizeClass,
                    containerHeight: safeSize.height,
                    adaptiveEnabled: true
                )
                let columnCount = AdaptiveLayoutPolicy.feedGridColumnCount(
                    containerWidth: safeSize.width,
                    containerHeight: safeSize.height,
                    horizontalSizeClass: horizontalSizeClass,
                    horizontalInset: horizontalInset,
                    columnSpacing: 12,
                    adaptiveEnabled: true
                )

                ScrollView {
                    LiveFeedSkeletonList(columnCount: columnCount)
                        .frame(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth, alignment: .leading)
                        .padding(.horizontal, horizontalInset)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.trailing, trailingClearance)
                }
                .rootFloatingTabBarContentPadding()
                .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
                .background(Color(.systemBackground))
            }
            .task { holder.configure(api: dependencies.api) }
        }
    }
}
