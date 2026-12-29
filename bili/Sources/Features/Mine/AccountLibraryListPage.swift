import SwiftUI
import UIKit

private struct HistoryLoadMoreFooterRow: View {
    let loadMoreState: LoadingState
    let refreshErrorMessage: String?
    let hasMore: Bool
    let isAutoLoadPausedForFilter: Bool
    let isFilteringOrSearching: Bool
    let loadMoreTitle: String
    let loadMoreErrorTitle: String
    let refreshErrorTitle: String
    let onRetryRefresh: () -> Void
    let onTriggerLoadMore: (Bool) -> Void

    var body: some View {
        Group {
            if loadMoreState.isLoading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(loadMoreTitle).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
            } else if let refreshErrorMessage {
                LibraryErrorRow(title: refreshErrorTitle, message: refreshErrorMessage, retry: onRetryRefresh)
            } else if case .failed(let message) = loadMoreState {
                LibraryErrorRow(title: loadMoreErrorTitle, message: message) { onTriggerLoadMore(true) }
            } else if hasMore {
                if isFilteringOrSearching && isAutoLoadPausedForFilter {
                    Button {
                        Haptics.light()
                        onTriggerLoadMore(true)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle")
                            Text("继续加载更早记录")
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("library.history.loadMore.manual")
                } else {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(loadMoreTitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
                    .onAppear { onTriggerLoadMore(false) }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
    }
}

struct AccountLibraryTitleScrollSample: Equatable {
    let sum, insetsTop: CGFloat
    static let zero = Self(sum: 0, insetsTop: 0)
    static func quantized(sum: CGFloat, insetsTop: CGFloat) -> Self {
        let clampedInsets = (insetsTop * 2).rounded() / 2
        let saturation = FeedChromeTitleState.fadeDistance + 4
        let clampedSum: CGFloat = sum > saturation ? saturation : (sum * 2).rounded() / 2
        return Self(sum: clampedSum, insetsTop: clampedInsets)
    }
}

@MainActor final class AccountLibraryVisibleItemsCache {
    struct Key: Equatable {
        let kind: AccountLibraryKind
        let accountLibraryRevision: Int
        let itemsCount: Int
        let firstItemID: String?
        let lastItemID: String?
        let sortOrder: LibraryVideoOrder
        let viewingFilter: WatchLaterViewingFilter
        let historyFilter: AccountHistoryFilter
        let debouncedSearch: String
    }
    private var cachedKey: Key?
    private var cachedItems: [AccountVideoEntry] = []

    func resolve(key: Key, compute: () -> [AccountVideoEntry]) -> [AccountVideoEntry] {
        if cachedKey == key {
            return cachedItems
        }
        let next = compute()
        cachedKey = key
        cachedItems = next
        return next
    }
}

private struct AccountLibraryNavigationChromeModifier: ViewModifier {
    let title: String
    let isRootTabContent: Bool
    func body(content: Content) -> some View {
        if isRootTabContent {
            content.navigationTitle("").navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarVisibility(.visible, for: .navigationBar)
        } else {
            content.visibleInlineNavigationTitle(title)
        }
    }
}

struct AccountLibraryListPage: View {
    let kind: AccountLibraryKind
    @ObservedObject var viewModel: MineViewModel
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.isRootTabContent) private var isRootTabContent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var titleState = FeedChromeTitleState()
    @StateObject private var libraryRevision = AccountLibraryRevisionObserver()
    @State private var selectedIDs = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var confirmsClear = false
    @State private var searchText = ""
    @State private var debouncedSearchText = ""
    @State private var sortOrder: LibraryVideoOrder = .original
    @State private var viewingFilter: WatchLaterViewingFilter = .all
    @State private var historyFilter: AccountHistoryFilter = .all
    @State private var rowActionNotice: SearchActionFeedbackNotice?
    @State private var visibleItemsCache = AccountLibraryVisibleItemsCache()
    var body: some View {
        let supportsNativeSearch = (kind == .history || kind == .watchLater) && sessionStore.isLoggedIn
        let currentVisibleItems = kind == .watchLater ? resolveVisibleItems() : []
        List(selection: managementEnabled ? $selectedIDs : nil) {
            if kind == .history && sessionStore.isLoggedIn && !items.isEmpty {
                historySections
            } else {
                Section {
                    content(visibleItems: currentVisibleItems)
                } header: {
                    if isSearching {
                        Text("仅搜索已加载的 \(items.count) 个内容").accessibilityIdentifier(
                            kind == .history ? "library.history.search.scope" : "library.watchLater.search.scope")
                    }
                    if kind == .watchLater, viewingFilter != .all {
                        Text("\(viewingFilter.title) · 已加载 \(items.count) 项，显示 \(currentVisibleItems.count) 项")
                            .accessibilityIdentifier("library.watchLater.filter.scope")
                    } else if kind == .watchLater, !isSearching, sortOrder != .original {
                        Text("仅排序已加载的 \(items.count) 个内容").accessibilityIdentifier("library.watchLater.sort.scope")
                    }
                }
            }
        }.modifier(
            ConditionalSearchableModifier(
                isEnabled: supportsNativeSearch, text: $searchText,
                prompt: kind == .history ? "搜索观看记录" : "搜索已加载的稍后再看")
        ).modifier(
            AccountLibraryVideoManagementModifier(
                controller: viewModel.libraryManagement, enabled: managementEnabled,
                entries: managementEnabled ? currentVisibleItems : [], source: nil,
                folders: viewModel.favoriteFolders, selection: $selectedIDs, editMode: $editMode, reload: reload,
                isRootTab: isRootTabContent)
        ).modifier(
            FavoriteFolderManagementModifier(
                viewModel: viewModel, controller: viewModel.libraryManagement,
                enabled: kind == .favorites && sessionStore.isLoggedIn)
        ).task(id: searchText) {
            let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if !debouncedSearchText.isEmpty { debouncedSearchText = "" }
                return
            }
            do {
                try await Task.sleep(for: .milliseconds(150))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            if debouncedSearchText != trimmed { debouncedSearchText = trimmed }
        }.onChange(of: searchText) { _, _ in selectedIDs = [] }.onChange(of: sortOrder) { _, _ in selectedIDs = [] }
            .onChange(of: viewingFilter) { _, _ in selectedIDs = [] }
            .contentMargins(.top, isRootTabContent ? 0 : nil, for: .scrollContent)
            .formScrollsToTopOnRootTabReselection()
            .onScrollGeometryChange(for: AccountLibraryTitleScrollSample.self) { geometry in
                guard isRootTabContent else { return .zero }
                return AccountLibraryTitleScrollSample.quantized(
                    sum: geometry.contentOffset.y + geometry.contentInsets.top,
                    insetsTop: geometry.contentInsets.top)
            } action: { _, sample in
                guard isRootTabContent else { return }
                titleState.update(
                    scrollSum: sample.sum, insetsTop: sample.insetsTop, tracksRefreshInsetInflation: false)
            }
            .nativeTopScrollEdgeEffect(hidesRootNavigationTitle: !isRootTabContent)
            .defersRemoteImageLoadsDuringFastScroll()
            .scrollDismissesKeyboard(.interactively).standardPageHorizontalContentMargins()
            .rootFloatingFeedTitle(
                kind.title, state: titleState, accessibilityID: "library.\(kind.accessibilityKey).title",
                isEnabled: isRootTabContent, hasAttachedTopSearchBar: supportsNativeSearch
            )
            .modifier(AccountLibraryNavigationChromeModifier(title: kind.title, isRootTabContent: isRootTabContent))
            .confirmationDialog(
                "清空稍后再看？", isPresented: $confirmsClear, titleVisibility: .visible
            ) {
                Button("清空全部", role: .destructive) {
                    Task {
                        _ = await viewModel.libraryManagement.mutate(purpose: .historyRead) { _ in
                            guard let displayed = viewModel.libraryManagement.displayedContexts[.historyRead] else {
                                throw CancellationError()
                            }
                            try await viewModel.libraryManagement.api.clearWatchLater(context: displayed)
                        }
                        selectedIDs = []
                        await reload()
                    }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将移除该账号稍后再看中的全部视频，此操作不能撤销。")
            }.toolbar {
                if kind == .watchLater && sessionStore.isLoggedIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        LibraryVideoSortMenu(order: $sortOrder, identifier: "library.watchLater.sort")
                    }
                }
                if managementEnabled {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("观看状态", selection: $viewingFilter) {
                                ForEach(WatchLaterViewingFilter.allCases) { option in Text(option.title).tag(option) }
                            }.pickerStyle(.inline)
                            if let resume = currentVisibleItems.first(where: { $0.resumeTime != nil })
                                ?? currentVisibleItems.first
                            {
                                VideoRouteLink(resume.videoItem) { Label("继续播放", systemImage: "play.fill") }
                            }
                            Button("清空稍后再看", systemImage: "trash", role: .destructive) { confirmsClear = true }
                                .disabled(items.isEmpty)
                        } label: {
                            Label("稍后再看操作", systemImage: "ellipsis.circle")
                        }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("稍后再看操作")
                            .accessibilityIdentifier("library.watchLater.actions")
                            .accessibilityValue(viewingFilter.title).disabled(viewModel.libraryManagement.isBusy)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    AccountLibraryRefreshToolbarButton(
                        isLoggedIn: sessionStore.isLoggedIn, isLoading: state.isLoading, action: reload)
                }
            }.modifier(AccountLibraryToastOverlayModifier(notice: $rowActionNotice)).onAppear {
                libraryRevision.bind(
                    store: viewModel.libraryManagement.api.libraryStore,
                    purpose: kind == .watchLater ? .historyRead : .interaction)
            }.task(id: managedTaskID) {
                libraryRevision.bind(
                    store: viewModel.libraryManagement.api.libraryStore,
                    purpose: kind == .watchLater ? .historyRead : .interaction)
                if !selectedIDs.isEmpty { selectedIDs = [] }
                if editMode != .inactive { editMode = .inactive }
                if !searchText.isEmpty { searchText = "" }
                if !debouncedSearchText.isEmpty { debouncedSearchText = "" }
                if sortOrder != .original { sortOrder = .original }
                if viewingFilter != .all { viewingFilter = .all }
                if historyFilter != .all { historyFilter = .all }
                guard !viewModel.libraryManagement.isBusy else { return }
                if sessionStore.isLoggedIn && items.isEmpty {
                    switch kind {
                    case .history: await viewModel.restoreHistorySnapshotIfAvailable()
                    case .watchLater: await viewModel.restoreWatchLaterSnapshotIfAvailable()
                    case .favorites: await viewModel.restoreFavoritesSnapshotIfAvailable()
                    }
                }
                await viewModel.synchronizeManagedLibrary(kind: kind)
                if kind == .history || state == .idle, sessionStore.isLoggedIn, !state.isLoading {
                    if kind == .history || items.isEmpty { await reload() }
                }
            }.refreshable { await reload() }.nativePullRefreshSensitivity()
    }
    @ViewBuilder private var historySections: some View {
        let snapshot = viewModel.historySectionSnapshot(
            filter: historyFilter, query: normalizedSearch, timestampTitle: kind.timestampTitle)
        let filteredCount = snapshot.visibleCount
        let isAutoLoadPaused = viewModel.isHistoryAutoLoadPaused(filter: historyFilter, query: normalizedSearch)
        Section {
            Picker(
                "记录分类",
                selection: Binding(
                    get: { historyFilter },
                    set: { next in
                        Haptics.light()
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                            historyFilter = next
                        }
                    })
            ) {
                ForEach(AccountHistoryFilter.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("library.history.filter")
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        } footer: {
            if isSearching {
                Text("仅搜索已加载的 \(items.count) 个内容 · 显示 \(filteredCount) 项")
                    .accessibilityIdentifier("library.history.search.scope")
            } else if historyFilter != .all {
                Text("\(historyFilter.title) · 已加载 \(items.count) 项，显示 \(filteredCount) 项")
                    .accessibilityIdentifier("library.history.filter.scope")
            }
        }
        if snapshot.sections.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    LibraryEmptyRow(
                        title: isSearching ? "已加载的观看记录中没有匹配结果" : historyFilter.emptyTitle,
                        systemImage: "magnifyingglass")
                    HStack(spacing: 10) {
                        Button(isSearching ? "清除搜索" : "显示全部") {
                            Haptics.light()
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                                if isSearching { searchText = "" }
                                historyFilter = .all
                            }
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .tint(.primary)
                        if !isSearching && viewModel.historyHasMore && !loadMoreState.isLoading {
                            Button("加载更早记录") {
                                Haptics.light()
                                viewModel.requestHistoryLoadMore(
                                    filter: historyFilter, query: normalizedSearch, manual: true)
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .tint(.primary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        } else {
            ForEach(snapshot.sections) { section in
                Section(section.bucket.title) {
                    ForEach(section.rows) { row in
                        historyRow(row)
                    }
                }
            }
        }
        let refreshErrorMessage: String? = {
            if case .failed(let message) = state { return message }
            return nil
        }()
        let hasLoadMoreFailure: Bool = {
            if case .failed = loadMoreState { return true }
            return false
        }()
        if loadMoreState.isLoading || refreshErrorMessage != nil || hasLoadMoreFailure
            || (filteredCount > 0 && viewModel.historyHasMore)
        {
            Section {
                HistoryLoadMoreFooterRow(
                    loadMoreState: loadMoreState,
                    refreshErrorMessage: refreshErrorMessage,
                    hasMore: viewModel.historyHasMore,
                    isAutoLoadPausedForFilter: isAutoLoadPaused,
                    isFilteringOrSearching: snapshot.isFilteringOrSearching,
                    loadMoreTitle: kind.loadMoreTitle,
                    loadMoreErrorTitle: kind.loadMoreErrorTitle,
                    refreshErrorTitle: kind.errorTitle,
                    onRetryRefresh: { Task { await reload() } },
                    onTriggerLoadMore: { manual in
                        viewModel.requestHistoryLoadMore(
                            filter: historyFilter, query: normalizedSearch, manual: manual)
                    })
            }
        }
    }
    private func historyRow(_ row: AccountHistoryPreparedRow) -> some View {
        let item = row.entry
        let canDelete =
            sessionStore.isLoggedIn && row.canDeleteBase && !viewModel.deletingHistoryIDs.contains(item.id)
        return AccountLibraryManagedVideoRow(
            item: item, timestampTitle: kind.timestampTitle, isEditing: false,
            canManage: canDelete,
            isHistoryList: true,
            removalActionTitle: "删除",
            formattedTimestampOverride: row.formattedTimestamp,
            onActionFeedback: { isSuccess, message in
                withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                    rowActionNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
                }
            }
        ) {
            Task {
                let result = await viewModel.deleteHistoryEntry(item)
                switch result {
                case .success:
                    Haptics.success()
                    AccessibilityNotification.Announcement("已从观看记录删除").post()
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                        rowActionNotice = SearchActionFeedbackNotice(isSuccess: true, message: "已从观看记录删除")
                    }
                case .failure(let error):
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                        rowActionNotice = SearchActionFeedbackNotice(isSuccess: false, message: error.localizedDescription)
                    }
                }
            }
        }.onAppear {
            viewModel.requestHistoryPrefetchIfNeeded(
                currentID: item.id, filter: historyFilter, query: normalizedSearch,
                timestampTitle: kind.timestampTitle)
        }
    }
    @ViewBuilder private func content(visibleItems: [AccountVideoEntry]) -> some View {
        if !sessionStore.isLoggedIn {
            EmptyStateView(title: kind.loggedOutTitle, systemImage: kind.systemImage, message: "登录账号后即可自动同步与管理。")
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets(top: 24, leading: 0, bottom: 24, trailing: 0))
                .listRowBackground(Color.clear)
        } else if items.isEmpty && state.isLoading {
            LibraryLoadingRow(title: kind.loadingTitle)
        } else if items.isEmpty, case .failed(let message) = state {
            LibraryErrorRow(title: kind.errorTitle, message: message) { Task { await reload() } }
        } else if kind == .favorites {
            FavoriteFolderManagementContent(viewModel: viewModel, controller: viewModel.libraryManagement)
        } else if items.isEmpty {
            EmptyStateView(title: kind.emptyTitle, systemImage: kind.systemImage, message: "下拉刷新或去浏览感兴趣的视频。")
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets(top: 24, leading: 0, bottom: 24, trailing: 0))
                .listRowBackground(Color.clear)
        } else {
            if kind == .watchLater, visibleItems.isEmpty {
                LibraryEmptyRow(
                    title: isSearching ? "已加载的稍后再看中没有匹配结果" : viewingFilter.emptyTitle, systemImage: "magnifyingglass")
            }
            ForEach(visibleItems) { item in
                AccountLibraryManagedVideoRow(
                    item: item, timestampTitle: kind.timestampTitle, isEditing: managementEnabled && editMode.isEditing,
                    canManage: managementEnabled && (item.aid ?? 0) > 0,
                    isWatchLaterList: kind == .watchLater,
                    onActionFeedback: { isSuccess, message in
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                            rowActionNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
                        }
                    }
                ) {
                    Task {
                        await viewModel.libraryManagement.perform(entries: [item], source: nil, action: .remove)
                        await reload()
                    }
                }.onAppear {
                    if kind == .history {
                        viewModel.requestHistoryPrefetchIfNeeded(
                            currentID: item.id, filter: historyFilter, query: normalizedSearch,
                            timestampTitle: kind.timestampTitle)
                    }
                }
            }
            if items.isEmpty && state.isLoading {
                LibraryLoadingRow(title: kind.loadingTitle)
            } else if loadMoreState.isLoading {
                LibraryLoadingRow(title: kind.loadMoreTitle)
            } else if case .failed(let message) = state {
                LibraryErrorRow(title: kind.errorTitle, message: message) { Task { await reload() } }
            } else if case .failed(let message) = loadMoreState {
                LibraryErrorRow(title: kind.loadMoreErrorTitle, message: message) {
                    Task { if kind == .history { await viewModel.loadMoreHistory() } }
                }
            } else if kind == .history && viewModel.historyHasMore {
                LibraryLoadMoreTriggerRow(title: kind.loadMoreTitle) { Task { await viewModel.loadMoreHistory() } }
            }
        }
    }
    private var managementEnabled: Bool { sessionStore.isLoggedIn && kind == .watchLater }
    private var managedTaskID: String {
        "\(sessionStore.accountConfigurationVersion)-\(sessionStore.interactionAccountCredentialVersion)-\(sessionStore.historyAccountCredentialVersion)-\(sessionStore.playbackCredentialVersion)-\(libraryRevision.revision)"
    }
    private var items: [AccountVideoEntry] {
        switch kind {
        case .history: viewModel.accountHistory
        case .favorites: viewModel.accountFavorites
        case .watchLater: viewModel.accountWatchLater
        }
    }
    private var normalizedSearch: String { debouncedSearchText }
    private var isSearching: Bool { (kind == .watchLater || kind == .history) && !normalizedSearch.isEmpty }
    private func resolveVisibleItems() -> [AccountVideoEntry] {
        let source = items
        let key = AccountLibraryVisibleItemsCache.Key(
            kind: kind,
            accountLibraryRevision: viewModel.accountLibraryRevision,
            itemsCount: source.count,
            firstItemID: source.first?.id,
            lastItemID: source.last?.id,
            sortOrder: sortOrder,
            viewingFilter: viewingFilter,
            historyFilter: historyFilter,
            debouncedSearch: normalizedSearch)
        return visibleItemsCache.resolve(key: key) {
            switch kind {
            case .watchLater: sortOrder.arrange(source.filter { viewingFilter.includes($0) }, query: normalizedSearch)
            case .history:
                AccountHistoryPresentationPolicy.filterAndSearch(
                    entries: source, filter: historyFilter, query: normalizedSearch)
            case .favorites: source
            }
        }
    }
    private var state: LoadingState {
        switch kind {
        case .history: viewModel.historyState
        case .favorites: viewModel.favoriteState
        case .watchLater: viewModel.watchLaterState
        }
    }
    private var loadMoreState: LoadingState { kind == .history ? viewModel.historyLoadMoreState : .idle }
    private func reload() async {
        guard !viewModel.libraryManagement.isBusy else { return }
        switch kind {
        case .history: await viewModel.refreshHistory()
        case .favorites: await viewModel.refreshFavorites()
        case .watchLater: await viewModel.refreshWatchLater()
        }
    }
}
