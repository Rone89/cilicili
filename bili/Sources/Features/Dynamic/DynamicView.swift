import Combine
import SwiftUI
import UIKit

struct DynamicView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    var body: some View {
        DynamicContentRoot(
            api: dependencies.api, libraryStore: dependencies.libraryStore, sessionStore: dependencies.sessionStore)
    }
}

struct DynamicContentRoot: View {
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isRootTabContent) private var isRootTabContent
    let api: BiliAPIClient
    let libraryStore: LibraryStore
    @ObservedObject var sessionStore: SessionStore
    @StateObject private var runtimeSettings: DynamicRuntimeSettingsStore
    @StateObject private var holder: DynamicViewModelHolder
    @StateObject private var titleState = FeedChromeTitleState()
    @State private var selectedFeed: DynamicFeedKind
    @State private var selectedUP: VideoOwner?
    @State private var showsUPSelector = false
    init(api: BiliAPIClient, libraryStore: LibraryStore, sessionStore: SessionStore) {
        self.api = api
        self.libraryStore = libraryStore
        self.sessionStore = sessionStore
        _runtimeSettings = StateObject(wrappedValue: DynamicRuntimeSettingsStore(libraryStore: libraryStore))
        _holder = StateObject(
            wrappedValue: DynamicViewModelHolder(api: api, libraryStore: libraryStore, sessionStore: sessionStore))
        _selectedFeed = State(initialValue: libraryStore.visibleDynamicFeedKinds.first ?? .all)
    }
    private var visibleFeedKinds: [DynamicFeedKind] { runtimeSettings.visibleDynamicFeedKinds }
    private var visibleLayoutModes: [DynamicFeedLayoutMode] { runtimeSettings.visibleDynamicFeedLayoutModes }
    private var usesRootNavigationToolbar: Bool { isRootTabContent }
    var body: some View {
        Group {
            if selectedFeed == .up, selectedUP == nil {
                GeometryReader { proxy in
                    let safeSize = AdaptiveLayoutPolicy.safeContentSize(for: proxy)
                    let trailingChromeClearance = AdaptiveLayoutPolicy.duoFoldedTrailingChromeClearance(for: proxy)
                    let metrics = DynamicFeedLayoutGeometry.resolve(
                        containerSize: safeSize, horizontalSizeClass: horizontalSizeClass,
                        layoutMode: runtimeSettings.dynamicFeedLayoutMode)
                    ScrollView {
                        VStack(spacing: 0) {
                            if let strip = holder.topUploaderStripViewModel {
                                FollowedLiveStrip(
                                    items: strip.topUploaderStripItems, isLoading: strip.isTopUploaderStripLoading)
                            }
                            ContentUnavailableView {
                                Label("选择 UP 主", systemImage: "person.crop.circle")
                            } description: {
                                Text(sessionStore.isLoggedIn ? "选择一个 UP 主，查看 TA 的动态。" : "登录后可选择 UP 主查看动态。")
                            } actions: {
                                Button {
                                    Haptics.light()
                                    showsUPSelector = true
                                } label: {
                                    Label("选择 UP 主", systemImage: "person.crop.circle.badge.checkmark")
                                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintFillColor)
                                    .disabled(!sessionStore.isLoggedIn)
                            }
                        }.adaptiveCenteredFeedContainer(
                            maxWidth: nil, fixedWidth: metrics.contentWidth, horizontalInset: metrics.horizontalInset,
                            trailingChromeClearance: trailingChromeClearance)
                    }.modifier(DynamicAdaptiveBottomPadding(isRegularWidth: horizontalSizeClass == .regular))
                        .duoCoverFullWidthContainer().nativeTopScrollEdgeEffect(hidesRootNavigationTitle: false).task {
                            holder.topUploaderStripViewModel?.loadTopUploaderStripIfNeeded()
                        }
                }
            } else if let viewModel = holder.viewModel {
                DynamicFeedScreenContent(
                    api: api, viewModel: viewModel,
                    topUploaderStripViewModel: holder.topUploaderStripViewModel ?? viewModel,
                    isLoggedIn: sessionStore.isLoggedIn, layoutMode: runtimeSettings.dynamicFeedLayoutMode,
                    selectedUP: selectedFeed == .up ? selectedUP : nil, onChooseUP: { showsUPSelector = true },
                    titleState: titleState)
            } else {
                DynamicInitialFeedContent(
                    isLoggedIn: sessionStore.isLoggedIn, layoutMode: runtimeSettings.dynamicFeedLayoutMode)
            }
        }.contentMargins(.top, usesRootNavigationToolbar ? 12 : 0, for: .scrollContent).safeAreaInset(
            edge: .top, spacing: usesRootNavigationToolbar ? 0 : 12
        ) {
            if !usesRootNavigationToolbar {
                DynamicTopBar(
                    titleState: titleState, kinds: visibleFeedKinds, currentKind: selectedFeed,
                    layoutMode: runtimeSettings.dynamicFeedLayoutMode, visibleLayoutModes: visibleLayoutModes,
                    onSelect: { selectedFeed = $0 },
                    onSelectLayoutMode: { libraryStore.setDynamicFeedLayoutMode($0) },
                    onSetLayoutModeVisible: { libraryStore.setDynamicFeedLayoutMode($0, isVisible: $1) })
            }
        }.toolbarVisibility(
            usesRootNavigationToolbar ? .visible : (isRootTabContent ? .hidden : .visible), for: .navigationBar
        ).toolbarTitleDisplayMode(.inline).rootFloatingFeedTitle(
            selectedFeed.pageTitle, state: titleState, accessibilityID: "dynamic.feed.title",
            isEnabled: usesRootNavigationToolbar
        ).toolbar {
            if usesRootNavigationToolbar && visibleLayoutModes.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    DynamicLayoutModeMenu(
                        layoutMode: runtimeSettings.dynamicFeedLayoutMode, visibleModes: visibleLayoutModes,
                        usesGlassCircle: false, onSelect: { libraryStore.setDynamicFeedLayoutMode($0) },
                        onSetModeVisible: { libraryStore.setDynamicFeedLayoutMode($0, isVisible: $1) })
                }
            }
            if usesRootNavigationToolbar && visibleFeedKinds.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    DynamicFeedKindMenu(
                        kinds: visibleFeedKinds, current: selectedFeed, usesGlassCircle: false,
                        onSelect: { selectedFeed = $0 })
                }
            }
        }.onChange(of: selectedFeed) { _, kind in
            titleState.reset()
            if kind == .up, selectedUP == nil, sessionStore.isLoggedIn { showsUPSelector = true }
        }.onChange(of: runtimeSettings.visibleDynamicFeedKinds) { _, kinds in
            guard !kinds.contains(selectedFeed) else { return }
            showsUPSelector = false
            selectedUP = nil
            selectedFeed = kinds.first ?? .all
        }.onAppear {
            if visibleFeedKinds.count <= 1, selectedFeed == .up, selectedUP == nil, sessionStore.isLoggedIn {
                showsUPSelector = true
            }
        }.task(id: DynamicFeedQuery(kind: selectedFeed, hostMID: selectedUP?.mid)) {
            await Task.yield()
            guard !Task.isCancelled, selectedFeed != .up || selectedUP != nil else { return }
            holder.selectFeed(
                selectedFeed, hostMID: selectedFeed == .up ? selectedUP?.mid : nil, api: api,
                libraryStore: libraryStore, sessionStore: sessionStore)
        }.onChange(
            of: DynamicFeedAccountContext(
                mainCredentialVersion: sessionStore.playbackCredentialVersion,
                dynamicFeedCredentialVersion: sessionStore.dynamicFeedAccountCredentialVersion,
                multiAccountEnabled: libraryStore.multiAccountEnabled)
        ) { _, _ in
            showsUPSelector = false
            selectedUP = nil
            selectedFeed = visibleFeedKinds.first ?? .all
            holder.reconfigure(api: api, libraryStore: libraryStore, sessionStore: sessionStore)
        }.sheet(isPresented: $showsUPSelector) {
            DynamicUPSelector(
                api: api, recentOwners: holder.topUploaderStripViewModel?.topUploaderStripItems.map(\.owner) ?? []
            ) { selectedUP = $0 }.softTopScrollEdgeContainer()
        }
    }
}

