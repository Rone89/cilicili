import SwiftUI

struct AccountLibraryListPage: View {
    let kind: AccountLibraryKind
    @ObservedObject var viewModel: MineViewModel
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var libraryStore: LibraryStore

    @State private var selectedIDs = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var confirmsClear = false
    @State private var searchText = ""
    @State private var sortOrder: LibraryVideoOrder = .original
    @State private var viewingFilter: WatchLaterViewingFilter = .all
    @FocusState private var isHistorySearchFocused: Bool

    var body: some View {
        List(selection: managementEnabled ? $selectedIDs : nil) {
            if kind == .history && sessionStore.isLoggedIn {
                Section {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        TextField("搜索观看记录", text: $searchText)
                            .focused($isHistorySearchFocused)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit {
                                isHistorySearchFocused = false
                            }
                            .accessibilityIdentifier("library.history.search.field")

                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清除搜索")
                            .accessibilityIdentifier("library.history.search.clear")
                        }

                        if isHistorySearchFocused || !searchText.isEmpty {
                            Button("取消") {
                                searchText = ""
                                isHistorySearchFocused = false
                            }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.history.search.cancel")
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                    .listRowBackground(Color(.tertiarySystemFill))
                    .listRowSeparator(.hidden)
                }
            }

            Section {
                if kind == .watchLater && sessionStore.isLoggedIn {
                    HStack {
                        LibrarySearchField(text: $searchText, prompt: "搜索已加载的稍后再看", identifier: "library.watchLater.search.field")
                        LibraryVideoSortMenu(order: $sortOrder, identifier: "library.watchLater.sort")
                    }
                }
                content
            } header: {
                if isSearching {
                    Text("仅搜索已加载的 \(items.count) 个内容")
                        .accessibilityIdentifier(
                            kind == .history
                                ? "library.history.search.scope"
                                : "library.watchLater.search.scope"
                        )
                }
                if kind == .watchLater, viewingFilter != .all {
                    Text("\(viewingFilter.title) · 已加载 \(items.count) 项，显示 \(visibleItems.count) 项")
                        .accessibilityIdentifier("library.watchLater.filter.scope")
                } else if kind == .watchLater, !isSearching, sortOrder != .original {
                    Text("仅排序已加载的 \(items.count) 个内容")
                        .accessibilityIdentifier("library.watchLater.sort.scope")
                }
            }
        }
        .modifier(AccountLibraryVideoManagementModifier(
            controller: viewModel.libraryManagement, enabled: managementEnabled, entries: visibleItems,
            source: nil, folders: viewModel.favoriteFolders,
            selection: $selectedIDs, editMode: $editMode, reload: reload
        ))
        .modifier(FavoriteFolderManagementModifier(
            viewModel: viewModel, controller: viewModel.libraryManagement,
            enabled: kind == .favorites && sessionStore.isLoggedIn
        ))
        .onChange(of: searchText) { _, _ in selectedIDs = [] }
        .onChange(of: sortOrder) { _, _ in selectedIDs = [] }
        .onChange(of: viewingFilter) { _, _ in selectedIDs = [] }
        .nativeTopScrollEdgeEffect()
        .scrollDismissesKeyboard(.interactively)
        .standardPageHorizontalContentMargins()
        .hiddenInlineNavigationTitle()
        .confirmationDialog("清空稍后再看？", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("清空全部", role: .destructive) {
                Task {
                    _ = await viewModel.libraryManagement.mutate(purpose: .historyRead) { context in
                        guard let displayed = viewModel.libraryManagement.displayedContexts[.historyRead] else { throw CancellationError() }
                        try await viewModel.libraryManagement.api.clearWatchLater(context: displayed)
                    }
                    selectedIDs = []; await reload()
                }
            }
            Button("取消", role: .cancel) {}
        } message: { Text("将移除该账号稍后再看中的全部视频，此操作不能撤销。") }
        .toolbar {
            if managementEnabled {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("观看状态", selection: $viewingFilter) {
                            ForEach(WatchLaterViewingFilter.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.inline)
                        if let resume = visibleItems.first(where: { $0.resumeTime != nil }) ?? visibleItems.first {
                            VideoRouteLink(resume.videoItem) { Label("继续播放", systemImage: "play.fill") }
                        }
                        Button("清空稍后再看", systemImage: "trash", role: .destructive) { confirmsClear = true }
                            .disabled(items.isEmpty)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityIdentifier("library.watchLater.actions")
                    .accessibilityValue(viewingFilter.title)
                    .disabled(viewModel.libraryManagement.isBusy)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(!sessionStore.isLoggedIn || state.isLoading)
            }
        }
        .task(id: managedTaskID) {
            selectedIDs = []; editMode = .inactive; searchText = ""; sortOrder = .original; viewingFilter = .all
            guard !viewModel.libraryManagement.isBusy else { return }
            await viewModel.synchronizeManagedLibrary(kind: kind)
            await loadIfNeeded()
        }
        .refreshable {
            await reload()
        }
    }

    @ViewBuilder
    private var content: some View {
        if !sessionStore.isLoggedIn {
            LibraryEmptyRow(title: kind.loggedOutTitle, systemImage: kind.systemImage)
        } else if items.isEmpty && state.isLoading {
            LibraryLoadingRow(title: kind.loadingTitle)
        } else if items.isEmpty, case .failed(let message) = state {
            LibraryErrorRow(title: kind.errorTitle, message: message) {
                Task { await reload() }
            }
        } else if kind == .favorites {
            favoriteFolderContent
        } else if items.isEmpty {
            LibraryEmptyRow(title: kind.emptyTitle, systemImage: kind.systemImage)
        } else {
            if kind == .watchLater, visibleItems.isEmpty {
                LibraryEmptyRow(
                    title: isSearching ? "已加载的稍后再看中没有匹配结果" : viewingFilter.emptyTitle,
                    systemImage: "magnifyingglass"
                )
            }
            ForEach(visibleItems) { item in
                AccountLibraryManagedVideoRow(item: item, timestampTitle: kind.timestampTitle,
                    isEditing: managementEnabled && editMode.isEditing,
                    canManage: managementEnabled && (item.aid ?? 0) > 0) {
                    Task {
                        await viewModel.libraryManagement.perform(entries: [item], source: nil, action: .remove)
                        await reload()
                    }
                }
                .task {
                    await loadMoreIfNeeded(current: item)
                }
            }

            if state.isLoading {
                LibraryLoadingRow(title: kind.loadingTitle)
            } else if loadMoreState.isLoading {
                LibraryLoadingRow(title: kind.loadMoreTitle)
            } else if case .failed(let message) = state {
                LibraryErrorRow(title: kind.errorTitle, message: message) {
                    Task { await reload() }
                }
            } else if case .failed(let message) = loadMoreState {
                LibraryErrorRow(title: kind.loadMoreErrorTitle, message: message) {
                    Task { await loadMore() }
                }
            } else if hasMore {
                LibraryLoadMoreTriggerRow(title: kind.loadMoreTitle) {
                    Task { await loadMore() }
                }
            }
        }
    }

    private var favoriteFolderContent: some View {
        FavoriteFolderManagementContent(viewModel: viewModel, controller: viewModel.libraryManagement)
    }

    private var managementEnabled: Bool {
        sessionStore.isLoggedIn && kind == .watchLater
    }
    private var managedTaskID: String {
        return "\(sessionStore.accountConfigurationVersion)-\(sessionStore.interactionAccountCredentialVersion)-\(sessionStore.historyAccountCredentialVersion)-\(sessionStore.playbackCredentialVersion)-\(libraryStore.accountLibraryRevision(for: kind == .watchLater ? .historyRead : .interaction))"
    }

    private var items: [AccountVideoEntry] {
        switch kind {
        case .history:
            return viewModel.accountHistory
        case .favorites:
            return viewModel.accountFavorites
        case .watchLater:
            return viewModel.accountWatchLater
        }
    }

    private var normalizedSearch: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { (kind == .watchLater || kind == .history) && !normalizedSearch.isEmpty }
    private var visibleItems: [AccountVideoEntry] {
        switch kind {
        case .watchLater:
            return sortOrder.arrange(items.filter { viewingFilter.includes($0) }, query: normalizedSearch)
        case .history:
            guard !normalizedSearch.isEmpty else { return items }
            return LibraryVideoOrder.original.arrange(items, query: normalizedSearch)
        case .favorites:
            return items
        }
    }

    private var state: LoadingState {
        switch kind {
        case .history:
            return viewModel.historyState
        case .favorites:
            return viewModel.favoriteState
        case .watchLater:
            return viewModel.watchLaterState
        }
    }

    private var loadMoreState: LoadingState {
        switch kind {
        case .history:
            return viewModel.historyLoadMoreState
        case .favorites, .watchLater:
            return .idle
        }
    }

    private var hasMore: Bool {
        switch kind {
        case .history:
            return viewModel.historyHasMore
        case .favorites, .watchLater:
            return false
        }
    }

    private func loadIfNeeded() async {
        if kind != .history, state != .idle { return }
        guard sessionStore.isLoggedIn, items.isEmpty, !state.isLoading else { return }
        await reload()
    }

    private func reload() async {
        guard !viewModel.libraryManagement.isBusy else { return }
        switch kind {
        case .history:
            await viewModel.refreshHistory()
        case .favorites:
            await viewModel.refreshFavorites()
        case .watchLater:
            await viewModel.refreshWatchLater()
        }
    }

    private func loadMoreIfNeeded(current item: AccountVideoEntry) async {
        switch kind {
        case .history:
            await viewModel.loadMoreHistoryIfNeeded(current: item)
        case .favorites, .watchLater:
            break
        }
    }

    private func loadMore() async {
        switch kind {
        case .history:
            await viewModel.loadMoreHistory()
        case .favorites, .watchLater:
            break
        }
    }
}

