import Combine
import Foundation
import SwiftUI
import UIKit

@MainActor final class AccountLibraryManagementController: ObservableObject {
    @Published private(set) var isBusy = false
    @Published private(set) var batchProgress: LibraryBatchProgress?
    @Published var message: String?
    @Published var lastMessageIsError = false
    @Published private var pendingRetry: PendingRetry?
    private(set) var displayedContexts: [BiliAccountPurpose: LibraryManagementContext] = [:]
    let api: BiliAPIClient
    private struct Step {
        let aids: [Int]
        var action: LibraryVideoManagementAction
        var copiedToTarget = false
    }
    private struct PendingRetry {
        let source: FavoriteFolder?
        let context: LibraryManagementContext
        let steps: [Step]
    }
    init(api: BiliAPIClient) { self.api = api }
    func setDisplayedContext(_ snapshot: BiliAPIClient.RequestSnapshot, purpose: BiliAccountPurpose) {
        if let retry = pendingRetry, retry.context.purpose == purpose,
            retry.context.snapshot.currentUserMID != snapshot.currentUserMID
                || retry.context.snapshot.cookieHeader != snapshot.cookieHeader
                || retry.context.snapshot.playbackCredentialVersion != snapshot.playbackCredentialVersion
        {
            pendingRetry = nil
        }
        displayedContexts[purpose] = LibraryManagementContext(purpose: purpose, snapshot: snapshot)
    }
    func clearDisplayedContext(purpose: BiliAccountPurpose) {
        displayedContexts[purpose] = nil
        if pendingRetry?.context.purpose == purpose { pendingRetry = nil }
    }
    func retryItemCount(source: FavoriteFolder?) -> Int {
        guard let retry = pendingRetry, retry.source?.id == source?.id else { return 0 }
        return retry.steps.reduce(0) { $0 + $1.aids.count }
    }
    func retryUnfinished(source: FavoriteFolder?) async {
        guard !isBusy, let retry = pendingRetry, retry.source?.id == source?.id else { return }
        pendingRetry = nil
        await execute(steps: retry.steps, source: retry.source, context: retry.context)
    }
    func perform(entries: [AccountVideoEntry], source: FavoriteFolder?, action: LibraryVideoManagementAction) async {
        guard !isBusy, !entries.isEmpty else { return }
        pendingRetry = nil
        guard let context = displayedContexts[source == nil ? .historyRead : .interaction] else {
            lastMessageIsError = true
            message = "操作已停止或账号已切换，请检查列表状态"
            return
        }
        let aids = Array(Set(entries.compactMap(\.aid).filter { $0 > 0 })).sorted()
        guard aids.count == entries.count else {
            lastMessageIsError = true
            message = "选择包含无法管理的视频，请重新选择"
            return
        }
        let steps = stride(from: 0, to: aids.count, by: 20).map { start in
            Step(aids: Array(aids[start..<min(start + 20, aids.count)]), action: action)
        }
        await execute(steps: steps, source: source, context: context)
    }
    private func execute(steps: [Step], source: FavoriteFolder?, context: LibraryManagementContext) async {
        isBusy = true
        message = nil
        lastMessageIsError = false
        defer {
            isBusy = false
            batchProgress = nil
        }
        var remaining = steps
        let total = steps.reduce(0) { $0 + $1.aids.count }
        var result = LibraryBatchResult()
        do {
            guard await api.isCurrentLibraryContext(context) else { throw CancellationError() }
            if let source, !source.canManage(accountMID: context.snapshot.currentUserMID) {
                throw BiliAPIError.api(code: -400, message: "没有管理该收藏夹的权限")
            }
            while let step = remaining.first {
                try Task.checkCancellation()
                let stage: String =
                    switch step.action {
                    case .remove: step.copiedToTarget ? "正在从来源收藏夹移除" : "正在移除"
                    case .copy: "正在复制到目标收藏夹"
                    case .move: "正在加入目标收藏夹"
                    }
                batchProgress = LibraryBatchProgress(completed: result.completed, total: total, stage: stage)
                switch step.action {
                case .remove:
                    if let source {
                        try await api.changeFavoriteResources(
                            aids: step.aids, removeFolderID: source.id, context: context)
                    } else {
                        try await api.removeWatchLater(aids: step.aids, context: context)
                    }
                case .copy(let target), .move(let target):
                    guard let source, target != source.id else { throw BiliAPIError.missingPayload }
                    try await api.changeFavoriteResources(aids: step.aids, addFolderID: target, context: context)
                    if case .move = step.action {
                        remaining[0].action = .remove
                        remaining[0].copiedToTarget = true
                        try Task.checkCancellation()
                        batchProgress = LibraryBatchProgress(
                            completed: result.completed, total: total, stage: "正在从来源收藏夹移除")
                        try await api.changeFavoriteResources(
                            aids: step.aids, removeFolderID: source.id, context: context)
                    }
                }
                result.completed += step.aids.count
                remaining.removeFirst()
                batchProgress = LibraryBatchProgress(completed: result.completed, total: total, stage: stage)
            }
        } catch {
            result.copiedButNotRemoved = remaining.filter(\.copiedToTarget).reduce(0) { $0 + $1.aids.count }
            let contextIsCurrent = await api.isCurrentLibraryContext(context)
            let stopped = error is CancellationError || Task.isCancelled || !contextIsCurrent
            result.failure = stopped ? "操作已停止或账号已切换，请检查列表状态" : error.localizedDescription
            if !stopped, !remaining.isEmpty {
                pendingRetry = PendingRetry(source: source, context: context, steps: remaining)
            }
        }
        lastMessageIsError = result.failure != nil || result.copiedButNotRemoved > 0
        message = result.message
    }
    func mutate(purpose: BiliAccountPurpose, operation: (LibraryManagementContext) async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        pendingRetry = nil
        isBusy = true
        defer { isBusy = false }
        do {
            let context = try await api.libraryManagementContext(purpose: purpose)
            try await operation(context)
            lastMessageIsError = false
            message = "操作完成"
            return true
        } catch {
            lastMessageIsError = true
            message = error is CancellationError ? "账号已切换，已停止操作" : error.localizedDescription
            return false
        }
    }
}

