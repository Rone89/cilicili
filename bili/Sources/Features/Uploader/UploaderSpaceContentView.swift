import SwiftUI

nonisolated private struct UploaderViewportGeometry: Equatable, Sendable {
    let safeSize: CGSize
    let trailingChromeClearance: CGFloat
}

struct UploaderSpaceContentView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var dependencies: AppDependencies
    let owner: VideoOwner
    @ObservedObject var viewModel: UploaderViewModel
    let allowsPullToRefresh: Bool
    var horizontalInset: CGFloat = 20
    @State private var selectedSection: UploaderSpaceSection = .home
    @State private var containerSize: CGSize = .zero
    @State private var trailingChromeClearance: CGFloat = 0

    private var contentWidth: CGFloat {
        containerSize.width
    }

    private var viewportHeight: CGFloat {
        containerSize.height > 0 ? containerSize.height : 900
    }

    private var effectiveHorizontalInset: CGFloat {
        contentWidth > 0
            ? AdaptiveLayoutPolicy.horizontalInset(
                for: contentWidth,
                horizontalSizeClass: horizontalSizeClass,
                containerHeight: viewportHeight,
                adaptiveEnabled: true
            )
            : horizontalInset
    }

    private var metrics: HomeFeedLayoutMetrics {
        HomeFeedLayoutMetrics(
            mode: .doubleColumn,
            containerWidth: contentWidth,
            viewportHeight: viewportHeight,
            horizontalSizeClass: horizontalSizeClass,
            standardHorizontalInset: effectiveHorizontalInset
        )
    }

    private var dynamicsContentWidth: CGFloat {
        AdaptiveLayoutPolicy.centeredContentWidth(
            containerWidth: contentWidth,
            maxContentWidth: AdaptiveLayoutPolicy.readingColumnMaxWidth,
            horizontalInset: effectiveHorizontalInset
        )
    }

    private let visibleBannerHeight: CGFloat = 120

    private var backgroundURL: URL? {
        let overview = viewModel.spaceOverview
        let source = colorScheme == .dark
            ? overview?.nightBackgroundURL ?? overview?.backgroundURL : overview?.backgroundURL
        return source.flatMap { URL(string: $0.biliImageThumbnailURL(maxSide: 960)) }
    }

    var body: some View {
        GeometryReader { geometry in
            scrollContent
                .background(alignment: .top) {
                    if let backgroundURL {
                        // Outside the ScrollView: pull-to-refresh moves content, never the banner.
                        CachedRemoteImage(url: backgroundURL, targetPixelSize: 960) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Rectangle().fill(.quaternary)
                        }
                        .frame(width: geometry.size.width,
                               height: visibleBannerHeight + geometry.safeAreaInsets.top)
                        .clipped()
                        .offset(y: -geometry.safeAreaInsets.top)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                }
        }
        .background(.background)
        .nativeTopNavigationChrome()
        .task { await viewModel.loadInitial() }
        .task(id: selectedSection) {
            switch selectedSection {
            case .home: break
            case .videos: await viewModel.loadVideosIfNeeded()
            case .dynamics: await viewModel.loadDynamicsIfNeeded()
            case .favorites: await viewModel.loadOwnSpaceFavorites(requiresCompleteList: true)
            case .bangumi: await viewModel.loadOwnBangumiList()
            }
        }
        .toolbar {
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Picker("空间内容", selection: $selectedSection) {
                    ForEach(viewModel.spaceSections) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: contentWidth > 0 ? min(320, max(contentWidth - 40, 1)) : 280)
                .accessibilityIdentifier("uploader.space.sections")
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: URL(string: "https://space.bilibili.com/\(owner.mid)")!) {
                    Label("分享个人空间", systemImage: "square.and.arrow.up")
                }
                .labelStyle(.iconOnly)
                .tint(.primary)
                .accessibilityLabel("分享个人空间")
            }
        }
    }

    @ViewBuilder private var scrollContent: some View {
        if allowsPullToRefresh {
            baseScrollContent.refreshable { await refreshSelectedSection() }
        } else { baseScrollContent }
    }

    private var baseScrollContent: some View {
        ScrollView {
            VStack(spacing: 0) {
                if backgroundURL != nil {
                    Color.clear.frame(height: visibleBannerHeight)
                        .accessibilityHidden(true)
                }
                LazyVStack(alignment: .leading, spacing: 18) {
                    UploaderSpaceHeaderView(owner: owner, viewModel: viewModel, horizontalInset: effectiveHorizontalInset)
                        .padding(.top, backgroundURL == nil ? 12 : 14)
                        .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
                    selectedContent
                }
                .padding(.trailing, trailingChromeClearance)
                .padding(.bottom, 24)
                .background(.background)
            }
        }
        .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false)
        .onGeometryChange(for: UploaderViewportGeometry.self) { proxy in
            UploaderViewportGeometry(
                safeSize: AdaptiveLayoutPolicy.safeContentSize(for: proxy),
                trailingChromeClearance: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
            )
        } action: { geometry in
            let roundedSize = CGSize(
                width: geometry.safeSize.width,
                height: geometry.safeSize.height.rounded(.down)
            )
            if abs(roundedSize.width - containerSize.width) > 0.5
                || abs(roundedSize.height - containerSize.height) > 0.5 {
                containerSize = roundedSize
            }
            if abs(trailingChromeClearance - geometry.trailingChromeClearance) > 0.5 {
                trailingChromeClearance = geometry.trailingChromeClearance
            }
        }
    }

    @ViewBuilder private var selectedContent: some View {
        switch selectedSection {
        case .home:
            UploaderSpaceOverviewContent(viewModel: viewModel, metrics: metrics) { selectedSection = $0 }
                .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
        case .videos:
            UploaderVideosSection(viewModel: viewModel, metrics: metrics)
                .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
        case .dynamics:
            UploaderDynamicsSection(api: dependencies.api, viewModel: viewModel,
                                   contentWidth: dynamicsContentWidth,
                                   horizontalInset: effectiveHorizontalInset)
                .adaptiveReadableWidth()
        case .favorites:
            ownFavoritesContent
                .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
        case .bangumi:
            ownBangumiContent
                .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth)
        }
    }

    private func refreshSelectedSection() async {
        switch selectedSection {
        case .home:
            await viewModel.loadSpaceOverview(force: true)
            await viewModel.loadFavoriteFolderPreviews(folderIDs: Array((viewModel.favoritePreview?.items ?? []).prefix(2)).map { $0.folder.id }, force: true)
        case .videos: await viewModel.refresh()
        case .dynamics: await viewModel.refreshDynamics()
        case .favorites:
            await viewModel.loadOwnSpaceFavorites(force: true, requiresCompleteList: true)
            await viewModel.loadFavoriteFolderPreviews(folderIDs: (viewModel.ownSpaceFavorites?.items ?? []).map { $0.folder.id }, force: true)
        case .bangumi: await viewModel.loadOwnBangumiList(force: true)
        }
    }

    private var ownFavoritesContent: some View {
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(viewModel.ownSpaceFavorites?.items ?? [], id: \.folder.id) { item in
                UploaderFavoriteFolderPreviewCard(item: item, viewModel: viewModel)
            }
            ownLibraryStatus("收藏", state: viewModel.ownSpaceFavoritesState,
                             isEmpty: viewModel.ownSpaceFavorites?.items.isEmpty != false) {
                await viewModel.loadOwnSpaceFavorites(force: true, requiresCompleteList: true)
            }
        }
        .padding(.horizontal, effectiveHorizontalInset)
        .task(id: viewModel.ownSpaceFavorites?.items.map { $0.folder.id }) {
            await viewModel.loadFavoriteFolderPreviews(folderIDs: (viewModel.ownSpaceFavorites?.items ?? []).map { $0.folder.id })
        }
    }

    private var ownBangumiContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !viewModel.ownBangumiItems.isEmpty {
                UploaderSpaceBangumiGrid(items: viewModel.ownBangumiItems) { seasonID in
                    await viewModel.loadMoreOwnBangumiIfNeeded(seasonID: seasonID)
                }
            }
            ownLibraryStatus("追番", state: viewModel.ownBangumiListState,
                             isEmpty: viewModel.ownBangumiItems.isEmpty) {
                await viewModel.loadOwnBangumiList(force: true)
            }
            if viewModel.ownBangumiLoadMoreState.isLoading {
                InlineLoadingStateView(title: "正在加载更多追番")
            } else if case .failed(let message) = viewModel.ownBangumiLoadMoreState {
                ErrorStateView(title: "更多追番加载失败", message: message) {
                    Task { await viewModel.loadMoreOwnBangumi() }
                }
            } else if viewModel.ownBangumiHasMore {
                Button("加载更多追番") { Task { await viewModel.loadMoreOwnBangumi() } }
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, effectiveHorizontalInset)
    }

    @ViewBuilder private func ownLibraryStatus(
        _ title: String, state: LoadingState, isEmpty: Bool, retry: @escaping () async -> Void
    ) -> some View {
        if state == .idle || state.isLoading {
            InlineLoadingStateView(title: "正在加载\(title)")
        } else if case .failed(let message) = state {
            ErrorStateView(title: "\(title)加载失败", message: message) { Task { await retry() } }
        } else if isEmpty {
            EmptyStateView(title: "暂无\(title)", systemImage: title == "收藏" ? "folder" : "play.rectangle",
                           message: "下拉刷新后再试。")
                .frame(maxWidth: .infinity)
        }
    }
}

