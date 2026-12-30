import Combine
import SwiftUI
import UIKit

@MainActor final class SearchHotSearchesObserver: ObservableObject {
    @Published private(set) var showsHotSearches: Bool?
    private weak var libraryStore: LibraryStore?
    private var cancellable: AnyCancellable?
    func currentValue(in libraryStore: LibraryStore) -> Bool {
        showsHotSearches ?? libraryStore.showsHotSearches
    }
    func bind(_ libraryStore: LibraryStore) {
        guard self.libraryStore !== libraryStore else { return }
        self.libraryStore = libraryStore
        if showsHotSearches != nil, showsHotSearches != libraryStore.showsHotSearches {
            showsHotSearches = libraryStore.showsHotSearches
        }
        cancellable = libraryStore.$showsHotSearches.removeDuplicates().dropFirst().sink { [weak self] value in
            guard let self, self.showsHotSearches != value else { return }
            self.showsHotSearches = value
        }
    }
}

struct SearchView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.isRootTabContent) private var isRootTabContent
    let accessoryStore: SearchBottomAccessoryStore
    @ObservedObject var holder: SearchViewModelHolder
    @Binding var searchText: String
    var isSearchFocused: FocusState<Bool>.Binding
    let activationRequestID: Int
    let usesTabBarSearchIntegration: Bool
    let onSubmit: () -> Void
    @State private var isSearching = false
    @State private var handledActivationRequestID = 0
    @StateObject private var titleState = FeedChromeTitleState()
    @StateObject private var hotSearchesObserver = SearchHotSearchesObserver()
    init(
        holder: SearchViewModelHolder, accessoryStore: SearchBottomAccessoryStore, searchText: Binding<String>,
        isSearchFocused: FocusState<Bool>.Binding, activationRequestID: Int = 0,
        usesTabBarSearchIntegration: Bool = false, onSubmit: @escaping () -> Void
    ) {
        self.holder = holder
        self.accessoryStore = accessoryStore
        _searchText = searchText
        self.isSearchFocused = isSearchFocused
        self.activationRequestID = activationRequestID
        self.usesTabBarSearchIntegration = usesTabBarSearchIntegration
        self.onSubmit = onSubmit
    }
    var body: some View {
        let showsFloatingTitle = isRootTabContent && (usesTabBarSearchIntegration || !isSearching)
        let base = searchContent(tracksFloatingTitle: showsFloatingTitle).rootFloatingFeedTitle(
            AppTab.search.title, state: titleState, accessibilityID: "search.feed.title", isEnabled: showsFloatingTitle,
            hasAttachedTopSearchBar: !usesTabBarSearchIntegration
        ).toolbar {
            if isRootTabContent, let viewModel = holder.viewModel {
                ToolbarItem(placement: .topBarTrailing) {
                    SearchFilterToolbarMenu(viewModel: viewModel, iconPointSize: 18)
                }
            }
        }.toolbarVisibility(.visible, for: .navigationBar).toolbarTitleDisplayMode(.inline).onAppear {
            hotSearchesObserver.bind(dependencies.libraryStore)
        }
        if usesTabBarSearchIntegration {
            base
        } else {
            base.searchable(
                text: $searchText, isPresented: $isSearching, placement: .automatic,
                prompt: holder.viewModel?.searchPrompt ?? "搜索"
            ).searchFocused(isSearchFocused).onChange(of: searchText) { _, newValue in
                if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !isSearching {
                    isSearching = true
                }
            }.onSubmit(of: .search) {
                isSearchFocused.wrappedValue = false
                if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    isSearching = false
                } else {
                    onSubmit()
                }
            }.onAppear { activateSearchIfRequested() }.onChange(of: activationRequestID) { _, _ in
                activateSearchIfRequested()
            }
        }
    }
    @ViewBuilder private func searchContent(tracksFloatingTitle: Bool) -> some View {
        if let viewModel = holder.viewModel {
            SearchContentView(
                viewModel: viewModel, showsHotSearches: hotSearchesObserver.currentValue(in: dependencies.libraryStore),
                accessoryStore: accessoryStore,
                titleState: tracksFloatingTitle ? titleState : nil, onDismissKeyboard: { isSearchFocused.wrappedValue = false },
                onFocusSearch: { isSearchFocused.wrappedValue = true })
        } else {
            SearchLoadingList().task { holder.configure(api: dependencies.api) }
        }
    }
    private func activateSearchIfRequested() {
        guard activationRequestID > 0, activationRequestID != handledActivationRequestID else { return }
        handledActivationRequestID = activationRequestID
        isSearching = true
        Task { @MainActor in
            await Task.yield()
            isSearchFocused.wrappedValue = true
            try? await Task.sleep(for: .milliseconds(80))
            if isSearching, !isSearchFocused.wrappedValue { isSearchFocused.wrappedValue = true }
        }
    }
}