struct AccountLibraryManagedVideoRow: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.openVideoOwnerRouteAction) private var openVideoOwnerRoute
    let item: AccountVideoEntry
    let timestampTitle: String
    let isEditing, canManage: Bool
    var isWatchLaterList = false
    var isHistoryList = false
    var removalActionTitle = "移除"
    var formattedTimestampOverride: String? = nil
    var onActionFeedback: ((Bool, String) -> Void)? = nil
    let remove: () -> Void
    var body: some View {
        let isSyntheticPGCID = item.bvid.hasPrefix("ep") || item.bvid.hasPrefix("ss")
        let shareURL: URL? = {
            if let episodeID = item.pgcEpisodeID, episodeID > 0 {
                return URL(string: "https://www.bilibili.com/bangumi/play/ep\(episodeID)")
            }
            if !item.bvid.isEmpty, !isSyntheticPGCID {
                return URL(string: "https://www.bilibili.com/video/\(item.bvid)")
            }
            if let seasonID = item.pgcSeasonID, seasonID > 0 {
                return URL(string: "https://www.bilibili.com/bangumi/play/ss\(seasonID)")
            }
            return nil
        }()
        let showsPGCBadge = isHistoryList && item.isPGCHistoryEntry
        let badgeText = showsPGCBadge ? (item.historyBadge?.trimmedNil ?? "番剧") : nil
        let showsAddWatchLater = AccountLibraryPresentationPolicy.showsAddToWatchLaterContextAction(
            isWatchLaterList: isWatchLaterList, aid: item.aid)
        let ownerRoute = item.owner.flatMap { $0.mid > 0 ? $0 : nil }
        Group {
            if isEditing {
                LibraryVideoRow(
                    item: item, timestampTitle: timestampTitle, badgeText: badgeText,
                    formattedTimestampOverride: formattedTimestampOverride)
            } else {
                VideoRouteLink(item.videoItem) {
                    LibraryVideoRow(
                        item: item, timestampTitle: timestampTitle, badgeText: badgeText,
                        formattedTimestampOverride: formattedTimestampOverride)
                }
            }
        }.tag(item.id).accessibilityIdentifier("library.video.\(item.id)").swipeActions(
            edge: .trailing, allowsFullSwipe: AccountLibrarySwipeRemovalPolicy.allowsFullSwipe
        ) {
            if canManage {
                Button(removalActionTitle, action: remove).tint(.red).accessibilityIdentifier(
                    "library.video.swipeRemove.\(item.id)")
            }
        }.contextMenu {
            if (ownerRoute != nil && openVideoOwnerRoute != nil) || showsAddWatchLater {
                Section {
                    if let ownerRoute, let openVideoOwnerRoute {
                        Button("查看 UP 主空间", systemImage: "person.crop.circle") {
                            openVideoOwnerRoute(ownerRoute)
                        }
                    }
                    if showsAddWatchLater {
                        Button("添加到稍后再看", systemImage: "clock.badge.plus") {
                            Task { await addToWatchLater() }
                        }
                    }
                }
            }
            Section {
                if let shareURL {
                    Button(showsPGCBadge ? "复制链接" : "复制视频链接", systemImage: "link") {
                        copyText(shareURL.absoluteString, message: showsPGCBadge ? "已复制链接" : "已复制视频链接")
                    }
                }
                if !item.bvid.isEmpty && !isSyntheticPGCID {
                    Button("复制 BV 号", systemImage: "doc.on.doc") {
                        copyText(item.bvid, message: "已复制 \(item.bvid)")
                    }
                }
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Label(showsPGCBadge ? "分享" : "分享视频", systemImage: "square.and.arrow.up")
                    }
                }
            }
            if canManage {
                Section {
                    Button(removalActionTitle, systemImage: "trash", role: .destructive, action: remove)
                }
            }
        }
    }
    private func copyText(_ text: String, message: String) {
        UIPasteboard.general.string = text
        Haptics.success()
        AccessibilityNotification.Announcement(message).post()
        onActionFeedback?(true, message)
    }
    private func addToWatchLater() async {
        guard let aid = item.aid, aid > 0 else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onActionFeedback?(false, "当前视频暂不支持稍后再看")
            return
        }
        do {
            let context = try await dependencies.api.libraryManagementContext(purpose: .historyRead)
            try await dependencies.api.setWatchLater(aid: aid, added: true, context: context)
            Haptics.success()
            onActionFeedback?(true, "已添加到稍后再看")
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            onActionFeedback?(false, error.localizedDescription)
        }
    }
}

