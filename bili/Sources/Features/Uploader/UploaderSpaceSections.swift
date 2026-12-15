import Combine
import SwiftUI

struct UploaderVideosSection: View {
    @ObservedObject var viewModel: UploaderViewModel
    let metrics: HomeFeedLayoutMetrics
    var onActionFeedback: ((Bool, String) -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(
                "投稿排序",
                selection: Binding(
                    get: { viewModel.videoOrder },
                    set: { order in
                        Haptics.light()
                        Task { await viewModel.changeVideoOrder(order) }
                    })
            ) { ForEach(UploaderVideoOrder.allCases) { order in Text(order.title).tag(order) } }.pickerStyle(.segmented)
                .disabled(viewModel.state.isLoading).accessibilityIdentifier("uploader.videos.sort").padding(
                    .horizontal, metrics.feedHorizontalPadding)
            if viewModel.videos.isEmpty {
                if viewModel.state.isLoading {
                    HomeFeedSkeletonSection(metrics: metrics).accessibilityLabel("正在加载投稿")
                } else if case .failed(let message) = viewModel.state {
                    ErrorStateView(title: "投稿加载失败", message: message) { Task { await viewModel.refresh() } }.frame(
                        maxWidth: .infinity
                    ).padding(.top, 60)
                } else {
                    EmptyStateView(title: "暂无投稿", systemImage: "film", message: "下拉刷新后再试。").frame(maxWidth: .infinity)
                        .padding(.top, 60)
                }
            } else {
                LazyVGrid(columns: metrics.feedColumns, spacing: metrics.feedSpacing) {
                    ForEach(viewModel.videos) { video in
                        VideoRouteLink(video) {
                            HomeFeedVideoCardLabel(
                                metrics: metrics, display: VideoCardDisplayModel(video: video),
                                showsAuthorIdentity: false, usesGenericAuthorIcon: false)
                        }.searchVideoContextMenu(
                            video: video, showsOwnerAction: false, showsWatchLaterAction: true,
                            onActionFeedback: onActionFeedback
                        ).task { await viewModel.loadMoreIfNeeded(current: video) }
                    }
                    if viewModel.state.isLoading {
                        InlineLoadingStateView(title: "正在加载更多").padding(.vertical, 8).gridCellColumns(
                            metrics.feedColumns.count)
                    } else if !viewModel.hasMoreVideos {
                        Text("没有更多投稿了").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(
                            .vertical, 14
                        ).gridCellColumns(metrics.feedColumns.count)
                    }
                }.frame(maxWidth: .infinity).padding(.horizontal, metrics.feedHorizontalPadding)
            }
        }
    }
}

