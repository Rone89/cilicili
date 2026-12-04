import Foundation
import SwiftUI

extension String {
    var nilIfEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

struct LiveView: View {
    @StateObject private var holder = LiveViewModelHolder()
    @StateObject private var titleState = FeedChromeTitleState()
    var body: some View {
        LiveFeedScreenContent(holder: holder, showsNativeToolbar: true).environment(\.feedChromeTitleState, titleState)
            .contentMargins(.top, 12, for: .scrollContent)
            .rootFloatingFeedTitle(AppTab.live.title, state: titleState, accessibilityID: "live.feed.title")
            .toolbarVisibility(.visible, for: .navigationBar).toolbarTitleDisplayMode(.inline).navigationTitle("")
    }
}

struct LiveFeedScreenContent: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var dependencies: AppDependencies
    @ObservedObject var holder: LiveViewModelHolder
    var showsNativeToolbar = false
    var body: some View {
        if let viewModel = holder.viewModel {
            LiveFeedView(viewModel: viewModel, showsNativeToolbar: showsNativeToolbar,
                followedViewModel: holder.followedViewModel, refreshAction: holder.refresh)
        } else {
            GeometryReader { proxy in
                let metrics = liveFeedGridMetrics(
                    size: AdaptiveLayoutPolicy.safeContentSize(for: proxy), horizontalSizeClass: horizontalSizeClass)
                ScrollView {
                    LiveFeedSkeletonList(columnCount: metrics.columnCount).adaptiveCenteredFeedContainer(
                        maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth, horizontalInset: metrics.inset,
                        trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy))
                }.rootFloatingTabBarContentPadding().nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
                    .background(Color(.systemBackground))
            }.duoCoverFullWidthContainer().task { holder.configure(api: dependencies.api) }
        }
    }
}

private func liveFeedGridMetrics(size: CGSize, horizontalSizeClass: UserInterfaceSizeClass?) -> (
    inset: CGFloat, columnCount: Int) {
    guard size.width > 0 else { return (LibraryStore.standardPageHorizontalInset, 2) }
    let inset = AdaptiveLayoutPolicy.horizontalInset(
        for: size.width, horizontalSizeClass: horizontalSizeClass, containerHeight: size.height, adaptiveEnabled: true)
    let columns = AdaptiveLayoutPolicy.feedGridColumnCount(
        containerWidth: size.width, containerHeight: size.height, horizontalSizeClass: horizontalSizeClass,
        horizontalInset: inset, columnSpacing: 12, adaptiveEnabled: true)
    return (inset, columns)
}

nonisolated private struct LiveFeedViewportGeometry: Equatable, Sendable {
    let safeSize: CGSize
    let trailingChromeClearance: CGFloat
}

