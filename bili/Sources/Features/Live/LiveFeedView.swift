import SwiftUI

struct LiveFeedView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.feedChromeTitleState) private var titleState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var viewModel: LiveViewModel
    var showsNativeRefreshButton = true
    var followedViewModel: LiveViewModel?
    var refreshAction: (() async -> Void)?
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
        ScrollViewReader { proxy in
            feed
                .onChange(of: viewModel.selectedCategory) { _, _ in
                    proxy.scrollTo("live.feed.top", anchor: .top)
                }
        }
    }

    private var feed: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Color.clear.frame(height: 0).id("live.feed.top")
                if let followedViewModel {
                    LiveFeedFollowedSection(viewModel: followedViewModel)
                }
                Section {
                    LiveFeedContent(viewModel: viewModel, columnCount: columnCount)
                    LiveFeedPaginationFooter(viewModel: viewModel)
                } header: {
                    if followedViewModel != nil {
                        LiveFeedCategoryBar(viewModel: viewModel)
                    }
                }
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
                        isLoading: viewModel.isRefreshing || (viewModel.rooms.isEmpty && viewModel.state.isLoading)
                    ) {
                        Task { await refresh() }
                    }
                }
            }
        }
        .task(id: viewModel.selectedCategory) {
            await viewModel.loadInitial()
        }
        .task {
            if followedViewModel != nil { await viewModel.loadCategories() }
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

private struct LiveFeedCategoryBar: View {
    @Environment(\.appThemeTintColor) private var tintColor
    @ObservedObject var viewModel: LiveViewModel

    private var selectedGroup: LiveAreaGroup? {
        viewModel.categories.first { $0.id == viewModel.selectedCategory?.parentID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    categoryButton("推荐", parentID: nil)
                    ForEach(viewModel.categories) { group in
                        categoryButton(group.name, parentID: group.id)
                    }
                    if viewModel.categoryLoadFailed {
                        Button("重试加载分区") {
                            Task { await viewModel.loadCategories() }
                        }
                        .font(.footnote)
                        .frame(minHeight: 44)
                    }
                }
            }
            .scrollIndicators(.hidden)

            if let group = selectedGroup, group.children.contains(where: { $0.id > 0 }) {
                subcategoryMenu(for: group)
            }
        }
        .padding(.bottom, 6)
        .background(Color(.systemGroupedBackground))
        .accessibilityIdentifier("live.feed.categories")
    }

    private func categoryButton(_ title: String, parentID: Int?) -> some View {
        let isSelected = viewModel.selectedCategory?.parentID == parentID
        return Button {
            if !isSelected {
                viewModel.selectCategory(parentID.map { LiveFeedCategory(parentID: $0) })
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? tintColor : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? tintColor.opacity(0.13) : Color.clear, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("live.feed.category.\(parentID.map(String.init) ?? "recommended")")
    }

    private func subcategoryMenu(for group: LiveAreaGroup) -> some View {
        let areaID = viewModel.selectedCategory?.areaID ?? 0
        let selection = Binding(
            get: { areaID },
            set: { viewModel.selectCategory(LiveFeedCategory(parentID: group.id, areaID: $0)) }
        )
        return Menu {
            Picker("子分类", selection: selection) {
                Text("全部\(group.name)").tag(0)
                ForEach(group.children.filter { $0.id > 0 }) { area in
                    Text(area.name).tag(area.id)
                }
            }
        } label: {
            Label(
                group.children.first { $0.id == areaID }?.name ?? "全部\(group.name)",
                systemImage: "chevron.down"
            )
            .font(.footnote.weight(.medium))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("live.feed.subcategory")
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

struct LiveRefreshToolbarButton: View {
    let isLoading: Bool
    let onRefresh: () -> Void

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