private struct DynamicFeedAccountContext: Equatable {
    let mainCredentialVersion, dynamicFeedCredentialVersion: Int
    let multiAccountEnabled: Bool
}

extension View {
    @ViewBuilder func dynamicLoadMoreTask<ID: Equatable>(if condition: Bool, id: ID, action: @escaping () async -> Void)
        -> some View
    { if condition { task(id: id) { await action() } } else { self } }
}

// MARK: - Top Bar & Menus

struct DynamicTopBar: View {
    private static let controlHeight: CGFloat = 44
    @ObservedObject var titleState: FeedChromeTitleState
    let kinds: [DynamicFeedKind]
    let currentKind: DynamicFeedKind
    var layoutMode: DynamicFeedLayoutMode = LibraryStore.defaultDynamicFeedLayoutMode
    var visibleLayoutModes: [DynamicFeedLayoutMode] = DynamicFeedLayoutMode.defaultOrder
    let onSelect: (DynamicFeedKind) -> Void
    var onSelectLayoutMode: ((DynamicFeedLayoutMode) -> Void)?
    var onSetLayoutModeVisible: ((DynamicFeedLayoutMode, Bool) -> Void)?
    var body: some View {
        HStack(spacing: 10) {
            if titleState.progress <= 0.9 {
                let progress = titleState.progress
                Text(currentKind.pageTitle).appTypography(.pageTitle, fallback: .largeTitle.bold()).foregroundStyle(
                    .primary
                ).lineLimit(1).minimumScaleFactor(0.75).fixedSize(horizontal: true, vertical: false).offset(
                    y: -progress * FeedChromeTitleState.slideDistance
                ).opacity(1 - progress).accessibilityIdentifier("dynamic.feed.title").accessibilityAddTraits(.isHeader)
                    .allowsHitTesting(false)
            }
            Spacer(minLength: 8)
            if let onSelectLayoutMode, visibleLayoutModes.count > 1 {
                DynamicLayoutModeMenu(
                    layoutMode: layoutMode, visibleModes: visibleLayoutModes, usesGlassCircle: true,
                    onSelect: onSelectLayoutMode, onSetModeVisible: onSetLayoutModeVisible)
            }
            if kinds.count > 1 {
                DynamicFeedKindMenu(kinds: kinds, current: currentKind, usesGlassCircle: true, onSelect: onSelect)
            }
        }.padding(.horizontal, 16).frame(height: Self.controlHeight).frame(maxWidth: .infinity)
    }
}

