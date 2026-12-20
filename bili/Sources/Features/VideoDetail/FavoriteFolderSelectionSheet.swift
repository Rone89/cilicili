import Combine
import SwiftUI

@MainActor final class VideoDetailFavoriteFolderRenderStore: ObservableObject {
    @Published private var snapshot = VideoDetailFavoriteFolderRenderSnapshot()
    var favoriteFolders: [FavoriteFolder] { snapshot.favoriteFolders }
    var favoriteFolderState: LoadingState { snapshot.favoriteFolderState }
    var isMutatingInteraction: Bool { snapshot.isMutatingInteraction }
    func update(_ next: VideoDetailFavoriteFolderRenderSnapshot) {
        guard next != snapshot else { return }
        snapshot = next
    }
}

nonisolated struct FavoriteFolderSubmitPresentation: Equatable, Sendable {
    let title: String
    let isDestructive: Bool
    let isEnabled: Bool
}

nonisolated enum FavoriteFolderSelectionPolicy {
    static func submitPresentation(
        initialSelectedIDs: Set<Int>, currentSelectedIDs: Set<Int>,
        hasFolders: Bool, isLoading: Bool, isSaving: Bool
    ) -> FavoriteFolderSubmitPresentation {
        guard hasFolders, !isLoading, !isSaving else {
            return FavoriteFolderSubmitPresentation(title: "保存", isDestructive: false, isEnabled: false)
        }
        guard currentSelectedIDs != initialSelectedIDs else {
            return FavoriteFolderSubmitPresentation(title: "保存", isDestructive: false, isEnabled: false)
        }
        if currentSelectedIDs.isEmpty && !initialSelectedIDs.isEmpty {
            return FavoriteFolderSubmitPresentation(title: "取消收藏", isDestructive: true, isEnabled: true)
        }
        return FavoriteFolderSubmitPresentation(
            title: "保存（\(currentSelectedIDs.count)）", isDestructive: false, isEnabled: true)
    }

    static func reconciledSelection(
        currentSelection: Set<Int>,
        latestFavoritedIDs: Set<Int>,
        hasInitialized: Bool,
        hasUserEdited: Bool
    ) -> Set<Int> {
        (!hasInitialized || !hasUserEdited) ? latestFavoritedIDs : currentSelection
    }
}