struct SearchContentView: View {
    @Environment(\.isRootTabContent) private var isRootTabContent
    @ObservedObject var viewModel: SearchViewModel
    let showsHotSearches: Bool
    let accessoryStore: SearchBottomAccessoryStore
    var titleState: FeedChromeTitleState? = nil
    var onDismissKeyboard: (() -> Void)? = nil
    var onFocusSearch: (() -> Void)? = nil
    var body: some View {
        SearchListView(
            viewModel: viewModel, showsHotSearches: showsHotSearches, titleState: titleState,
            onDismissKeyboard: onDismissKeyboard, onFocusSearch: onFocusSearch
        ).toolbar {
            if !isRootTabContent {
                ToolbarItem(placement: .topBarTrailing) { SearchFilterToolbarMenu(viewModel: viewModel) }
            }
        }.overlay {
            if case .failed(let message) = viewModel.state, viewModel.results.isEmpty {
                ErrorStateView(
                    title: "搜索失败", message: message,
                    horizontalMargin: AdaptiveLayoutPolicy.compactHorizontalInset
                ) { Task { await viewModel.search() } }
            }
        }.task(id: viewModel.showsDiscovery) {
            accessoryStore.attach(viewModel)
            await viewModel.restoreDiscoveryState(loadHotSearches: showsHotSearches)
        }.onDisappear { accessoryStore.isSearchFocused = false }
    }
}

struct SearchTabBottomAccessory: View {
    @ObservedObject var store: SearchBottomAccessoryStore
    var providesOwnBackground = false
    @ViewBuilder var body: some View {
        if let viewModel = store.viewModel {
            SearchFilterCapsule(
                viewModel: viewModel, usesKeyboardControls: store.usesKeyboardControls,
                providesOwnBackground: providesOwnBackground
            ).frame(maxWidth: .infinity, minHeight: SearchFilterAndRoutePolicy.minimumControlHeight)
                .padding(.horizontal, LibraryStore.standardPageHorizontalInset)
        }
    }
}

nonisolated enum SearchFilterAndRoutePolicy {
    static let minimumControlHeight: CGFloat = 44
    static let minimumToolbarControlSide: CGFloat = 44

    static func scopeTransitionAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .smooth(duration: 0.28)
    }

    static func pgcRouteAccessibilityLabel(isFailed: Bool) -> String {
        isFailed ? "打开番剧失败" : "正在打开番剧"
    }

    static func orderAccessibilityValue(supportsOrder: Bool, selectedOrderTitle: String) -> String {
        supportsOrder ? selectedOrderTitle : "当前类型不支持排序"
    }
}

private struct SearchFilterCapsule: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var viewModel: SearchViewModel
    let usesKeyboardControls: Bool
    let providesOwnBackground: Bool
    var body: some View {
        HStack(spacing: usesKeyboardControls ? 12 : 0) {
            styledMenu(scopeMenu)
            styledMenu(orderMenu)
        }.buttonBorderShape(.capsule).font(.subheadline.weight(.medium)).lineLimit(1).frame(
            maxWidth: .infinity, minHeight: SearchFilterAndRoutePolicy.minimumControlHeight
        ).foregroundStyle(.primary).background {
            if providesOwnBackground && !usesKeyboardControls { Capsule().fill(.clear).biliGlassEffect(in: Capsule()) }
        }
    }
    @ViewBuilder private func styledMenu<M: View>(_ menu: M) -> some View {
        if usesKeyboardControls {
            menu.buttonStyle(.plain).frame(height: SearchFilterAndRoutePolicy.minimumControlHeight)
                .biliGlassEffect(in: Capsule())
        } else {
            menu.buttonStyle(.plain)
        }
    }
    private var scopeMenu: some View {
        Menu {
            Picker(
                "搜索类型",
                selection: Binding(
                    get: { viewModel.selectedScope },
                    set: { scope in
                        Haptics.light()
                        let animation = SearchFilterAndRoutePolicy.scopeTransitionAnimation(reduceMotion: reduceMotion)
                        Task { await viewModel.selectScope(scope, animation: animation) }
                    })
            ) {
                ForEach(SearchScope.allCases) { scope in
                    Label(scope.title, systemImage: scope.systemImage).tag(scope)
                }
            }
        } label: {
            filterLabel(title: viewModel.selectedScope.title)
        }.frame(maxWidth: .infinity, minHeight: SearchFilterAndRoutePolicy.minimumControlHeight)
            .contentShape(Rectangle()).accessibilityLabel("搜索类型")
            .accessibilityValue(viewModel.selectedScope.title)
    }
    private var orderMenu: some View {
        Menu {
            Picker(
                "排序方式",
                selection: Binding(
                    get: { viewModel.selectedOrder },
                    set: { order in
                        Haptics.light()
                        Task { await viewModel.selectOrder(order) }
                    })
            ) {
                ForEach(SearchSortOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
        } label: {
            filterLabel(title: viewModel.selectedOrder.title)
        }.frame(maxWidth: .infinity, minHeight: SearchFilterAndRoutePolicy.minimumControlHeight)
            .contentShape(Rectangle()).disabled(
                !viewModel.selectedScope.supportsOrder
            ).foregroundStyle(viewModel.selectedScope.supportsOrder ? .primary : .secondary).accessibilityLabel("排序方式")
            .accessibilityValue(
                SearchFilterAndRoutePolicy.orderAccessibilityValue(
                    supportsOrder: viewModel.selectedScope.supportsOrder,
                    selectedOrderTitle: viewModel.selectedOrder.title))
    }
    private func filterLabel(title: String) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: "chevron.down").font(.caption2.weight(.bold)).accessibilityHidden(true)
        }.fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: .infinity, minHeight: SearchFilterAndRoutePolicy.minimumControlHeight)
            .contentShape(Rectangle())
    }
}