private struct DynamicLayoutModeMenu: View {
    let layoutMode: DynamicFeedLayoutMode
    var visibleModes: [DynamicFeedLayoutMode] = DynamicFeedLayoutMode.defaultOrder
    let usesGlassCircle: Bool
    let onSelect: (DynamicFeedLayoutMode) -> Void
    var onSetModeVisible: ((DynamicFeedLayoutMode, Bool) -> Void)?
    @ViewBuilder var body: some View {
        let menu = Menu {
            Picker("信息流布局", selection: Binding(get: { layoutMode }, set: onSelect)) {
                ForEach(visibleModes) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
            if let onSetModeVisible {
                Divider()
                Menu("显示/隐藏样式", systemImage: "eye.slash") {
                    ForEach(DynamicFeedLayoutMode.defaultOrder) { mode in
                        let isVisible = visibleModes.contains(mode)
                        Button {
                            onSetModeVisible(mode, !isVisible)
                        } label: {
                            Label(mode.title, systemImage: isVisible ? "checkmark" : mode.systemImage)
                        }
                        .disabled(isVisible && visibleModes.count <= 1)
                    }
                }
            }
        } label: {
            if usesGlassCircle {
                Image(systemName: layoutMode.systemImage).frame(width: 44, height: 44)
            } else {
                Image(systemName: layoutMode.systemImage)
            }
        }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("切换信息流布局").accessibilityValue(layoutMode.title)
            .accessibilityIdentifier("dynamic.layoutMode.toggle")
        if usesGlassCircle { menu.biliGlassEffect(interactive: true, in: Circle()) } else { menu }
    }
}

private struct DynamicFeedKindMenu: View {
    let kinds: [DynamicFeedKind]
    let current: DynamicFeedKind
    let usesGlassCircle: Bool
    let onSelect: (DynamicFeedKind) -> Void
    @ViewBuilder var body: some View {
        let menu = Menu {
            Picker("切换动态选项", selection: Binding(get: { current }, set: { if $0 != current { onSelect($0) } })) {
                ForEach(kinds, id: \.self) { kind in Label(kind.title, systemImage: kind.systemImage).tag(kind) }
            }
        } label: {
            if usesGlassCircle {
                Image(systemName: current.systemImage).frame(width: 44, height: 44)
            } else {
                Image(systemName: current.systemImage)
            }
        }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("切换动态选项").accessibilityValue(current.title)
            .accessibilityIdentifier("dynamic.feedPicker")
        if usesGlassCircle { menu.biliGlassEffect(interactive: true, in: Circle()) } else { menu }
    }
}

// MARK: - Followed Live Strip

struct DynamicTopUploaderStripItem: Identifiable, Hashable {
    let owner: VideoOwner
    let liveRoom: LiveRoom?
    var id: String {
        if owner.mid > 0 { return "up-\(owner.mid)" }
        if let liveRoom { return "live-\(liveRoom.roomID)" }
        return "up-\(owner.name)"
    }
    var isLive: Bool { liveRoom != nil }
}

struct FollowedLiveStrip: View {
    let items: [DynamicTopUploaderStripItem]
    let isLoading: Bool
    var title = "最常访问"
    var isLoadingMore = false
    var onLoadMore: (() -> Void)?
    @Environment(\.openLiveRoomAction) private var openLiveRoom
    var body: some View {
        if !items.isEmpty || isLoading {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).appTypography(.homeCardAuthor, fallback: .footnote.weight(.semibold)).foregroundStyle(
                    CommentPalette.authorName
                ).accessibilityAddTraits(.isHeader).padding(.horizontal, 2)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        if items.isEmpty {
                            ForEach(0..<10, id: \.self) { _ in
                                VStack(spacing: 5) {
                                    SkeletonBlock(width: 48, height: 48, shape: .circle)
                                    SkeletonBlock(width: 42, height: 10, shape: .capsule)
                                }.frame(width: 60).accessibilityHidden(true)
                            }
                        } else {
                            ForEach(items) { item in stripItemLink(item) }
                            if let onLoadMore {
                                Button(action: onLoadMore) {
                                    if isLoadingMore { ProgressView() } else { Text("更多").font(.footnote) }
                                }.frame(minWidth: 44, minHeight: 44).disabled(isLoadingMore).accessibilityLabel(
                                    "加载更多关注直播")
                            }
                        }
                    }.padding(.horizontal, 2)
                }.scrollIndicators(.hidden).scrollClipDisabled()
            }.padding(.bottom, 10).transition(.opacity.combined(with: .move(edge: .top)))
        }
    }
    @ViewBuilder private func stripItemLink(_ item: DynamicTopUploaderStripItem) -> some View {
        let avatar = FollowedLiveAvatar(item: item)
        if let liveRoom = item.liveRoom {
            if let openLiveRoom {
                Button {
                    openLiveRoom(liveRoom)
                } label: {
                    avatar
                }.buttonStyle(.plain)
            } else {
                NavigationLink(value: liveRoom) { avatar }.buttonStyle(.plain)
            }
        } else if item.owner.mid > 0 {
            VideoOwnerRouteLink(owner: item.owner) { avatar }
        } else {
            avatar
        }
    }
}

