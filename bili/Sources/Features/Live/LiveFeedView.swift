import SwiftUI

nonisolated private struct LiveFeedViewportGeometry: Equatable, Sendable {
    let safeSize: CGSize
    let trailingChromeClearance: CGFloat
}

struct LiveFeedView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.feedChromeTitleState) private var titleState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var viewModel: LiveViewModel
    var showsNativeToolbar = true
    var followedViewModel: LiveViewModel?
    var refreshAction: (() async -> Void)?
    @State private var containerSize: CGSize = .zero
    @State private var trailingChromeClearance: CGFloat = 0

    private var horizontalInset: CGFloat {
        containerSize.width > 0
            ? AdaptiveLayoutPolicy.horizontalInset(
                for: containerSize.width,
                horizontalSizeClass: horizontalSizeClass,
                containerHeight: containerSize.height,
                adaptiveEnabled: true
            )
            : LibraryStore.standardPageHorizontalInset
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
        ScrollViewReader { proxy in
            feed
                .onChange(of: viewModel.selectedCategory) { _, _ in
                    proxy.scrollTo("live.feed.top", anchor: .top)
                }
        }
    }

    private var feed: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                Color.clear.frame(height: 0).id("live.feed.top")
                if let followedViewModel {
                    LiveFeedFollowedSection(viewModel: followedViewModel)
                }
                LiveFeedContent(viewModel: viewModel, columnCount: columnCount)
                LiveFeedPaginationFooter(viewModel: viewModel)
            }
            .adaptiveCenteredFeedContainer(
                maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth,
                horizontalInset: horizontalInset,
                trailingChromeClearance: trailingChromeClearance
            )
            .padding(.bottom, 22)
        }
        .onGeometryChange(for: LiveFeedViewportGeometry.self) { geometry in
            LiveFeedViewportGeometry(
                safeSize: AdaptiveLayoutPolicy.safeContentSize(for: geometry),
                trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: geometry)
            )
        } action: { _, geometry in
            let rounded = CGSize(width: geometry.safeSize.width, height: geometry.safeSize.height.rounded(.down))
            if abs(rounded.width - containerSize.width) > 0.5
                || abs(rounded.height - containerSize.height) > 0.5 {
                containerSize = rounded
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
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
            if showsNativeToolbar {
                LiveFeedToolbar(viewModel: viewModel) {
                    Task { await refresh() }
                }
            }
        }
        .task(id: viewModel.selectedCategory) {
            await viewModel.loadInitial()
        }
        .task {
            await viewModel.loadCategories()
        }
        .refreshable(action: refresh)
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
    }

    private func refresh() async {
        if let refreshAction {
            await refreshAction()
        } else {
            await viewModel.refresh()
        }
    }
}

private struct LiveTitleScrollSample: Equatable {
    let offset: CGFloat
    let topInset: CGFloat
}

private struct LiveFeedFollowedSection: View {
    @ObservedObject var viewModel: LiveViewModel

    var body: some View {
        content
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 4)
            .accessibilityIdentifier("live.feed.followed")
            .task(id: viewModel.accountRevision) {
                await viewModel.loadInitial()
            }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.requiresLogin {
            NavigationLink(value: MineOverlayRoute.accountManagement) {
                Label("登录查看关注直播", systemImage: "person.crop.circle")
                    .frame(minHeight: 44)
            }
        } else if viewModel.rooms.isEmpty, case .failed = viewModel.state {
            Button("关注直播加载失败，点按重试") {
                Task { await viewModel.refresh() }
            }
            .frame(minHeight: 44)
        } else if viewModel.rooms.isEmpty, viewModel.state == .loaded {
            if viewModel.hasMore {
                Button("继续查找关注直播", action: loadMore)
                    .disabled(viewModel.isLoadingMore)
                    .frame(minHeight: 44)
            } else {
                Text(viewModel.emptyTitle)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            }
        } else {
            avatarStrip
        }
    }

    private var avatarStrip: some View {
        let items = viewModel.rooms.map { room in
            DynamicTopUploaderStripItem(
                owner: VideoOwner(mid: room.uid ?? 0, name: room.uname, face: room.face),
                liveRoom: room
            )
        }
        let loadMoreAction: (() -> Void)? = viewModel.hasMore ? { loadMore() } : nil
        return FollowedLiveStrip(
            items: items,
            isLoading: viewModel.state == .idle || viewModel.state.isLoading,
            title: "我关注的直播",
            isLoadingMore: viewModel.isLoadingMore,
            onLoadMore: loadMoreAction
        )
    }

    private func loadMore() {
        Task { await viewModel.loadMore() }
    }
}

