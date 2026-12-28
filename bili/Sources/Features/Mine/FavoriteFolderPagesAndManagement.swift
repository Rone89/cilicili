import SwiftUI
import UIKit

private struct FavoriteFolderLoadMoreFooterRow: View {
    let loadMoreState: LoadingState
    let refreshErrorMessage: String?
    let hasMore: Bool
    let usesLocalArrangement: Bool
    let isSearching: Bool
    let onRetryRefresh: () -> Void
    let onLoadMore: () -> Void

    var body: some View {
        Group {
            if loadMoreState.isLoading {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在加载更多收藏").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
            } else if let refreshErrorMessage {
                LibraryErrorRow(title: "收藏夹同步失败", message: refreshErrorMessage, retry: onRetryRefresh)
            } else if case .failed(let message) = loadMoreState {
                LibraryErrorRow(title: "更多收藏加载失败", message: message, retry: onLoadMore)
            } else if hasMore {
                if usesLocalArrangement {
                    Button {
                        Haptics.light()
                        onLoadMore()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle")
                            Text(isSearching ? "加载更多收藏后继续搜索" : "加载更多收藏后继续排序")
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(
                        isSearching ? "library.favorite.search.loadMore" : "library.favorite.sort.loadMore")
                } else {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在加载更多收藏").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
                    .onAppear(perform: onLoadMore)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: AccountLibraryPresentationPolicy.minimumControlSide)
    }
}

struct FavoriteFolderContentPage: View {
    let folder: FavoriteFolder
    @ObservedObject var viewModel: MineViewModel
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var libraryRevision = AccountLibraryRevisionObserver()
    @State private var selectedIDs = Set<String>()
    @State private var editMode: EditMode = .inactive
    @State private var searchText = ""
    @State private var sortOrder: LibraryVideoOrder = .original
    @State private var rowActionNotice: SearchActionFeedbackNotice?
    var body: some View {
        let snapshot = viewModel.favoriteFolderSnapshot(
            folderID: folder.id, sortOrder: sortOrder, query: normalizedSearch)
        let arrangedItems = snapshot.entries
        List(selection: managementEnabled ? $selectedIDs : nil) {
            Section {
                content(arrangedItems, snapshot: snapshot)
            } header: {
                if isSearching {
                    Text("仅搜索已加载的 \(items.count) 个内容").accessibilityIdentifier("library.favorite.search.scope")
                } else if sortOrder != .original {
                    Text("仅排序已加载的 \(items.count) 个内容").accessibilityIdentifier("library.favorite.sort.scope")
                } else if let count = viewModel.favoriteFolders.first(where: { $0.id == folder.id })?.mediaCount
                    ?? folder.mediaCount
                {
                    Text("\(count) 个内容")
                }
            }
        }.modifier(
            ConditionalSearchableModifier(
                isEnabled: sessionStore.isLoggedIn, text: $searchText, prompt: "搜索已加载的收藏")
        ).modifier(
            AccountLibraryVideoManagementModifier(
                controller: viewModel.libraryManagement, enabled: managementEnabled, entries: arrangedItems,
                source: folder, folders: viewModel.favoriteFolders, selection: $selectedIDs, editMode: $editMode,
                reload: reload)
        ).onChange(of: searchText) { _, _ in if !selectedIDs.isEmpty { selectedIDs = [] } }
            .onChange(of: sortOrder) { _, _ in if !selectedIDs.isEmpty { selectedIDs = [] } }
            .nativeTopScrollEdgeEffect().defersRemoteImageLoadsDuringFastScroll()
            .standardPageHorizontalContentMargins().visibleInlineNavigationTitle(
                {
                    let trimmed = folder.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return trimmed.isEmpty ? "收藏夹" : trimmed
                }()
            ).toolbar {
                if sessionStore.isLoggedIn {
                    ToolbarItem(placement: .topBarTrailing) {
                        LibraryVideoSortMenu(order: $sortOrder, identifier: "library.favorite.sort")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    AccountLibraryRefreshToolbarButton(
                        isLoggedIn: sessionStore.isLoggedIn, isLoading: state.isLoading, action: reload)
                }
            }.modifier(AccountLibraryToastOverlayModifier(notice: $rowActionNotice)).onAppear {
                libraryRevision.bind(store: viewModel.libraryManagement.api.libraryStore, purpose: .interaction)
            }.task(id: managedTaskID) {
                libraryRevision.bind(store: viewModel.libraryManagement.api.libraryStore, purpose: .interaction)
                if !selectedIDs.isEmpty { selectedIDs = [] }
                if editMode != .inactive { editMode = .inactive }
                if !searchText.isEmpty { searchText = "" }
                if sortOrder != .original { sortOrder = .original }
                guard !viewModel.libraryManagement.isBusy else { return }
                if sessionStore.isLoggedIn && items.isEmpty {
                    await viewModel.restoreFavoriteFolderSnapshotIfAvailable(folder)
                }
                await viewModel.synchronizeManagedLibrary(kind: .favorites, folder: folder)
                if state == .idle, sessionStore.isLoggedIn, items.isEmpty, !state.isLoading { await reload() }
            }.refreshable { await reload() }.nativePullRefreshSensitivity()
    }
    @ViewBuilder private func content(
        _ arrangedItems: [AccountVideoEntry], snapshot: FavoriteFolderContentSnapshot
    ) -> some View {
        if !sessionStore.isLoggedIn {
            LibraryEmptyRow(title: "登录后同步账号收藏", systemImage: "star")
        } else if items.isEmpty && state.isLoading {
            LibraryLoadingRow(title: "正在同步收藏夹")
        } else if items.isEmpty, case .failed(let message) = state {
            LibraryErrorRow(title: "收藏夹同步失败", message: message) { Task { await reload() } }
        } else if items.isEmpty {
            EmptyStateView(title: "这个收藏夹还没有视频", systemImage: "folder", message: "收藏喜欢的视频后会显示在这里。")
                .frame(maxWidth: .infinity)
                .listRowInsets(EdgeInsets(top: 24, leading: 0, bottom: 24, trailing: 0))
                .listRowBackground(Color.clear)
        } else {
            if isSearching && arrangedItems.isEmpty {
                LibraryEmptyRow(title: "已加载的收藏中没有匹配结果", systemImage: "magnifyingglass")
            }
            ForEach(arrangedItems) { item in
                AccountLibraryManagedVideoRow(
                    item: item, timestampTitle: "收藏时间", isEditing: managementEnabled && editMode.isEditing,
                    canManage: managementEnabled && (item.aid ?? 0) > 0,
                    isWatchLaterList: false,
                    onActionFeedback: { isSuccess, message in
                        withAnimation(reduceMotion ? nil : .spring(duration: 0.24)) {
                            rowActionNotice = SearchActionFeedbackNotice(isSuccess: isSuccess, message: message)
                        }
                    }
                ) {
                    Task {
                        await viewModel.libraryManagement.perform(entries: [item], source: folder, action: .remove)
                        await reload()
                    }
                }.onAppear {
                    if !snapshot.usesLocalArrangement {
                        viewModel.requestFavoriteFolderPrefetchIfNeeded(
                            folder: folder, currentID: item.id, sortOrder: sortOrder, query: normalizedSearch)
                    }
                }
            }
            let loadMoreState = viewModel.favoriteFolderLoadMoreStates[folder.id] ?? .idle
            let refreshErrorMessage: String? = {
                if case .failed(let message) = state { return message }
                return nil
            }()
            let hasLoadMoreFailure: Bool = {
                if case .failed = loadMoreState { return true }
                return false
            }()
            if loadMoreState.isLoading || refreshErrorMessage != nil || hasLoadMoreFailure
                || viewModel.favoriteFolderHasMore[folder.id] == true
            {
                FavoriteFolderLoadMoreFooterRow(
                    loadMoreState: loadMoreState,
                    refreshErrorMessage: refreshErrorMessage,
                    hasMore: viewModel.favoriteFolderHasMore[folder.id] == true,
                    usesLocalArrangement: snapshot.usesLocalArrangement,
                    isSearching: isSearching,
                    onRetryRefresh: { Task { await reload() } },
                    onLoadMore: { viewModel.requestFavoriteFolderLoadMore(folder) })
            }
        }
    }
    private var managementEnabled: Bool {
        sessionStore.isLoggedIn
            && folder.canManage(
                accountMID: viewModel.libraryManagement.api.requestSnapshot(purpose: .interaction).currentUserMID)
    }
    private var managedTaskID: String {
        "\(sessionStore.accountConfigurationVersion)-\(sessionStore.interactionAccountCredentialVersion)-\(sessionStore.historyAccountCredentialVersion)-\(sessionStore.playbackCredentialVersion)-\(libraryRevision.revision)"
    }
    private var items: [AccountVideoEntry] { viewModel.favoriteFolderEntries[folder.id] ?? [] }
    private var normalizedSearch: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSearching: Bool { !normalizedSearch.isEmpty }
    private var usesLocalArrangement: Bool { isSearching || sortOrder != .original }
    private var visibleItems: [AccountVideoEntry] { sortOrder.arrange(items, query: normalizedSearch) }
    private var state: LoadingState { viewModel.favoriteFolderEntryStates[folder.id] ?? .idle }
    private func reload() async {
        guard !viewModel.libraryManagement.isBusy else { return }
        await viewModel.refreshFavoriteFolder(folder)
    }
}

struct FavoriteFolderManagementContent: View {
    @ObservedObject var viewModel: MineViewModel
    @ObservedObject var controller: AccountLibraryManagementController
    @Environment(\.favoriteFolderManagementActions) private var actions
    private var accountMID: Int? { controller.api.requestSnapshot(purpose: .interaction).currentUserMID }
    var body: some View {
        Group {
            if viewModel.favoriteFolders.isEmpty { LibraryEmptyRow(title: "还没有收藏夹", systemImage: "folder") }
            ForEach(viewModel.favoriteFolders) { folder in
                let editable = folder.canManage(accountMID: accountMID) && !folder.isDefaultFolder
                NavigationLink(value: FavoriteFolderRoute(folder: folder)) {
                    FavoriteFolderRow(folder: folder, showsStatus: true, showsDisclosureIndicator: false)
                }.contextMenu {
                    if editable {
                        Button("编辑收藏夹", systemImage: "pencil") { actions?.edit(folder) }
                        Button("删除收藏夹", systemImage: "trash", role: .destructive) { actions?.delete(folder) }
                    }
                }.swipeActions {
                    if editable {
                        Button("删除", role: .destructive) { actions?.delete(folder) }
                        Button("编辑") { actions?.edit(folder) }
                    }
                }
            }
        }.disabled(controller.isBusy)
    }
}

private struct FavoriteFolderManagementActions {
    let edit: (FavoriteFolder?) -> Void
    let delete: (FavoriteFolder) -> Void
}

extension EnvironmentValues {
    @Entry fileprivate var favoriteFolderManagementActions: FavoriteFolderManagementActions? = nil
}

struct FavoriteFolderManagementModifier: ViewModifier {
    @ObservedObject var viewModel: MineViewModel
    @ObservedObject var controller: AccountLibraryManagementController
    @EnvironmentObject private var sessionStore: SessionStore
    let enabled: Bool
    @State private var editorFolder: FavoriteFolder?
    @State private var showsEditor = false
    @State private var showsSort = false
    @State private var pendingDeletion: FavoriteFolder?
    private var accountMID: Int? { controller.api.requestSnapshot(purpose: .interaction).currentUserMID }
    func body(content: Content) -> some View {
        let showsBlockingAlert =
            enabled && controller.message != nil
            && AccountLibraryFeedbackPolicy.usesBlockingAlert(isError: controller.lastMessageIsError, retryCount: 0)
        let showsToast = enabled && !showsBlockingAlert && controller.message != nil
        return content.environment(
            \.favoriteFolderManagementActions,
            enabled
                ? FavoriteFolderManagementActions(
                    edit: {
                        editorFolder = $0
                        showsEditor = true
                    }, delete: { pendingDeletion = $0 }) : nil
        ).overlay(alignment: .bottom) {
            if showsToast, let text = controller.message {
                AccountLibraryToastBanner(message: text) { controller.message = nil }
            }
        }.toolbar {
            if enabled {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("创建收藏夹", systemImage: "folder.badge.plus") {
                            editorFolder = nil
                            showsEditor = true
                        }
                        Button("收藏夹排序", systemImage: "arrow.up.arrow.down") { showsSort = true }.disabled(
                            viewModel.favoriteFolders.count < 2
                                || !viewModel.favoriteFolders.allSatisfy { $0.canManage(accountMID: accountMID) })
                    } label: {
                        Label("收藏夹管理", systemImage: "ellipsis.circle")
                    }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("收藏夹管理")
                        .accessibilityIdentifier("library.favorites.actions").disabled(controller.isBusy)
                }
            }
        }.sheet(isPresented: $showsEditor) {
            FavoriteFolderEditor(folder: editorFolder, controller: controller) { await viewModel.refreshFavorites() }
                .softTopScrollEdgeContainer()
        }.sheet(isPresented: $showsSort) {
            FavoriteFolderSortSheet(folders: viewModel.favoriteFolders, controller: controller) {
                await viewModel.refreshFavorites()
            }.softTopScrollEdgeContainer()
        }.confirmationDialog(
            "删除「\(pendingDeletion?.displayTitle ?? "")」？",
            isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除收藏夹", role: .destructive) {
                guard let folder = pendingDeletion else { return }
                pendingDeletion = nil
                Task {
                    _ = await controller.mutate(purpose: .interaction) { context in
                        try await controller.api.deleteFavoriteFolder(folder, context: context)
                    }
                    await viewModel.refreshFavorites()
                    viewModel.favoriteFolderEntries[folder.id] = nil
                    viewModel.favoriteFolderEntryStates[folder.id] = nil
                }
            }
            Button("取消", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("该收藏夹中的收藏关系将被移除，此操作不能撤销。其他收藏夹不受影响。")
        }.alert(
            "管理结果",
            isPresented: Binding(
                get: { showsBlockingAlert },
                set: { if !$0 { Task { @MainActor in controller.message = nil } } })
        ) {
            Button("好") { controller.message = nil }
        } message: {
            Text(controller.message ?? "")
        }.onChange(of: enabled) { _, value in if !value { resetPresentation() } }.onChange(
            of: sessionStore.interactionAccountCredentialVersion
        ) { _, _ in resetPresentation() }
    }
    private func resetPresentation() {
        showsEditor = false
        showsSort = false
        editorFolder = nil
        pendingDeletion = nil
    }
}

private struct FavoriteFolderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @EnvironmentObject private var sessionStore: SessionStore
    let folder: FavoriteFolder?
    @ObservedObject var controller: AccountLibraryManagementController
    let reload: () async -> Void
    @State private var title = ""
    @State private var intro = ""
    @State private var isPrivate = false
    @State private var loadedFolder: FavoriteFolder?
    @State private var loading = true
    @State private var error: String?
    @State private var accountContext: LibraryManagementContext?
    private var canSave: Bool {
        FavoriteFolderEditorPolicy.canSave(
            isEditingExisting: folder != nil,
            title: title,
            intro: intro,
            isPrivate: isPrivate,
            originalTitle: loadedFolder?.displayTitle,
            originalIntro: loadedFolder?.intro,
            originalIsPrivate: loadedFolder?.isPrivateFolder,
            isLoading: loading,
            isBusy: controller.isBusy,
            hasContext: accountContext != nil)
    }
    var body: some View {
        NavigationStack {
            Form {
                if loading {
                    Section { ProgressView("正在读取收藏夹") }
                }
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                Section("基本信息") {
                    TextField("名称", text: $title)
                    TextField("简介", text: $intro, axis: .vertical).lineLimit(3...6)
                }
                Section {
                    Toggle("私密收藏夹", isOn: $isPrivate).tint(appTintColor)
                } footer: {
                    Text("设为私密后，仅自己可见该收藏夹及其中的视频。")
                }
            }.appNativeSheetRootChrome(title: folder == nil ? "创建收藏夹" : "编辑收藏夹") {
                dismiss()
            } trailing: {
                Button {
                    Task {
                        guard let accountContext else { return }
                        let ok = await controller.mutate(purpose: .interaction) { _ in
                            try await controller.api.saveFavoriteFolder(
                                folder: loadedFolder, title: title, intro: intro, isPrivate: isPrivate,
                                context: accountContext)
                        }
                        if ok {
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            await reload()
                            dismiss()
                        } else {
                            error = controller.message
                            controller.message = nil
                        }
                    }
                } label: {
                    if controller.isBusy { ProgressView().controlSize(.small) } else { Text("保存") }
                }
                .fontWeight(.semibold)
                .buttonStyle(.borderedProminent)
                .tint(appTintFillColor)
                .disabled(!canSave)
            }.task {
                do {
                    let context = try await controller.api.libraryManagementContext(purpose: .interaction)
                    accountContext = context
                    if let folder {
                        loadedFolder = try await controller.api.fetchManagedFavoriteFolder(
                            id: folder.id, context: context)
                        guard let loadedFolder, loadedFolder.canManage(accountMID: context.snapshot.currentUserMID),
                            !loadedFolder.isDefaultFolder
                        else { throw BiliAPIError.api(code: -400, message: "该收藏夹不支持编辑") }
                        title = loadedFolder.displayTitle
                        intro = loadedFolder.intro ?? ""
                        isPrivate = loadedFolder.isPrivateFolder
                    }
                } catch {
                    self.error = error.localizedDescription
                    accountContext = nil
                }
                loading = false
            }
        }.onChange(of: error) { _, newValue in
            if let newValue {
                AccessibilityNotification.Announcement(newValue).post()
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
            .interactiveDismissDisabled(controller.isBusy)
            .onChange(of: sessionStore.interactionAccountCredentialVersion) {
            _, _ in dismiss()
        }
    }
}

private struct FavoriteFolderSortSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @EnvironmentObject private var sessionStore: SessionStore
    let folders: [FavoriteFolder]
    @ObservedObject var controller: AccountLibraryManagementController
    let reload: () async -> Void
    @State private var ordered: [FavoriteFolder] = []
    @State private var context: LibraryManagementContext?
    @State private var error: String?
    private var canSave: Bool {
        FavoriteFolderSortPolicy.canSave(
            originalIDs: folders.map(\.id),
            orderedIDs: ordered.map(\.id),
            isBusy: controller.isBusy,
            hasContext: context != nil)
    }
    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                ForEach(ordered) { folder in
                    FavoriteFolderRow(folder: folder, showsStatus: true, showsDisclosureIndicator: false)
                        .moveDisabled(folder.isDefaultFolder)
                }.onMove { indices, destination in
                    var next = ordered
                    next.move(fromOffsets: indices, toOffset: destination)
                    guard
                        ordered.enumerated().filter({ $0.element.isDefaultFolder }).allSatisfy({
                            next[$0.offset].id == $0.element.id
                        })
                    else { return }
                    ordered = next
                }
            }.environment(\.editMode, .constant(.active)).disabled(controller.isBusy)
                .appNativeSheetRootChrome(title: "收藏夹排序") {
                    dismiss()
                } trailing: {
                    Button {
                        Task {
                            guard let context else { return }
                            let ok = await controller.mutate(purpose: .interaction) { _ in
                                try await controller.api.sortFavoriteFolders(ids: ordered.map(\.id), context: context)
                            }
                            if ok {
                                UINotificationFeedbackGenerator().notificationOccurred(.success)
                                await reload()
                                dismiss()
                            } else {
                                error = controller.message
                                controller.message = nil
                            }
                        }
                    } label: {
                        if controller.isBusy { ProgressView().controlSize(.small) } else { Text("保存") }
                    }
                    .fontWeight(.semibold)
                    .buttonStyle(.borderedProminent)
                    .tint(appTintFillColor)
                    .disabled(!canSave)
                }.task {
                ordered = folders
                do { context = try await controller.api.libraryManagementContext(purpose: .interaction) } catch {
                    self.error = error.localizedDescription
                }
            }
        }.onChange(of: error) { _, newValue in
            if let newValue {
                AccessibilityNotification.Announcement(newValue).post()
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
            .interactiveDismissDisabled(controller.isBusy)
            .onChange(of: sessionStore.interactionAccountCredentialVersion) {
            _, _ in dismiss()
        }
    }
}