private struct LiveTitleScrollSample: Equatable {
    let offset, topInset: CGFloat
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
    private var gridMetrics: (inset: CGFloat, columnCount: Int) {
        liveFeedGridMetrics(size: containerSize, horizontalSizeClass: horizontalSizeClass)
    }
    var body: some View {
        ScrollViewReader { proxy in
            feed.onChange(of: viewModel.selectedCategory) { _, _ in proxy.scrollTo("live.feed.top", anchor: .top) }
        }
    }
    private var feed: some View {
        let metrics = gridMetrics
        return ScrollView {
            LazyVStack(spacing: 0) {
                Color.clear.frame(height: 0).id("live.feed.top")
                if let followedViewModel { LiveFeedFollowedSection(viewModel: followedViewModel) }
                LiveFeedContent(viewModel: viewModel, columnCount: metrics.columnCount)
                LiveFeedPaginationFooter(viewModel: viewModel)
            }.adaptiveCenteredFeedContainer(
                maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth, horizontalInset: metrics.inset,
                trailingChromeClearance: trailingChromeClearance).padding(.bottom, 22)
        }.onGeometryChange(for: LiveFeedViewportGeometry.self) { geometry in
            LiveFeedViewportGeometry(safeSize: AdaptiveLayoutPolicy.safeContentSize(for: geometry),
                trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: geometry))
        } action: { _, geometry in
            let rounded = CGSize(width: geometry.safeSize.width, height: geometry.safeSize.height.rounded(.down))
            if abs(rounded.width - containerSize.width) > 0.5 || abs(rounded.height - containerSize.height) > 0.5 {
                containerSize = rounded
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }.rootFloatingTabBarContentPadding().contentMargins(.top, 0, for: .scrollContent).onScrollGeometryChange(
            for: LiveTitleScrollSample.self) { geometry in
            LiveTitleScrollSample(
                offset: geometry.contentOffset.y + geometry.contentInsets.top, topInset: geometry.contentInsets.top)
        } action: { _, sample in
            titleState?.update(
                scrollSum: sample.offset, insetsTop: sample.topInset, isRefreshing: viewModel.isRefreshing)
        }.scrollsToTopOnRootTabReselection().duoCoverFullWidthContainer().nativeTopScrollEdgeEffect(hidesRootNavigationTitle: titleState == nil)
            .scrollBounceBehavior(.always, axes: .vertical).background(Color(.systemGroupedBackground)).toolbar {
                if showsNativeToolbar { LiveFeedToolbar(viewModel: viewModel) { Task { await refresh() } } }
            }.task(id: viewModel.selectedCategory) { await viewModel.loadInitial() }.task {
                await viewModel.loadCategories()
            }.refreshable(action: refresh).transaction { transaction in
                if reduceMotion {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
    }
    private func refresh() async { if let refreshAction { await refreshAction() } else { await viewModel.refresh() } }
}

private struct LiveFeedFollowedSection: View {
    @ObservedObject var viewModel: LiveViewModel
    var body: some View {
        content.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            .accessibilityIdentifier("live.feed.followed").task(id: viewModel.accountRevision) {
                await viewModel.loadInitial()
            }
    }
    @ViewBuilder private var content: some View {
        if viewModel.requiresLogin {
            NavigationLink(value: MineOverlayRoute.accountManagement) {
                Label("登录查看关注直播", systemImage: "person.crop.circle").frame(minHeight: 44)
            }
        } else if viewModel.rooms.isEmpty, case .failed = viewModel.state {
            Button("关注直播加载失败，点按重试") { Task { await viewModel.refresh() } }.frame(minHeight: 44)
        } else if viewModel.rooms.isEmpty, viewModel.state == .loaded {
            if viewModel.hasMore {
                Button("继续查找关注直播", action: loadMore).disabled(viewModel.isLoadingMore).frame(minHeight: 44)
            } else { Text(viewModel.emptyTitle).foregroundStyle(.secondary).padding(.vertical, 12) }
        } else {
            let items = viewModel.rooms.map { room in
                DynamicTopUploaderStripItem(
                    owner: VideoOwner(mid: room.uid ?? 0, name: room.uname, face: room.face), liveRoom: room)
            }
            FollowedLiveStrip(
                items: items, isLoading: viewModel.state == .idle || viewModel.state.isLoading, title: "我关注的直播",
                isLoadingMore: viewModel.isLoadingMore, onLoadMore: viewModel.hasMore ? { loadMore() } : nil)
        }
    }
    private func loadMore() { Task { await viewModel.loadMore() } }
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

struct LiveFeedVerticalActionButtons: View {
    let viewModel: LiveViewModel
    let onRefresh: () -> Void
    var body: some View {
        LiveCategoryToolbarButton(viewModel: viewModel).frame(
            width: DuoVerticalFloatingRailMetrics.capsuleWidth, height: DuoVerticalFloatingRailMetrics.buttonHeight)
        LiveRefreshToolbarButton(viewModel: viewModel, onRefresh: onRefresh).frame(
            width: DuoVerticalFloatingRailMetrics.capsuleWidth, height: DuoVerticalFloatingRailMetrics.buttonHeight)
    }
}

private struct LiveCategoryToolbarButton: View {
    @ObservedObject var viewModel: LiveViewModel
    private var selectedTitle: String {
        guard let selected = viewModel.selectedCategory,
            let group = viewModel.categories.first(where: { $0.id == selected.parentID }) else { return "推荐" }
        return group.children.first { $0.id == selected.areaID }.map { "\(group.name)，\($0.name)" } ?? group.name
    }
    var body: some View {
        Menu {
            categoryButton("推荐", category: nil)
            if viewModel.categories.isEmpty {
                if viewModel.categoryLoadFailed {
                    Button("重试加载分区") { Task { await viewModel.loadCategories() } }
                } else { Text("正在加载分区…") }
            } else {
                Section("直播分区") { ForEach(viewModel.categories) { group in groupMenu(group) } }
            }
        } label: {
            Label("直播分类", systemImage: viewModel.selectedCategory == nil
                    ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
            ).labelStyle(.iconOnly)
        }.tint(.primary).menuOrder(.fixed).accessibilityLabel("直播分类").accessibilityValue(selectedTitle)
            .accessibilityIdentifier("live.feed.categories")
    }
    @ViewBuilder private func groupMenu(_ group: LiveAreaGroup) -> some View {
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
                } else { Text(group.name) }
            }
        }
    }
    private func categoryButton(_ title: String, category: LiveFeedCategory?) -> some View {
        let isSelected = viewModel.selectedCategory == category
        return Button {
            viewModel.selectCategory(category)
        } label: {
            if isSelected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }.accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct LiveRefreshToolbarButton: View {
    @ObservedObject var viewModel: LiveViewModel
    let onRefresh: () -> Void
    private var isLoading: Bool { viewModel.isRefreshing || (viewModel.rooms.isEmpty && viewModel.state.isLoading) }
    var body: some View {
        Button(action: onRefresh) {
            if isLoading {
                ProgressView().controlSize(.small)
            } else { Label("刷新直播", systemImage: "arrow.clockwise").labelStyle(.iconOnly) }
        }.tint(.primary).disabled(isLoading).accessibilityLabel("刷新直播").accessibilityIdentifier("live.feed.refresh")
    }
}

private struct LiveFeedContent: View {
    @Environment(\.openLiveRoomAction) private var openLiveRoom
    @ObservedObject var viewModel: LiveViewModel
    let columnCount: Int
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 12), count: max(columnCount, 1)) }
    var body: some View {
        VStack(spacing: 0) {
            if viewModel.rooms.isEmpty && (viewModel.state == .idle || viewModel.state.isLoading) {
                LiveFeedSkeletonList(columnCount: columnCount).allowsHitTesting(false)
            } else if viewModel.rooms.isEmpty, case .failed(let message) = viewModel.state {
                ErrorStateView(title: "直播加载失败", message: message) { Task { await viewModel.refresh() } }
                    .padding(.top, 76)
            } else if viewModel.rooms.isEmpty {
                EmptyStateView(title: viewModel.hasMore ? "本页暂无直播" : viewModel.emptyTitle, systemImage: "play.tv",
                    message: viewModel.hasMore ? "继续加载以查看后续直播间。" : "下拉刷新或稍后再来看看。"
                ).frame(maxWidth: .infinity).padding(.top, 76)
            } else {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(viewModel.rooms) { room in roomLink(for: room) }
                }
            }
        }
    }
    @ViewBuilder private func roomLink(for room: LiveRoom) -> some View {
        if let openLiveRoom {
            Button {
                openLiveRoom(room)
            } label: {
                LiveRoomCard(room: room)
            }.buttonStyle(.plain).accessibilityIdentifier("live.feed.card.\(room.id)")
        } else {
            NavigationLink(value: room) { LiveRoomCard(room: room) }.buttonStyle(.plain)
                .accessibilityIdentifier("live.feed.card.\(room.id)")
        }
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
                    if let message = viewModel.loadMoreMessage { LiveFeedFooter(text: message, showsProgress: false) }
                    if viewModel.hasMore {
                        Button(viewModel.loadMoreMessage == nil ? "加载更多" : "继续加载") {
                            Task { await viewModel.loadMore() }
                        }.font(.footnote).frame(minHeight: 44).disabled(viewModel.state.isLoading)
                            .accessibilityIdentifier("live.feed.loadMore")
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: 44).padding(.top, 8).onScrollVisibilityChange(threshold: 0.5) {
                isVisible in
                guard isVisible, viewModel.loadMoreMessage == nil else { return }
                Task { await viewModel.loadMore() }
            }
        }
    }
}