struct LiveFeedToolbar: ToolbarContent {
    let viewModel: LiveViewModel
    let onRefresh: () -> Void

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            LiveCategoryToolbarButton(viewModel: viewModel)
            LiveRefreshToolbarButton(viewModel: viewModel, onRefresh: onRefresh)
        }
    }
}

private struct LiveCategoryToolbarButton: View {
    @ObservedObject var viewModel: LiveViewModel

    private var selectedTitle: String {
        guard let selected = viewModel.selectedCategory,
              let group = viewModel.categories.first(where: { $0.id == selected.parentID }) else {
            return "推荐"
        }
        let area = group.children.first { $0.id == selected.areaID }
        return area.map { "\(group.name)，\($0.name)" } ?? group.name
    }

    var body: some View {
        Menu {
            categoryButton("推荐", category: nil)
            if viewModel.categories.isEmpty {
                if viewModel.categoryLoadFailed {
                    Button("重试加载分区") {
                        Task { await viewModel.loadCategories() }
                    }
                } else {
                    Text("正在加载分区…")
                }
            } else {
                Section("直播分区") {
                    ForEach(viewModel.categories) { group in
                        groupMenu(group)
                    }
                }
            }
        } label: {
            Label(
                "直播分类",
                systemImage: viewModel.selectedCategory == nil
                    ? "line.3.horizontal.decrease.circle"
                    : "line.3.horizontal.decrease.circle.fill"
            )
            .labelStyle(.iconOnly)
        }
        .tint(.primary)
        .menuOrder(.fixed)
        .accessibilityLabel("直播分类")
        .accessibilityValue(selectedTitle)
        .accessibilityIdentifier("live.feed.categories")
    }

    @ViewBuilder
    private func groupMenu(_ group: LiveAreaGroup) -> some View {
        let children = group.children.filter { $0.id > 0 }
        let category = LiveFeedCategory(parentID: group.id)
        if children.isEmpty {
            categoryButton(group.name, category: category)
        } else {
            Menu {
                categoryButton("全部\(group.name)", category: category)
                Divider()
                ForEach(children) { area in
                    categoryButton(area.name, category: LiveFeedCategory(parentID: group.id, areaID: area.id))
                }
            } label: {
                if viewModel.selectedCategory?.parentID == group.id {
                    Label(group.name, systemImage: "checkmark")
                } else {
                    Text(group.name)
                }
            }
        }
    }

    private func categoryButton(_ title: String, category: LiveFeedCategory?) -> some View {
        let isSelected = viewModel.selectedCategory == category
        return Button {
            viewModel.selectCategory(category)
        } label: {
            if isSelected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct LiveFeedContent: View {
    @ObservedObject var viewModel: LiveViewModel
    let columnCount: Int

    var body: some View {
        VStack(spacing: 0) {
            if viewModel.rooms.isEmpty && (viewModel.state == .idle || viewModel.state.isLoading) {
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

private struct LiveRefreshToolbarButton: View {
    @ObservedObject var viewModel: LiveViewModel
    let onRefresh: () -> Void

    private var isLoading: Bool {
        viewModel.isRefreshing || (viewModel.rooms.isEmpty && viewModel.state.isLoading)
    }

    var body: some View {
        Button(action: onRefresh) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Label("刷新直播", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
        }
        .tint(.primary)
        .disabled(isLoading)
        .accessibilityLabel("刷新直播")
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