private struct FollowedLiveAvatar: View {
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    let item: DynamicTopUploaderStripItem
    private var anchorName: String {
        let trimmed = item.owner.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "UP 主" : trimmed
    }
    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .bottom) {
                AvatarRemoteImage(urlString: item.owner.face, pixelSize: 96) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 44)).foregroundStyle(.tertiary)
                }.frame(width: 48, height: 48).clipShape(Circle()).overlay {
                    Circle().stroke(
                        item.isLive ? appTintFillColor : Color(.separator).opacity(0.32),
                        lineWidth: item.isLive ? 2 : 0.75)
                }.mediaShadow(.regular)
                if item.isLive {
                    Text("直播中").font(.caption2.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 6)
                        .padding(.vertical, 2).background(appTintFillColor, in: Capsule()).offset(y: 6)
                }
            }.padding(.bottom, item.isLive ? 3 : 0)
            Text(anchorName).appTypography(.compactAuthor, fallback: .caption2.weight(.semibold)).foregroundStyle(
                .primary
            ).lineLimit(1).frame(width: 62)
        }.frame(width: 64).accessibilityElement(children: .combine).accessibilityLabel(
            item.isLive ? "\(anchorName) 正在直播" : anchorName)
    }
}

// MARK: - UP Selector

struct DynamicUPSelector: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: DynamicUPSelectionModel
    @State private var searchText = ""
    let select: (VideoOwner) -> Void
    init(api: BiliAPIClient, recentOwners: [VideoOwner], select: @escaping (VideoOwner) -> Void) {
        _model = StateObject(wrappedValue: DynamicUPSelectionModel(api: api, recentOwners: recentOwners))
        self.select = select
    }
    var body: some View {
        let searching = !model.searchQuery.isEmpty
        let loading = searching ? model.isSearching : model.isLoading
        let error = searching ? model.searchErrorMessage : model.errorMessage
        let hasMore = searching ? model.searchHasMore : model.hasMore
        NavigationStack {
            List {
                ForEach(searching ? model.searchOwners : model.owners, id: \.mid) { owner in
                    Button {
                        select(owner)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            AvatarRemoteImage(urlString: owner.face, pixelSize: 96) {
                                Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.secondary)
                            }.frame(width: 40, height: 40).clipShape(Circle())
                            Text(owner.name).foregroundStyle(.primary)
                        }
                    }.accessibilityIdentifier("dynamic.up.select.\(owner.mid)")
                }
                if loading {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
                    if hasMore || error != nil {
                        Button(error != nil ? "重试" : (searching ? "加载更多搜索结果" : "加载更多关注的 UP")) {
                            Task { if searching { await model.loadSearch() } else { await model.loadMore() } }
                        }
                    } else if searching, model.searchOwners.isEmpty {
                        Text("未找到匹配的已关注 UP 主").foregroundStyle(.secondary)
                    } else if !searching, model.owners.isEmpty {
                        Text("暂无关注的 UP 主").foregroundStyle(.secondary)
                    }
                }
            }.searchable(
                text: Binding(
                    get: { searchText },
                    set: {
                        searchText = $0
                        model.updateSearchQuery($0)
                    }), prompt: "搜索全部已关注 UP 主"
            ).navigationTitle("选择 UP 主").navigationBarTitleDisplayMode(.inline).softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false).toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }.tint(.primary).foregroundStyle(.primary)
                    }
                }.toolbarVisibility(.hidden, for: .bottomBar).task { await model.loadInitial() }.task(id: model.searchQuery) {
                guard !model.searchQuery.isEmpty else { return }
                guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                await model.loadSearch()
            }
        }.appNativeNonVideoSheetSizing(kind: .detailContent, wideSizing: .form)
    }
}