struct LiveFeedSkeletonList: View {
    var columnCount: Int = 2
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 12), count: max(columnCount, 1)) }
    var body: some View {
        SkeletonLoadingContainer {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(0..<max(6, columnCount * 3), id: \.self) { _ in LiveRoomSkeletonCard() }
            }
        }.padding(.bottom, 22).allowsHitTesting(false)
    }
}

struct LiveFeedFooter: View {
    let text: String
    let showsProgress: Bool
    var body: some View {
        HStack(spacing: 8) {
            if showsProgress { ProgressView().controlSize(.small) }
            Text(text).font(.footnote).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).padding(.vertical, 10)
    }
}

struct LiveRoomCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let room: LiveRoom
    private var title: String { room.title.nilIfEmpty ?? "直播间" }
    private var anchorName: String { room.uname.nilIfEmpty ?? "UP 主" }
    private func coverThumbnail(_ raw: String?) -> URL? {
        raw.map { $0.biliCoverThumbnailURL(width: 420, height: 236) }.flatMap(URL.init(string:))
    }
    private var avatarFallbackURL: URL? {
        room.face.flatMap { URL(string: $0.normalizedBiliURL().biliAvatarThumbnailURL(size: 240)) }
    }
    var body: some View {
        let candidates = room.coverCandidates
        VStack(alignment: .leading, spacing: 8) {
            Color.gray.opacity(0.14).aspectRatio(16 / 10, contentMode: .fit).overlay {
                CachedRemoteImage(
                    url: coverThumbnail(candidates.first), fallbackURL: coverThumbnail(candidates.dropFirst().first),
                    targetPixelSize: 420, animatesAppearance: false) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    coverFallbackPlaceholder
                }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            }.videoCardBorderedCover(cornerRadius: 16)
            VStack(alignment: .leading, spacing: 5) {
                StableVideoTitleText(title, style: .homeCompact).frame(
                    minHeight: StableVideoTitleText.minimumTwoLineHeight(
                        for: .homeCompact, dynamicTypeSize: dynamicTypeSize), alignment: .topLeading
                ).frame(maxWidth: .infinity, alignment: .leading)
                Text(anchorName).appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                    .foregroundStyle(CommentPalette.authorName).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.bottom, 10)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .videoCardBorderedSurface(cornerRadius: 16, showsShadow: false, usesGroupedSurface: true)
            .contentShape(Rectangle()).accessibilityElement(children: .combine)
            .accessibilityLabel("\(title)，\(anchorName)")
    }
    @ViewBuilder private var coverFallbackPlaceholder: some View {
        let base = Color.gray.opacity(0.14).overlay {
            Image(systemName: "play.tv").font(.title3).foregroundStyle(.secondary)
        }
        if let avatarFallbackURL {
            CachedRemoteImage(url: avatarFallbackURL, targetPixelSize: 420, animatesAppearance: false) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                base
            }
        } else { base }
    }
}