struct UploaderDynamicsSection: View {
    let api: BiliAPIClient
    @ObservedObject var viewModel: UploaderViewModel
    let contentWidth: CGFloat
    let horizontalInset: CGFloat
    init(api: BiliAPIClient, viewModel: UploaderViewModel, contentWidth: CGFloat, horizontalInset: CGFloat = 16) {
        self.api = api
        self.viewModel = viewModel
        self.contentWidth = contentWidth
        self.horizontalInset = horizontalInset
    }
    var body: some View {
        let lastItemID = viewModel.dynamicItems.last?.id
        let cardWidth: CGFloat? = contentWidth > 0 ? contentWidth : nil
        LazyVStack(spacing: 0) {
            if viewModel.dynamicItems.isEmpty && viewModel.dynamicState.isLoading {
                DynamicFeedSkeletonList()
            } else if viewModel.dynamicItems.isEmpty {
                Group {
                    if case .failed(let message) = viewModel.dynamicState {
                        ErrorStateView(title: "动态加载失败", message: message) { Task { await viewModel.refreshDynamics() } }
                    } else {
                        EmptyStateView(title: "暂无动态", systemImage: "sparkles", message: "这个 UP 主还没有可展示的动态。")
                    }
                }.frame(maxWidth: .infinity).padding(.top, 60)
            } else {
                ForEach(viewModel.dynamicItems) { item in
                    VStack(spacing: 0) {
                        DynamicFeedCard(item: item, api: api, contentWidth: cardWidth).frame(maxWidth: .infinity)
                            .padding(.vertical, 16).dynamicLoadMoreTask(if: item.id == lastItemID, id: item.id) {
                                await viewModel.loadMoreDynamicsIfNeeded(current: item)
                            }
                        if item.id != lastItemID { Divider().padding(.leading, 66) }
                    }
                }
                Group {
                    if viewModel.dynamicState.isLoading {
                        InlineLoadingStateView(title: "正在加载更多").padding(.vertical, 8)
                    } else if viewModel.hasMoreDynamicItems {
                        Button {
                            Haptics.light()
                            Task { await viewModel.loadMoreDynamics() }
                        } label: {
                            Label("加载更多", systemImage: "chevron.down").font(.subheadline.weight(.semibold)).frame(
                                maxWidth: .infinity, minHeight: UploaderSpaceLayoutPolicy.minimumInteractiveHeight
                            ).foregroundStyle(.primary)
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                    } else {
                        Text("没有更多动态了").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(
                            .vertical, 14)
                    }
                }.padding(.top, 6)
            }
        }.padding(.horizontal, horizontalInset)
    }
}

private func uploaderAspectCover(_ urlString: String?, aspectRatio: CGFloat, cornerRadius: CGFloat) -> some View {
    Color.clear.aspectRatio(aspectRatio, contentMode: .fit).overlay {
        GeometryReader { geometry in
            CachedRemoteImage(
                url: urlString.flatMap { URL(string: $0.biliImageThumbnailURL(maxSide: 480)) }, targetPixelSize: 480
            ) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(.quaternary)
            }.frame(width: geometry.size.width, height: geometry.size.height).clipShape(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

struct UploaderFavoriteFolderRoute: Hashable { let folder: FavoriteFolder }

struct UploaderSpaceLibraryRoute: Hashable {
    let owner: VideoOwner
    let kind: UploaderSpaceLibraryKind
}

struct UploaderFavoriteFolderPreviewCard: View {
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.videoCoverAspectRatio) private var videoCoverAspectRatio
    let item: UploaderSpaceFavoritePreview
    @ObservedObject var viewModel: UploaderViewModel
    var containerWidth: CGFloat = 390
    private var entries: [AccountVideoEntry] { viewModel.favoriteFolderPreviews[item.folder.id] ?? [] }
    private var state: LoadingState { viewModel.favoriteFolderPreviewStates[item.folder.id] ?? .idle }
    private var slotCount: Int {
        UploaderSpaceLayoutPolicy.favoritePreviewSlotCount(
            containerWidth: containerWidth, isDuoUnfolded: isDuoUnfoldedInnerDisplay,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink(value: UploaderFavoriteFolderRoute(folder: item.folder)) {
                HStack(spacing: 8) {
                    Text(item.folder.displayTitle).font(.headline).foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        if let isPublic = item.isPublic { Text(isPublic ? "公开" : "私密") }
                        if let count = item.count ?? item.folder.mediaCount {
                            if item.isPublic != nil { Text("·") }
                            Text("\(count) 个内容").monospacedDigit()
                        }
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }.font(.caption).foregroundStyle(.secondary)
                }.frame(
                    maxWidth: .infinity, minHeight: UploaderSpaceLayoutPolicy.minimumInteractiveHeight,
                    alignment: .leading
                ).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("打开收藏夹内容")
            HStack(alignment: .top, spacing: 8) {
                ForEach(0..<slotCount, id: \.self) { index in
                    if entries.indices.contains(index) {
                        let entry = entries[index]
                        VideoRouteLink(entry.videoItem) {
                            VStack(alignment: .leading, spacing: 8) {
                                uploaderAspectCover(entry.pic, aspectRatio: videoCoverAspectRatio.ratio, cornerRadius: 8)
                                Text(entry.title).font(.caption).foregroundStyle(.primary).lineLimit(
                                    2, reservesSpace: true
                                ).frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(maxWidth: .infinity, alignment: .topLeading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    } else {
                        VStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(
                                Color(uiColor: .tertiarySystemFill)
                            ).aspectRatio(videoCoverAspectRatio.ratio, contentMode: .fit).overlay {
                                if index == 0, state == .idle || state.isLoading {
                                    ProgressView().accessibilityLabel("正在加载收藏预览")
                                }
                            }
                            Text(" ").font(.caption).lineLimit(2, reservesSpace: true).hidden()
                        }.frame(maxWidth: .infinity, alignment: .topLeading).accessibilityHidden(state == .loaded)
                    }
                }
            }
            if case .failed(let message) = state {
                HStack(alignment: .firstTextBaseline) {
                    Text("预览加载失败：\(message)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 4)
                    Button {
                        Task { await viewModel.loadFavoriteFolderPreviews(folderIDs: [item.folder.id], force: true) }
                    } label: {
                        Text("重试").font(.caption.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(appTintColor)
                }
            }
        }.padding(14).background(
            Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct UploaderSpaceBangumiGrid: View {
    @Environment(\.openPgcSeasonRouteAction) private var openSeason
    @Environment(\.isDuoUnfoldedInnerDisplay) private var isDuoUnfoldedInnerDisplay
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let items: [UploaderSpaceVideoPreview]
    var containerWidth: CGFloat = 390
    var loadMore: ((Int?) async -> Void)? = nil
    private var columnCount: Int {
        UploaderSpaceLayoutPolicy.bangumiGridColumnCount(
            containerWidth: containerWidth, isDuoUnfolded: isDuoUnfoldedInnerDisplay,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    }
    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: 0), alignment: .top), count: columnCount),
            alignment: .leading, spacing: 14
        ) { ForEach(items, id: \.seasonID) { item in seasonCell(item).task { await loadMore?(item.seasonID) } } }
        .padding(14).background(
            Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    @ViewBuilder private func seasonCell(_ item: UploaderSpaceVideoPreview) -> some View {
        if let id = item.seasonID {
            let route = PgcSeasonRoute(seasonID: id, title: item.archive.title, cover: item.archive.cover)
            let label = VStack(alignment: .leading, spacing: 6) {
                uploaderAspectCover(item.archive.cover, aspectRatio: 112.0 / 150.0, cornerRadius: 10)
                Text(item.archive.title).font(.caption).foregroundStyle(.primary).lineLimit(2, reservesSpace: true)
            }.frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading).contentShape(Rectangle())
            Group {
                if let openSeason {
                    Button {
                        openSeason(route)
                    } label: {
                        label
                    }
                } else {
                    NavigationLink(value: route) { label }
                }
            }.buttonStyle(.plain)
        }
    }
}

struct UploaderFavoriteFolderContentPage: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var sessionStore: SessionStore
    let folder: FavoriteFolder
    @State private var guestModeEnabledOverride: Bool?
    var body: some View {
        let _ = sessionStore.accountConfigurationVersion
        let _ = guestModeEnabledOverride ?? dependencies.libraryStore.guestModeEnabled
        UploaderFavoriteFolderList(folder: folder, api: dependencies.api).id(
            UploaderSpaceRequestIdentity(dependencies.api.requestSnapshot())
        ).onReceive(dependencies.libraryStore.$guestModeEnabled.removeDuplicates()) { enabled in
            if guestModeEnabledOverride != enabled { guestModeEnabledOverride = enabled }
        }
    }
}

private struct UploaderFavoriteFolderList: View {
    let folder: FavoriteFolder
    @StateObject private var model: UploaderFavoriteFolderViewModel
    init(folder: FavoriteFolder, api: BiliAPIClient) {
        self.folder = folder
        _model = StateObject(wrappedValue: UploaderFavoriteFolderViewModel(folderID: folder.id, api: api))
    }
    var body: some View {
        List {
            if model.entries.isEmpty {
                if model.state.isLoading {
                    LibraryLoadingRow(title: "正在加载收藏夹")
                } else if case .failed(let message) = model.state {
                    LibraryErrorRow(title: "收藏夹加载失败", message: message) { Task { await model.refresh() } }
                } else {
                    LibraryEmptyRow(title: "这个收藏夹还没有视频", systemImage: "folder")
                }
            } else {
                ForEach(model.entries) { item in
                    VideoRouteLink(item.videoItem) { LibraryVideoRow(item: item, timestampTitle: "收藏时间") }
                        .searchVideoContextMenu(video: item.videoItem)
                        .task {
                            await model.loadMoreIfNeeded(current: item)
                        }
                }
                if model.state.isLoading {
                    LibraryLoadingRow(title: "正在加载收藏夹")
                } else if case .failed(let message) = model.state {
                    LibraryErrorRow(title: "收藏夹刷新失败", message: message) { Task { await model.refresh() } }
                }
                if model.loadMoreState.isLoading {
                    LibraryLoadingRow(title: "正在加载更多收藏")
                } else if case .failed(let message) = model.loadMoreState {
                    LibraryErrorRow(title: "更多收藏加载失败", message: message) { Task { await model.loadMore() } }
                } else if model.hasMore {
                    LibraryLoadMoreTriggerRow(title: "正在加载更多收藏") { Task { await model.loadMore() } }
                }
            }
        }.standardPageHorizontalContentMargins().defersRemoteImageLoadsDuringFastScroll()
            .nativeTopScrollEdgeEffect().navigationTitle(folder.displayTitle)
            .navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.light()
                        Task { await model.refresh() }
                    } label: {
                        if model.state.isLoading {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("刷新", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                        }
                    }.disabled(
                        model.state.isLoading || model.loadMoreState.isLoading
                    ).tint(.primary).foregroundStyle(.primary).accessibilityLabel("刷新")
                }
            }.task { if model.state == .idle { await model.refresh() } }.refreshable { await model.refresh() }
    }
}

struct UploaderSpaceLibraryPage: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var sessionStore: SessionStore
    let owner: VideoOwner
    let kind: UploaderSpaceLibraryKind
    @State private var guestModeEnabledOverride: Bool?
    var body: some View {
        let _ = sessionStore.accountConfigurationVersion
        let _ = guestModeEnabledOverride ?? dependencies.libraryStore.guestModeEnabled
        UploaderSpaceLibraryContent(owner: owner, kind: kind, api: dependencies.api).id(
            UploaderSpaceRequestIdentity(dependencies.api.requestSnapshot())
        ).onReceive(dependencies.libraryStore.$guestModeEnabled.removeDuplicates()) { enabled in
            if guestModeEnabledOverride != enabled { guestModeEnabledOverride = enabled }
        }
    }
}

private struct UploaderSpaceLibraryContent: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appThemeTintColor) private var appTintColor
    let kind: UploaderSpaceLibraryKind
    @StateObject private var model: UploaderSpaceLibraryViewModel
    @State private var containerWidth: CGFloat = 390
    @State private var trailingChromeClearance: CGFloat = 0
    init(owner: VideoOwner, kind: UploaderSpaceLibraryKind, api: BiliAPIClient) {
        self.kind = kind
        _model = StateObject(wrappedValue: UploaderSpaceLibraryViewModel(owner: owner, kind: kind, api: api))
    }
    private var effectiveHorizontalInset: CGFloat {
        containerWidth > 0
            ? AdaptiveLayoutPolicy.horizontalInset(
                for: containerWidth, horizontalSizeClass: horizontalSizeClass, adaptiveEnabled: true)
            : LibraryStore.standardPageHorizontalInset
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if kind == .favorites {
                    ForEach(model.folders, id: \.folder.id) { item in
                        UploaderFavoriteFolderPreviewCard(
                            item: item, viewModel: model.previewModel, containerWidth: containerWidth)
                    }
                } else if !model.bangumi.isEmpty {
                    UploaderSpaceBangumiGrid(items: model.bangumi, containerWidth: containerWidth) { seasonID in
                        if seasonID == model.bangumi.last?.seasonID, model.loadMoreState == .idle {
                            await model.loadMore()
                        }
                    }
                }
                if model.state == .idle || model.state.isLoading {
                    InlineLoadingStateView(title: "正在加载\(kind.title)")
                } else if case .failed(let message) = model.state {
                    ErrorStateView(title: "\(kind.title)加载失败", message: message) { Task { await model.refresh() } }
                } else if model.folders.isEmpty && model.bangumi.isEmpty {
                    EmptyStateView(title: "暂无\(kind.title)", systemImage: "rectangle.stack", message: "下拉刷新后再试。").frame(
                        maxWidth: .infinity)
                }
                if model.loadMoreState.isLoading {
                    InlineLoadingStateView(title: "正在加载更多追番")
                } else if case .failed(let message) = model.loadMoreState {
                    ErrorStateView(title: "更多追番加载失败", message: message) { Task { await model.loadMore() } }
                } else if model.hasMore {
                    Button {
                        Task { await model.loadMore() }
                    } label: {
                        Text("加载更多追番").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(appTintColor)
                }
            }.adaptiveCenteredFeedContainer(
                maxWidth: AdaptiveLayoutPolicy.multiColumnFeedMaxWidth, horizontalInset: effectiveHorizontalInset,
                trailingChromeClearance: trailingChromeClearance
            ).padding(.vertical, 14).task(id: model.folders.map(\.folder.id)) {
                await model.previewModel.loadFavoriteFolderPreviews(folderIDs: model.folders.map(\.folder.id))
            }
        }.onGeometryChange(for: CGSize.self) { proxy in
            CGSize(
                width: AdaptiveLayoutPolicy.safeContentSize(for: proxy).width,
                height: AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy))
        } action: { _, metrics in
            if abs(metrics.width - containerWidth) > 0.5 { containerWidth = metrics.width }
            if abs(metrics.height - trailingChromeClearance) > 0.5 { trailingChromeClearance = metrics.height }
        }.nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false).navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline).toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.light()
                        Task { await refresh() }
                    } label: {
                        if model.state.isLoading {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("刷新", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                        }
                    }.disabled(
                        model.state.isLoading || model.loadMoreState.isLoading
                    ).tint(.primary).foregroundStyle(.primary).accessibilityLabel("刷新")
                }
            }.task { if model.state == .idle { await model.refresh() } }.refreshable { await refresh() }
    }
    private func refresh() async {
        await model.refresh()
        if kind == .favorites {
            await model.previewModel.loadFavoriteFolderPreviews(folderIDs: model.folders.map(\.folder.id), force: true)
        }
    }
}