struct FavoriteFolderSelectionSheet: View {
    @ObservedObject var store: VideoDetailFavoriteFolderRenderStore
    let loadFavoriteFolders: (Bool) async -> Void
    let saveFavoriteFolders: (Set<Int>) async -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.appThemeSoftBadgeTextColor) private var softBadgeTextColor
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    @State private var selectedFolderIDs = Set<Int>()
    @State private var didInitializeSelection = false
    @State private var hasUserEditedSelection = false
    @State private var isSaving = false
    @State private var saveErrorMessage: String?
    @State private var retryTask: Task<Void, Never>?
    @State private var retryTaskToken: UUID?
    @State private var saveTask: Task<Void, Never>?
    @State private var saveTaskToken: UUID?
    private var initialSelectedFolderIDs: Set<Int> {
        Set(store.favoriteFolders.filter(\.isFavorited).map(\.id))
    }
    private var submitPresentation: FavoriteFolderSubmitPresentation {
        FavoriteFolderSelectionPolicy.submitPresentation(
            initialSelectedIDs: initialSelectedFolderIDs,
            currentSelectedIDs: selectedFolderIDs,
            hasFolders: !store.favoriteFolders.isEmpty,
            isLoading: store.favoriteFolderState.isLoading,
            isSaving: isSaving || store.isMutatingInteraction)
    }
    private func closeSheet() { if let splitSheetDismiss { splitSheetDismiss() } else { dismiss() } }
    var body: some View {
        NavigationStack {
            Form { folderFormContent }
                .appNativeSheetRootChrome(title: "选择收藏夹") {
                    cancelPendingTasks()
                    closeSheet()
                } trailing: {
                    if isSaving || store.isMutatingInteraction {
                        ProgressView().controlSize(.small).accessibilityLabel("正在保存收藏夹")
                    } else {
                        if submitPresentation.isDestructive {
                            Button(role: .destructive, action: saveSelection) {
                                Text(submitPresentation.title).fontWeight(.semibold)
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .disabled(!submitPresentation.isEnabled)
                            .accessibilityIdentifier("video.favoriteFolders.save")
                        } else {
                            Button(action: saveSelection) {
                                Text(submitPresentation.title).fontWeight(.semibold)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(appTintFillColor)
                            .disabled(!submitPresentation.isEnabled)
                            .accessibilityIdentifier("video.favoriteFolders.save")
                        }
                    }
                }
                .onAppear {
                    syncSelectionFromStoreIfNeeded(force: false)
                }
                .task {
                    await loadFavoriteFolders(true)
                    guard !Task.isCancelled else { return }
                    syncSelectionFromStoreIfNeeded(force: false)
                }.onChange(of: store.favoriteFolders) { _, _ in syncSelectionFromStoreIfNeeded(force: false) }
        }.interactiveDismissDisabled(isSaving || store.isMutatingInteraction)
            .videoDetailBelowPlayerSheetDetents(fallback: [.medium, .large]).onDisappear(perform: cancelPendingTasks)
    }
    @ViewBuilder private var folderFormContent: some View {
        if store.favoriteFolders.isEmpty && store.favoriteFolderState.isLoading {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("正在加载收藏夹").foregroundStyle(.secondary)
                }
            }
        } else if store.favoriteFolders.isEmpty, case .failed(let message) = store.favoriteFolderState {
            Section {
                ContentUnavailableView {
                    Label("无法加载收藏夹", systemImage: "exclamationmark.circle")
                } description: {
                    Text(message)
                } actions: {
                    Button(action: retryLoading) {
                        Label("重试", systemImage: "arrow.clockwise")
                    }.buttonStyle(.borderedProminent).tint(appTintFillColor)
                }
            }
        } else if store.favoriteFolders.isEmpty {
            Section { ContentUnavailableView("暂无收藏夹", systemImage: "folder", description: Text("请先在 B 站创建收藏夹。")) }
        } else {
            if let saveErrorMessage {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                        Text(saveErrorMessage).font(.footnote).foregroundStyle(.red)
                        Spacer(minLength: 4)
                        Button("重试", action: saveSelection).font(.footnote.weight(.semibold)).tint(softBadgeTextColor)
                    }
                }
            }
            Section {
                ForEach(store.favoriteFolders) { folder in
                    Toggle(
                        isOn: Binding(
                            get: { selectedFolderIDs.contains(folder.id) },
                            set: {
                                hasUserEditedSelection = true
                                if $0 {
                                    selectedFolderIDs.insert(folder.id)
                                } else {
                                    selectedFolderIDs.remove(folder.id)
                                }
                            })
                    ) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(folder.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text(
                                folder.isFavorited
                                    ? "\(folder.mediaCount ?? 0) 个内容 · 当前已收藏"
                                    : "\(folder.mediaCount ?? 0) 个内容"
                            ).font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 2)
                    }.toggleStyle(.switch).tint(appTintColor)
                }
            } footer: {
                Text("可同时收藏到多个文件夹；关闭所有开关后轻点「取消收藏」即可移出。")
            }
        }
    }
    private func syncSelectionFromStoreIfNeeded(force: Bool) {
        guard force || !didInitializeSelection || !hasUserEditedSelection else { return }
        selectedFolderIDs = FavoriteFolderSelectionPolicy.reconciledSelection(
            currentSelection: selectedFolderIDs,
            latestFavoritedIDs: initialSelectedFolderIDs,
            hasInitialized: didInitializeSelection,
            hasUserEdited: force ? false : hasUserEditedSelection
        )
        if !store.favoriteFolders.isEmpty || force {
            didInitializeSelection = true
        }
        if force {
            hasUserEditedSelection = false
        }
    }
    private func retryLoading() {
        retryTask?.cancel()
        let token = UUID()
        retryTaskToken = token
        retryTask = Task { @MainActor in
            await loadFavoriteFolders(true)
            guard retryTaskToken == token else { return }
            syncSelectionFromStoreIfNeeded(force: true)
            retryTask = nil
            retryTaskToken = nil
        }
    }
    private func saveSelection() {
        guard !isSaving else { return }
        saveTask?.cancel()
        let token = UUID()
        let ids = selectedFolderIDs
        saveErrorMessage = nil
        isSaving = true
        saveTaskToken = token
        saveTask = Task { @MainActor in
            let didSave = await saveFavoriteFolders(ids)
            guard saveTaskToken == token else { return }
            isSaving = false
            saveTask = nil
            saveTaskToken = nil
            if didSave {
                Haptics.success()
                closeSheet()
            } else {
                saveErrorMessage = "保存失败，请检查网络后重试"
                AccessibilityNotification.Announcement("收藏夹保存失败，请检查网络后重试").post()
            }
        }
    }
    private func cancelPendingTasks() {
        retryTask?.cancel()
        retryTask = nil
        retryTaskToken = nil
        saveTask?.cancel()
        saveTask = nil
        saveTaskToken = nil
    }
}