private struct UploaderSpaceOverviewContent: View {
    @ObservedObject var viewModel: UploaderViewModel
    let metrics: HomeFeedLayoutMetrics
    let showSection: (UploaderSpaceSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if case .failed(let message) = viewModel.spaceOverviewState {
                ErrorStateView(title: "主页概览加载失败", message: message) {
                    Task { await viewModel.loadSpaceOverview(force: true) }
                }
                .padding(.horizontal, metrics.feedHorizontalPadding)
            }
            if let overview = viewModel.spaceOverview {
                videoSection("投稿", group: overview.archive, defaultMID: viewModel.seedOwner.mid, limit: 4,
                             showMore: true)
            }
            favoritesSection()
            if let overview = viewModel.spaceOverview {
                videoSection("最近点赞的视频", group: overview.likes, defaultMID: 0, limit: 2,
                             isPublic: overview.privacy?.likesVisible)
                videoSection("最近投币的视频", group: overview.coins, defaultMID: 0, limit: 2,
                             isPublic: overview.privacy?.coinsVisible)
            }
            bangumiSection()
            if let overview = viewModel.spaceOverview {
                if !overview.hasPreviewContent && !viewModel.isOwnSpace {
                    EmptyStateView(title: "暂无内容概览", systemImage: "person.crop.rectangle",
                                   message: "可切换到动态或投稿查看公开内容。")
                        .frame(maxWidth: .infinity)
                }
            } else if viewModel.spaceOverviewState.isLoading {
                HomeFeedSkeletonSection(metrics: metrics)
            }
        }
    }

    @ViewBuilder private func videoSection(
        _ title: String, group: UploaderSpaceVideoGroup?, defaultMID: Int, limit: Int,
        isPublic: Bool? = nil, showMore: Bool = false
    ) -> some View {
        let videos = group?.items.compactMap { $0.video(defaultMID: defaultMID) } ?? []
        if !videos.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                heading(title, count: group?.count, isPublic: isPublic, moreSection: showMore ? .videos : nil)
                LazyVGrid(columns: metrics.feedColumns, spacing: metrics.feedSpacing) {
                    ForEach(Array(videos.prefix(limit).enumerated()), id: \.offset) { _, video in
                        VideoRouteLink(video) {
                            HomeFeedVideoCardLabel(metrics: metrics, display: VideoCardDisplayModel(video: video),
                                                   showsAuthorIdentity: false, usesGenericAuthorIcon: false)
                        }
                    }
                }
            }
            .padding(.horizontal, metrics.feedHorizontalPadding)
        }
    }

    private func heading(_ title: String, count: Int?, isPublic: Bool? = nil, moreSection: UploaderSpaceSection? = nil) -> some View {
        HStack {
            Text(title).font(.headline)
            if let count { Text(BiliFormatters.compactCount(count)).foregroundStyle(.secondary) }
            if viewModel.isOwnSpace, isPublic == false {
                Image(systemName: "eye.slash").foregroundStyle(.secondary).accessibilityLabel("仅自己可见")
            }
            Spacer(minLength: 0)
            if let section = moreSection {
                if viewModel.spaceSections.contains(section) {
                    Button { showSection(section) } label: { Label("查看更多", systemImage: "chevron.right") }
                        .font(.subheadline)
                } else if section == .favorites || section == .bangumi {
                    NavigationLink {
                        UploaderSpaceLibraryPage(owner: viewModel.seedOwner,
                                                 kind: section == .favorites ? .favorites : .bangumi)
                    } label: { Label("查看更多", systemImage: "chevron.right") }
                    .font(.subheadline)
                }
            }
        }
    }

    @ViewBuilder private func favoritesSection() -> some View {
        let favorites = viewModel.favoritePreview
        if let favorites, favorites.items.contains(where: { $0.folder.id > 0 }) {
            VStack(alignment: .leading, spacing: 12) {
                heading("收藏", count: favorites.count, isPublic: viewModel.spaceOverview?.privacy?.favoritesVisible,
                        moreSection: .favorites)
                ForEach(Array(favorites.items.prefix(2).enumerated()), id: \.offset) { _, item in
                    if item.folder.id > 0 {
                        UploaderFavoriteFolderPreviewCard(item: item, viewModel: viewModel)
                    }
                }
            }
            .padding(.horizontal, metrics.feedHorizontalPadding)
            .task(id: Array(favorites.items.prefix(2)).map { $0.folder.id }) {
                await viewModel.loadFavoriteFolderPreviews(folderIDs: Array(favorites.items.prefix(2)).map { $0.folder.id })
            }
        }
        moduleStatus("收藏", hasItems: favorites?.items.contains(where: { $0.folder.id > 0 }) == true,
                     state: viewModel.ownSpaceFavoritesState,
                     decodingFailed: viewModel.spaceOverview?.favoritesDecodingFailed == true) {
            await viewModel.loadOwnSpaceFavorites(force: true)
        }
    }

    @ViewBuilder private func bangumiSection() -> some View {
        let items = viewModel.bangumiPreview?.items.filter { $0.seasonID != nil } ?? []
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                heading("追番", count: viewModel.bangumiPreview?.count, isPublic: viewModel.spaceOverview?.privacy?.bangumiVisible,
                        moreSection: .bangumi)
                UploaderSpaceBangumiGrid(items: Array(items.prefix(3)))
            }
            .padding(.horizontal, metrics.feedHorizontalPadding)
        }
        moduleStatus("追番", hasItems: !items.isEmpty, state: viewModel.ownSpaceBangumiState,
                     decodingFailed: viewModel.spaceOverview?.bangumiDecodingFailed == true) {
            await viewModel.loadOwnSpaceBangumi(force: true)
        }
    }

    @ViewBuilder private func moduleStatus(
        _ title: String, hasItems: Bool, state: LoadingState, decodingFailed: Bool,
        retry: @escaping () async -> Void
    ) -> some View {
        if viewModel.isOwnSpace {
            if case .failed(let message) = state {
                ErrorStateView(title: "\(title)加载失败", message: message) { Task { await retry() } }
                    .padding(.horizontal, metrics.feedHorizontalPadding)
            } else if !hasItems, state == .loaded {
                VStack(alignment: .leading, spacing: 8) {
                    heading(title, count: 0)
                    Text("暂无\(title)").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.horizontal, metrics.feedHorizontalPadding)
            } else if !hasItems, state.isLoading {
                ProgressView("正在加载\(title)").frame(maxWidth: .infinity)
            }
        } else if decodingFailed {
            Text("\(title)数据暂时无法解析，请刷新重试。")
                .font(.subheadline).foregroundStyle(.secondary)
                .padding(.horizontal, metrics.feedHorizontalPadding)
        }
    }
}