struct SearchFilterToolbarMenu: View {
    @ObservedObject var viewModel: SearchViewModel
    var iconPointSize: CGFloat = 15
    var controlSize: CGFloat? = nil
    private var selectionDescription: String {
        SearchFilterAndRoutePolicy.orderAccessibilityValue(
            supportsOrder: viewModel.selectedScope.supportsOrder,
            selectedOrderTitle: viewModel.selectedOrder.title)
    }
    var body: some View {
        Menu {
            if viewModel.selectedScope.supportsOrder {
                Picker(
                    "排序方式",
                    selection: Binding(
                        get: { viewModel.selectedOrder },
                        set: { order in
                            Haptics.light()
                            Task { await viewModel.selectOrder(order) }
                        })
                ) {
                    ForEach(SearchSortOrder.allCases) { order in
                        Text(order.title).tag(order)
                    }
                }
            } else {
                Text("当前类型不支持排序")
            }
        } label: {
            Label("排序方式", systemImage: "slider.horizontal.3").labelStyle(.iconOnly).font(
                .system(size: iconPointSize, weight: .semibold)
            ).frame(
                minWidth: controlSize ?? SearchFilterAndRoutePolicy.minimumToolbarControlSide,
                minHeight: controlSize ?? SearchFilterAndRoutePolicy.minimumToolbarControlSide
            ).contentShape(Rectangle())
        }.tint(.primary).foregroundStyle(.primary).accessibilityIdentifier("search.filters.menu")
            .accessibilityLabel("排序方式").accessibilityValue(selectionDescription)
    }
}

struct SearchKeywordRoute: Hashable, Sendable {
    let keyword: String
    var scope: SearchScope = .video
}

struct SearchKeywordDestinationView: View {
    let route: SearchKeywordRoute
    @EnvironmentObject private var dependencies: AppDependencies
    @StateObject private var holder = SearchViewModelHolder()
    @StateObject private var accessoryStore = SearchBottomAccessoryStore()
    @StateObject private var hotSearchesObserver = SearchHotSearchesObserver()
    @State private var searchText: String
    @State private var activeTitle: String
    @State private var loadedRoute: SearchKeywordRoute?
    @FocusState private var isSearchFocused: Bool

    init(route: SearchKeywordRoute) {
        self.route = route
        let trimmed = route.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        _searchText = State(initialValue: trimmed)
        _activeTitle = State(initialValue: trimmed.isEmpty ? "搜索" : trimmed)
    }