extension VideoDetailViewModel {
    func recordFavoriteFolderMutation(
        aid: Int, addedFolderIDs: Set<Int>, removedFolderIDs: Set<Int>,
        baseFolders: [FavoriteFolder]? = nil, now: Date = Date()
    ) {
        let confirmation = VideoDetailFavoriteFolderMutationConfirmation(
            aid: aid, addedFolderIDs: addedFolderIDs, removedFolderIDs: removedFolderIDs, recordedAt: now)
        pendingFavoriteFolderConfirmation = confirmation
        let sourceFolders = baseFolders ?? favoriteFolders
        if !sourceFolders.isEmpty {
            favoriteFolders = confirmation.applying(to: sourceFolders)
            favoriteFolderState = .loaded
        }
    }

    func applyFetchedFavoriteFolders(_ fetchedFolders: [FavoriteFolder], aid: Int, now: Date = Date()) {
        let resolvedFolders: [FavoriteFolder]
        if let confirmation = pendingFavoriteFolderConfirmation {
            if confirmation.aid != aid || confirmation.isExpired(at: now) {
                pendingFavoriteFolderConfirmation = nil
                resolvedFolders = fetchedFolders
            } else if confirmation.isSatisfied(by: fetchedFolders) {
                pendingFavoriteFolderConfirmation = nil
                resolvedFolders = fetchedFolders
            } else {
                resolvedFolders = confirmation.applying(to: fetchedFolders)
            }
        } else {
            resolvedFolders = fetchedFolders
        }
        favoriteFolders = resolvedFolders
        favoriteFolderState = .loaded
        interactionState.isFavorited = resolvedFolders.contains { $0.isFavorited }
    }

    func loadFavoriteFoldersForCurrentVideo(forceRefresh: Bool = false) async {
        guard !isPlaybackInvalidatedForNavigation else { return }
        guard let aid = detail.aid else {
            favoriteFolders = []
            favoriteFolderState = .failed("当前视频信息尚未加载完成，请稍后重试")
            return
        }
        let bvid = detail.bvid
        let account = api.requestSnapshot(purpose: .interaction)
        let hasCachedMismatch =
            !favoriteFolders.isEmpty && (favoriteFolders.contains(where: \.isFavorited) != interactionState.isFavorited)
        guard forceRefresh || favoriteFolders.isEmpty || hasCachedMismatch else { return }
        func isCurrentRequest() -> Bool {
            let snap = api.requestSnapshot(purpose: .interaction)
            return snap.currentUserMID == account.currentUserMID
                && snap.playbackCredentialVersion == account.playbackCredentialVersion
                && !isPlaybackInvalidatedForNavigation && isCurrentVideoContext(aid: aid, bvid: bvid)
        }
        favoriteFolderState = .loading
        do {
            let folders = try await api.fetchFavoriteFolders(for: aid)
            guard isCurrentRequest() else { return }
            applyFetchedFavoriteFolders(folders, aid: aid)
        } catch BiliAPIError.missingSESSDATA {
            guard isCurrentRequest() else { return }
            favoriteFolders = []
            favoriteFolderState = .failed("请先登录后再查看收藏夹")
        } catch {
            guard isCurrentRequest() else { return }
            if favoriteFolders.isEmpty {
                favoriteFolderState = .failed(error.localizedDescription)
            } else {
                favoriteFolderState = .loaded
            }
        }
    }
    @discardableResult func setFavoriteFolders(selectedIDs: Set<Int>) async -> Bool {
        guard let aid = detail.aid else {
            interactionMessage = "当前视频信息尚未加载完成，请稍后重试"
            return false
        }
        let bvid = detail.bvid
        let currentIDs = Set(favoriteFolders.filter(\.isFavorited).map(\.id))
        let addIDs = selectedIDs.subtracting(currentIDs)
        let removeIDs = currentIDs.subtracting(selectedIDs)
        guard !addIDs.isEmpty || !removeIDs.isEmpty else {
            interactionMessage = selectedIDs.isEmpty ? "未选择收藏夹" : "收藏夹未变化"
            return true
        }
        let valid = { !self.isPlaybackInvalidatedForNavigation && self.isCurrentVideoContext(aid: aid, bvid: bvid) }
        return await performInteractionMutation(.favorite, isCurrent: valid) {
            try await api.setVideoFavorite(aid: aid, addFolderIDs: addIDs, removeFolderIDs: removeIDs)
            guard valid() else { throw CancellationError() }
            interactionState.isFavorited = !selectedIDs.isEmpty
            recordFavoriteFolderMutation(aid: aid, addedFolderIDs: addIDs, removedFolderIDs: removeIDs)
            if let folders = try? await api.fetchFavoriteFolders(for: aid) {
                guard valid() else { throw CancellationError() }
                applyFetchedFavoriteFolders(folders, aid: aid)
            }
            interactionMessage = selectedIDs.isEmpty ? "已取消收藏" : "已更新收藏夹"
        }
    }
}
