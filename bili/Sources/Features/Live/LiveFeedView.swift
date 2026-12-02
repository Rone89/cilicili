import SwiftUI

struct LiveFeedView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.feedChromeTitleState) private var titleState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var viewModel: LiveViewModel
    var showsNativeRefreshButton = true
    var sourceSelection: Binding<LiveFeedSource>?
    @State private var containerSize: CGSize = .zero

    private var horizontalInset: CGFloat {
        AdaptiveLayoutPolicy.horizontalInset(
            for: containerSize.width,
            horizontalSizeClass: horizontalSizeClass,
            containerHeight: containerSize.height,
            adaptiveEnabled: true
        )
    }

    private var columnCount: Int {
        containerSize.width > 0
            ? AdaptiveLayoutPolicy.feedGridColumnCount(
                containerWidth: containerSize.width,
                containerHeight: containerSize.height,
                horizontalSizeClass: horizontalSizeClass,
                horizontalInset: horizontalInset,
                columnSpacing: 12,
                adaptiveEnabled: true
            )
            : 2
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let sourceSelection {
                    Picker("直播列表", selection: sourceSelection) {
                        ForEach(LiveFeedSource.allCases, id: \.self) { source in
                            Text(source.title).tag(source)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("live.feed.source")
                    .padding(.bottom, 14)
                }
                LiveFeedContent(viewModel: viewModel, columnCount: columnCount)
                LiveFeedPaginationFooter(viewModel: viewModel)
            }
            .frame(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
            .padding(.horizontal, horizontalInset)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.bottom, 22)
        }
        .onGeometryChange(for: CGSize.self) { geometry in
            CGSize(
                width: AdaptiveLayoutPolicy.safeContentWidth(for: geometry),
                height: geometry.size.height
            )
        } action: { _, size in
            let rounded = CGSize(width: size.width.rounded(.down), height: size.height.rounded(.down))
            guard abs(rounded.width - containerSize.width) > 0.5
                    || abs(rounded.height - containerSize.height) > 0.5 else { return }
            containerSize = rounded
        }
        .rootFloatingTabBarContentPadding()
        .contentMargins(.top, 0, for: .scrollContent)
        .onScrollGeometryChange(for: LiveTitleScrollSample.self) { geometry in
            LiveTitleScrollSample(
                offset: geometry.contentOffset.y + geometry.contentInsets.top,
                topInset: geometry.contentInsets.top
            )
        } action: { _, sample in
            titleState?.update(scrollSum: sample.offset, insetsTop: sample.topInset, isRefreshing: viewModel.isRefreshing)
        }
        .scrollsToTopOnRootTabReselection()
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: titleState == nil)
        .scrollBounceBehavior(.always, axes: .vertical)
        .background(Color(.systemGroupedBackground))
        .toolbar {
            if showsNativeRefreshButton {
                ToolbarItem(placement: .topBarTrailing) {
                    LiveRefreshToolbarButton(
                        isLoading: viewModel.isRefreshing || (viewModel.rooms.isEmpty && viewModel.state.isLoading),
                        source: viewModel.source,
                        requiresLogin: viewModel.requiresLogin
                    ) {
                        Task { await viewModel.refresh() }
                    }
                }
            }
        }
        .task(id: viewModel.accountRevision) {
            await viewModel.loadInitial()
        }
        .refreshable(action: viewModel.refresh)
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

}

private struct LiveTitleScrollSample: Equatable {
    let offset: CGFloat
    let topInset: CGFloat
}

private struct LiveFeedContent: View {
    @ObservedObject var viewModel: LiveViewModel
    let columnCount: Int

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.requiresLogin {
                ContentUnavailableView {
                    Label("登录后查看关注的直播", systemImage: "person.crop.circle")
                } actions: {
                    NavigationLink("登录", value: MineOverlayRoute.accountManagement)
                        .buttonStyle(.borderedProminent)
                }
                .padding(.top, 76)
            } else if viewModel.rooms.isEmpty && viewModel.state.isLoading {
                LiveFeedLoadingState(columnCount: columnCount)
            } else if viewModel.rooms.isEmpty, case .failed(let message) = viewModel.state {
                ErrorStateView(title: "直播加载失败", message: message) {
                    Task { await viewModel.refresh() }
                }
                .padding(.top, 76)
            } else if viewModel.rooms.isEmpty {
                EmptyStateView(
                    title: viewModel.hasMore ? "本页暂无直播" : viewModel.emptyTitle,
                    systemImage: "play.tv",
                    message: viewModel.hasMore ? "继续加载以查看后续直播间。" : "下拉刷新或稍后再来看看。"
                )
                .frame(maxWidth: .infinity)
                .padding(.top, 76)
            } else {
                LiveFeedRoomList(rooms: viewModel.rooms, columnCount: columnCount)
            }
        }
    }
}

private struct LiveFeedLoadingState: View {
    let columnCount: Int

    var body: some View {
        LiveFeedSkeletonList(columnCount: columnCount)
            .allowsHitTesting(false)
    }
}

private struct LiveFeedRoomList: View {
    let rooms: [LiveRoom]
    let columnCount: Int

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: max(columnCount, 1))
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 18) {
            ForEach(rooms) { room in
                LiveFeedRoomLink(room: room)
            }
        }
    }
}

private struct LiveFeedRoomLink: View {
    let room: LiveRoom
    @Environment(\.openLiveRoomAction) private var openLiveRoom

    @ViewBuilder
    var body: some View {
        if let openLiveRoom {
            Button {
                openLiveRoom(room)
            } label: {
                LiveRoomCard(room: room)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("live.feed.card.\(room.id)")
        } else {
            NavigationLink(value: room) {
                LiveRoomCard(room: room)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("live.feed.card.\(room.id)")
        }
    }
}

struct LiveRefreshToolbarButton: View {
    let isLoading: Bool
    var source: LiveFeedSource = .recommended
    var requiresLogin = false
    let onRefresh: () -> Void

    private var title: String {
        source == .recommended ? "刷新推荐直播间" : "刷新关注的直播"
    }

    var body: some View {
        Button(action: onRefresh) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Label(title, systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
        }
        .tint(.primary)
        .disabled(isLoading || requiresLogin)
        .accessibilityLabel(title)
        .accessibilityIdentifier("live.feed.refresh")
    }
}

private struct LiveFeedPaginationFooter: View {
    @ObservedObject var viewModel: LiveViewModel

    var body: some View {
        if viewModel.hasMore || viewModel.loadMoreMessage != nil || viewModel.isLoadingMore {
            VStack(spacing: 0) {
                if viewModel.isLoadingMore {
                    LiveFeedFooter(text: "正在加载更多", showsProgress: true)
                } else {
                    if let message = viewModel.loadMoreMessage {
                        LiveFeedFooter(text: message, showsProgress: false)
                    }
                    if viewModel.hasMore {
                        Button(viewModel.loadMoreMessage == nil ? "加载更多" : "继续加载") {
                            Task { await viewModel.loadMore() }
                        }
                        .font(.footnote)
                        .frame(minHeight: 44)
                        .disabled(viewModel.state.isLoading)
                        .accessibilityIdentifier("live.feed.loadMore")
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.top, 8)
            .onScrollVisibilityChange(threshold: 0.5) { isVisible in
                guard isVisible, viewModel.loadMoreMessage == nil else { return }
                Task { await viewModel.loadMore() }
            }
        }
    }
}