@MainActor final class DynamicUPSelectionModel: ObservableObject {
    @Published private(set) var owners: [VideoOwner]
    @Published private(set) var isLoading = false
    @Published private(set) var hasMore = true
    @Published private(set) var errorMessage: String?
    @Published private(set) var searchQuery = ""
    @Published private(set) var searchOwners: [VideoOwner] = []
    @Published private(set) var isSearching = false
    @Published private(set) var searchHasMore = true
    @Published private(set) var searchErrorMessage: String?
    private let api: BiliAPIClient
    private var identity: String?
    private var nextPage = 1
    private var nextSearchPage = 1
    private var searchRequestID: UUID?
    init(api: BiliAPIClient, recentOwners: [VideoOwner]) {
        self.api = api
        var seen = Set<Int>()
        owners = recentOwners.filter { $0.mid > 0 && seen.insert($0.mid).inserted }
    }
    func loadInitial() async {
        guard identity == nil else { return }
        let context = await api.dynamicFeedRequestContext()
        guard !Task.isCancelled else { return }
        identity = context.cookieHeader
        if let mid = context.currentUserMID, context.isLoggedIn { append([VideoOwner(mid: mid, name: "我", face: nil)]) }
        await loadMore()
    }
    func loadMore() async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await api.fetchDynamicFollowings(page: nextPage)
            try Task.checkCancellation()
            let context = await api.dynamicFeedRequestContext()
            guard context.cookieHeader == identity else { throw CancellationError() }
            append(page.list.map(\.owner))
            hasMore = !page.list.isEmpty && (page.total > 0 ? nextPage * 50 < page.total : page.list.count == 50)
            nextPage += 1
        } catch is CancellationError { return } catch { errorMessage = error.localizedDescription }
    }
    func updateSearchQuery(_ text: String) {
        let keyword = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard keyword != searchQuery else { return }
        searchRequestID = nil
        searchQuery = keyword
        searchOwners = []
        nextSearchPage = 1
        searchHasMore = true
        searchErrorMessage = nil
        isSearching = !keyword.isEmpty
    }
    func loadSearch() async {
        guard !searchQuery.isEmpty, searchHasMore, searchRequestID == nil, !Task.isCancelled else { return }
        let keyword = searchQuery
        let requestID = UUID()
        searchRequestID = requestID
        isSearching = true
        searchErrorMessage = nil
        defer {
            if searchRequestID == requestID {
                searchRequestID = nil
                isSearching = false
            }
        }
        do {
            let context = await api.dynamicFeedRequestContext()
            guard identity == nil || context.cookieHeader == identity else { throw CancellationError() }
            guard searchRequestID == requestID, !Task.isCancelled else { return }
            let page = try await api.fetchDynamicFollowings(page: nextSearchPage, name: keyword)
            try Task.checkCancellation()
            let currentContext = await api.dynamicFeedRequestContext()
            guard currentContext.cookieHeader == context.cookieHeader, searchRequestID == requestID,
                searchQuery == keyword
            else { return }
            var seen = Set(searchOwners.map(\.mid))
            searchOwners += page.list.map(\.owner).filter { $0.mid > 0 && seen.insert($0.mid).inserted }
            searchHasMore =
                !page.list.isEmpty && (page.total > 0 ? nextSearchPage * 50 < page.total : page.list.count == 50)
            nextSearchPage += 1
        } catch is CancellationError { return } catch {
            if searchRequestID == requestID { searchErrorMessage = error.localizedDescription }
        }
    }
    private func append(_ incoming: [VideoOwner]) {
        var seen = Set(owners.map(\.mid))
        owners += incoming.filter { $0.mid > 0 && seen.insert($0.mid).inserted }
    }
}