struct AccountLibraryVideoManagementModifier: ViewModifier {
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var controller: AccountLibraryManagementController
    let enabled: Bool
    let entries: [AccountVideoEntry]
    let source: FavoriteFolder?
    let folders: [FavoriteFolder]
    @Binding var selection: Set<String>
    @Binding var editMode: EditMode
    let reload: () async -> Void
    var isRootTab = false
    @State private var confirmsRemoval = false
    @State private var transferAction: LibraryVideoManagementAction?
    func body(content: Content) -> some View {
        let candidateFolders = enabled ? folders.filter { $0.id != source?.id } : []
        let retryCount = controller.retryItemCount(source: source)
        let showsBlockingAlert =
            enabled && controller.message != nil
            && AccountLibraryFeedbackPolicy.usesBlockingAlert(
                isError: controller.lastMessageIsError, retryCount: retryCount)
        let showsToast = enabled && !showsBlockingAlert && controller.message != nil
        return managedBase(content).disabled(controller.isBusy).overlay {
            if enabled, let progress = controller.batchProgress {
                VStack(spacing: 12) {
                    Text(progress.stage).font(.headline).accessibilityIdentifier("library.manage.progress.stage")
                    ProgressView(value: Double(progress.completed), total: Double(progress.total)).tint(appTintColor)
                    Text("已完成 \(progress.completed) / \(progress.total) 项").font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary).accessibilityIdentifier("library.manage.progress.count")
                }.padding(20).frame(maxWidth: 280).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                    .allowsHitTesting(false)
            }
        }.overlay(alignment: .bottom) {
            if showsToast, let text = controller.message {
                AccountLibraryToastBanner(message: text) { controller.message = nil }
            }
        }.confirmationDialog("移除所选的 \(selection.count) 项？", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("移除", role: .destructive) { run(.remove) }.accessibilityIdentifier("library.manage.confirmRemove")
            Button("取消", role: .cancel) {}
        } message: {
            Text(source == nil ? "仅从稍后再看中移除。" : "仅取消当前收藏夹内的收藏，不影响其他收藏夹。")
        }.sheet(isPresented: Binding(get: { transferAction != nil }, set: { if !$0 { transferAction = nil } })) {
            NavigationStack {
                List {
                    ForEach(candidateFolders) { folder in
                        Button {
                            guard let action = transferAction else { return }
                            transferAction = nil
                            if case .move = action { run(.move(folder.id)) } else { run(.copy(folder.id)) }
                        } label: {
                            FavoriteFolderRow(folder: folder)
                        }
                    }
                    if candidateFolders.isEmpty { Text("没有其他收藏夹，请先创建一个收藏夹").foregroundStyle(.secondary) }
                }.appNativeSheetRootChrome(title: "选择目标收藏夹") {
                    transferAction = nil
                }
            }.softTopScrollEdgeContainer().appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
        }.alert(
            "管理结果",
            isPresented: Binding(
                get: { showsBlockingAlert },
                set: { if !$0 { Task { @MainActor in controller.message = nil } } })
        ) {
            if retryCount > 0 {
                Button("重试未完成的 \(retryCount) 项") {
                    controller.message = nil
                    Task {
                        await controller.retryUnfinished(source: source)
                        await reload()
                    }
                }.accessibilityIdentifier("library.manage.retry")
            }
            Button("好") { controller.message = nil }
        } message: {
            Text(controller.message ?? "")
        }.onChange(of: enabled && editMode.isEditing ? entries.map(\.id) : []) { _, _ in
            if !selection.isEmpty { selection.formIntersection(selectableIDs) }
        }.onChange(of: editMode) {
            _, mode in if !mode.isEditing { clearSelectionState() }
        }.onChange(of: enabled) { _, value in
            if !value {
                if editMode != .inactive { editMode = .inactive }
                clearSelectionState()
            }
        }.onDisappear {
            if editMode != .inactive { editMode = .inactive }
            if !selection.isEmpty { selection = [] }
        }
    }
    @ViewBuilder private func managedBase(_ content: Content) -> some View {
        if isRootTab {
            content.environment(\.editMode, $editMode).toolbar {
                if enabled {
                    if editMode.isEditing {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(selection.count == selectableIDs.count ? "取消全选" : "全选") {
                                selection = selection.count == selectableIDs.count ? [] : selectableIDs
                            }.tint(.primary).foregroundStyle(.primary).accessibilityIdentifier("library.manage.selectAll")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("移除", systemImage: "trash", role: .destructive) { confirmsRemoval = true }
                                .disabled(selection.isEmpty).accessibilityIdentifier("library.manage.remove")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        if controller.isBusy {
                            ProgressView()
                        } else {
                            Button(editMode.isEditing ? "完成" : "选择") {
                                editMode = editMode.isEditing ? .inactive : .active
                            }.tint(.primary).foregroundStyle(.primary).disabled(entries.isEmpty)
                                .accessibilityIdentifier("library.manage.select")
                        }
                    }
                }
            }
        } else {
            content.environment(\.editMode, $editMode).nativeBottomScrollEdgeBlur().nativeBottomScrollEdgeBlurVisibility(
                isHidden: false
            ).bottomBarBackButton(showsToolbar: false).toolbar {
                ToolbarItem(placement: .bottomBar) { BottomBarBackButton() }
                if enabled && editMode.isEditing {
                    ToolbarSpacer(.fixed, placement: .bottomBar)
                } else {
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                }
                if enabled {
                    ToolbarItem(placement: .topBarTrailing) {
                        if controller.isBusy {
                            ProgressView()
                        } else {
                            Button(editMode.isEditing ? "完成" : "选择") {
                                editMode = editMode.isEditing ? .inactive : .active
                            }.tint(.primary).foregroundStyle(.primary).disabled(entries.isEmpty)
                                .accessibilityIdentifier("library.manage.select")
                        }
                    }
                    if editMode.isEditing {
                        ToolbarItemGroup(placement: .bottomBar) {
                            Button(selection.count == selectableIDs.count ? "取消全选" : "全选") {
                                selection = selection.count == selectableIDs.count ? [] : selectableIDs
                            }.tint(.primary).foregroundStyle(.primary).accessibilityIdentifier("library.manage.selectAll")
                            Spacer()
                            if source != nil {
                                Button("复制", systemImage: "doc.on.doc") { transferAction = .copy(0) }
                                    .tint(.primary).foregroundStyle(.primary).disabled(
                                        selection.isEmpty
                                    ).accessibilityIdentifier("library.manage.copy")
                                Button("移动", systemImage: "folder") { transferAction = .move(0) }
                                    .tint(.primary).foregroundStyle(.primary).disabled(
                                        selection.isEmpty
                                    ).accessibilityIdentifier("library.manage.move")
                            }
                            Button("移除", systemImage: "trash", role: .destructive) { confirmsRemoval = true }.disabled(
                                selection.isEmpty
                            ).accessibilityIdentifier("library.manage.remove")
                        }
                    }
                }
            }.toolbarBackground(.automatic, for: .bottomBar).toolbarVisibility(.visible, for: .bottomBar)
        }
    }
    private var selectableIDs: Set<String> { Set(entries.filter { ($0.aid ?? 0) > 0 }.map(\.id)) }
    private func clearSelectionState() {
        selection = []
        transferAction = nil
        confirmsRemoval = false
    }
    private func run(_ action: LibraryVideoManagementAction) {
        let selected = entries.filter { selection.contains($0.id) }
        Task {
            await controller.perform(entries: selected, source: source, action: action)
            selection = []
            await reload()
        }
    }
}

@MainActor final class AccountLibraryRevisionObserver: ObservableObject {
    @Published private(set) var revision = 0
    private weak var boundStore: LibraryStore?
    private var boundPurpose: BiliAccountPurpose?
    private var cancellable: AnyCancellable?
    func bind(store: LibraryStore, purpose: BiliAccountPurpose) {
        guard boundStore !== store || boundPurpose != purpose else { return }
        boundStore = store
        boundPurpose = purpose
        let initial = store.accountLibraryRevision(for: purpose)
        if revision != initial { revision = initial }
        if purpose == .historyRead {
            cancellable = store.$accountWatchLaterChangeRevision.removeDuplicates().sink { [weak self] value in
                guard let self, self.revision != value else { return }
                self.revision = value
            }
        } else {
            cancellable = store.$accountFavoriteChangeRevision.removeDuplicates().sink { [weak self] value in
                guard let self, self.revision != value else { return }
                self.revision = value
            }
        }
    }
}