    var body: some View {
        Group {
            if let viewModel = holder.viewModel {
                SearchContentView(
                    viewModel: viewModel,
                    showsHotSearches: hotSearchesObserver.currentValue(in: dependencies.libraryStore),
                    accessoryStore: accessoryStore,
                    onDismissKeyboard: { isSearchFocused = false },
                    onFocusSearch: { isSearchFocused = true }
                )
            } else {
                SearchLoadingList()
            }
        }
        .environment(\.isRootTabContent, false)
        .navigationTitle(activeTitle)
        .navigationHistoryTitle(activeTitle)
        .toolbarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible, for: .navigationBar)
        .searchable(
            text: queryBinding,
            placement: .automatic,
            prompt: holder.viewModel?.searchPrompt ?? "搜索"
        )
        .searchFocused($isSearchFocused)
        .onSubmit(of: .search) { submitSearch() }
        .onAppear { hotSearchesObserver.bind(dependencies.libraryStore) }
        .onReceive(holder.queryUpdates) { query in
            if searchText != query { searchText = query }
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if activeTitle != "搜索" { activeTitle = "搜索" }
            } else {
                Task { @MainActor in
                    guard let viewModel = holder.viewModel,
                        viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed,
                        !viewModel.showsDiscovery, !viewModel.showsSuggestions
                    else { return }
                    if activeTitle != trimmed { activeTitle = trimmed }
                }
            }
        }
        .bottomBarBackButton()
        .task(id: route) { await loadInitialRouteIfNeeded() }
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { searchText },
            set: { query in
                searchText = query
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, activeTitle != "搜索" {
                    activeTitle = "搜索"
                }
                if holder.viewModel == nil, !query.isEmpty {
                    holder.configure(api: dependencies.api)
                }
                guard let viewModel = holder.viewModel, viewModel.query != query else { return }
                viewModel.query = query
                viewModel.queryChanged()
            })
    }

    private func loadInitialRouteIfNeeded() async {
        guard loadedRoute != route else { return }
        loadedRoute = route
        hotSearchesObserver.bind(dependencies.libraryStore)
        holder.configure(api: dependencies.api)
        guard let viewModel = holder.viewModel else { return }
        let trimmed = route.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        viewModel.selectedScope = route.scope
        viewModel.selectedOrder = .comprehensive
        guard !trimmed.isEmpty else { return }
        searchText = trimmed
        activeTitle = trimmed
        viewModel.query = trimmed
        await viewModel.search(trimmed, recordsHistory: false)
    }

    private func submitSearch() {
        isSearchFocused = false
        holder.configure(api: dependencies.api)
        guard let viewModel = holder.viewModel else { return }
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        activeTitle = keyword
        viewModel.query = keyword
        Task { await viewModel.search(keyword) }
    }
}

struct PgcSeasonPlaybackRouteView: View {
    let route: PgcSeasonRoute
    let onRequestClose: (() -> Void)?
    let onPopOne: (() -> Void)?
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @State private var selectedVideo: VideoItem?
    @State private var reloadRevision = 0
    @State private var state: LoadingState = .idle
    init(route: PgcSeasonRoute, onRequestClose: (() -> Void)? = nil, onPopOne: (() -> Void)? = nil) {
        self.route = route
        self.onRequestClose = onRequestClose
        self.onPopOne = onPopOne
    }
    var body: some View {
        Group {
            if let video = route.episodeSeedVideo ?? selectedVideo {
                VideoDetailView(seedVideo: video, onRequestClose: onRequestClose, onPopOne: onPopOne).id(video.id)
            } else {
                loadingBody
            }
        }.navigationTitle("").toolbarTitleDisplayMode(.inline).toolbar(.hidden, for: .navigationBar).task(
            id: "\(route.id):\(reloadRevision)"
        ) { await load() }
    }
    private var isFailedState: Bool {
        if case .failed = state { return true }
        return false
    }
    private var loadingBody: some View {
        VStack(spacing: 12) {
            if case .failed(let message) = state {
                Image(systemName: "exclamationmark.triangle").font(.title2).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(message).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                HStack(spacing: 10) {
                    Button {
                        Haptics.light()
                        reloadRevision &+= 1
                    } label: {
                        Text("重试").font(.subheadline.weight(.semibold))
                            .frame(minWidth: 72, minHeight: SearchFilterAndRoutePolicy.minimumControlHeight)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .tint(appTintFillColor)
                    if let episodeID = route.episodeID,
                        let url = URL(string: "https://www.bilibili.com/bangumi/play/ep\(episodeID)")
                    {
                        AppLinkButton(url: url) {
                            Text("网页查看").font(.subheadline.weight(.medium))
                                .frame(minWidth: 72, minHeight: SearchFilterAndRoutePolicy.minimumControlHeight)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                }
            } else {
                ProgressView()
                Text(route.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 24)
            }
            if route.episodeID != nil {
                Button {
                    dismiss()
                } label: {
                    Text("返回").font(.subheadline.weight(.medium))
                        .frame(minWidth: 72, minHeight: SearchFilterAndRoutePolicy.minimumControlHeight)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .accessibilityIdentifier("pgc.route.cancel")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(.systemBackground)).bottomBarBackButton()
            .accessibilityLabel(SearchFilterAndRoutePolicy.pgcRouteAccessibilityLabel(isFailed: isFailedState))
    }
    private func load() async {
        guard route.episodeSeedVideo == nil, selectedVideo == nil else { return }
        state = .loading
        do {
            var season = try await dependencies.api.fetchPgcSeasonInfo(seasonID: route.seasonID, epID: route.episodeID)
            if let seasonID = route.seasonID { season = season.withFallbackSeasonID(seasonID) }
            guard !Task.isCancelled else { return }
            guard let episode = route.playbackEpisode(in: season), let video = episode.videoItem(in: season) else {
                state = .failed(route.episodeID == nil ? "暂无可播放分集" : "该分集不可播放或已失效")
                return
            }
            selectedVideo = video
            state = .loaded
        } catch is CancellationError { return } catch {
            if !Task.isCancelled { state = .failed(error.localizedDescription) }
        }
    }
}
