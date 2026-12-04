import Combine
import Foundation
import SwiftUI

@MainActor final class LiveDanmakuRenderStore: ObservableObject {
    @Published private(set) var items: [DanmakuItem] = []
    @Published private(set) var itemsRevision = 0
    @Published private(set) var chatItems: [DanmakuItem] = []
    @Published private(set) var chatItemsRevision = 0
    @Published private(set) var playbackTime: TimeInterval = 0
    @Published private(set) var isEnabled: Bool
    @Published private(set) var settings: DanmakuSettings
    @Published private(set) var connectionPhase: LiveDanmakuDiagnosticPhase = .idle
    @Published private(set) var connectionError: String?
    @Published private(set) var isLoadingHistory = false
    @Published private(set) var historyError: String?
    private var pendingLiveItems = [DanmakuItem]()
    private var pendingLiveItemsRetainingLimit = 240
    private var pendingLiveItemsFlushTask: Task<Void, Never>?
    private var defersRenderedUpdates = false
    private var deferredPlaybackTime: TimeInterval?
    private var deferredHistoryItems = [DanmakuItem]()
    private var deferredHistoryItemsRetainingLimit = 240
    init(isEnabled: Bool, settings: DanmakuSettings,
        diagnostics _: LiveDanmakuDiagnosticSnapshot = LiveDanmakuDiagnosticSnapshot(roomID: 0)) {
        self.isEnabled = isEnabled
        self.settings = settings.normalized
        items.reserveCapacity(256)
        chatItems.reserveCapacity(256)
    }
    deinit { pendingLiveItemsFlushTask?.cancel() }
    var queuedLiveItemCount: Int { pendingLiveItems.count }
    var queuedHistoryItemCount: Int { deferredHistoryItems.count }
    var itemCount: Int { items.count }
    func updateEnabled(_ isEnabled: Bool) {
        if self.isEnabled != isEnabled { self.isEnabled = isEnabled }
    }
    func updateSettings(_ settings: DanmakuSettings) {
        let normalized = settings.normalized
        if self.settings != normalized { self.settings = normalized }
    }
    func updateConnectionState(phase: LiveDanmakuDiagnosticPhase, error: String?) {
        guard connectionPhase != phase || connectionError != error else { return }
        connectionPhase = phase
        connectionError = error
    }
    func updateHistoryLoading(_ isLoading: Bool) {
        if isLoading { historyError = nil }
        if isLoadingHistory != isLoading { isLoadingHistory = isLoading }
    }
    func recordHistoryFailure(_ error: String) {
        isLoadingHistory = false
        historyError = error
    }
    func resetHistoryState() {
        isLoadingHistory = false
        historyError = nil
    }
    func updatePlaybackTime(_ playbackTime: TimeInterval) {
        let sanitizedTime = max(0, playbackTime)
        guard !defersRenderedUpdates else {
            deferredPlaybackTime = sanitizedTime
            return }
        guard abs(self.playbackTime - sanitizedTime) >= 0.1 || sanitizedTime == 0 else { return }
        self.playbackTime = sanitizedTime
    }
    func setRenderedUpdatesDeferred(_ deferred: Bool) {
        guard defersRenderedUpdates != deferred else { return }
        defersRenderedUpdates = deferred
        if deferred {
            pendingLiveItemsFlushTask?.cancel()
            pendingLiveItemsFlushTask = nil
            return }
        if let deferredPlaybackTime {
            self.deferredPlaybackTime = nil
            updatePlaybackTime(deferredPlaybackTime)
        }
        flushPendingLiveItems()
        flushDeferredHistoryItems()
    }
    func appendItems(_ newItems: [DanmakuItem], retainingLimit limit: Int) {
        guard !newItems.isEmpty else { return }
        if isEnabled { DanmakuSharedTextGlyphCache.prewarmPlainLiveItems(newItems, settings: settings) }
        let limit = max(0, limit)
        pendingLiveItemsRetainingLimit = limit
        pendingLiveItems.append(contentsOf: newItems.suffix(limit))
        if pendingLiveItems.count > limit { pendingLiveItems.removeFirst(pendingLiveItems.count - limit) }
        schedulePendingLiveItemsFlush()
    }
    func flushPendingLiveItems() {
        pendingLiveItemsFlushTask?.cancel()
        pendingLiveItemsFlushTask = nil
        guard !defersRenderedUpdates, !pendingLiveItems.isEmpty else { return }
        let itemsToAppend = pendingLiveItems
        pendingLiveItems.removeAll(keepingCapacity: true)
        items.append(contentsOf: itemsToAppend)
        if items.count > pendingLiveItemsRetainingLimit {
            items.removeFirst(items.count - pendingLiveItemsRetainingLimit)
        }
        itemsRevision &+= 1
        chatItems.append(contentsOf: itemsToAppend)
        if chatItems.count > pendingLiveItemsRetainingLimit {
            chatItems.removeFirst(chatItems.count - pendingLiveItemsRetainingLimit)
        }
        chatItemsRevision &+= 1
    }
    private func schedulePendingLiveItemsFlush() {
        guard !defersRenderedUpdates, !pendingLiveItems.isEmpty, pendingLiveItemsFlushTask == nil else { return }
        pendingLiveItemsFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds)
            guard let self, !Task.isCancelled else { return }
            self.pendingLiveItemsFlushTask = nil
            self.flushPendingLiveItems()
        }
    }
    func prependHistoryItems(_ newItems: [DanmakuItem], retainingLimit limit: Int) {
        guard !newItems.isEmpty else { return }
        guard !defersRenderedUpdates else {
            let limit = max(0, limit)
            deferredHistoryItemsRetainingLimit = limit
            deferredHistoryItems.append(contentsOf: newItems.prefix(max(0, limit - deferredHistoryItems.count)))
            if deferredHistoryItems.count > limit {
                deferredHistoryItems.removeLast(deferredHistoryItems.count - limit)
            }
            return }
        appendHistoryItems(newItems, retainingLimit: limit)
    }
    private func appendHistoryItems(_ newItems: [DanmakuItem], retainingLimit limit: Int) {
        let existingIDs = Set(chatItems.map(\.id))
        let uniqueItems = newItems.filter { !existingIDs.contains($0.id) }
        guard !uniqueItems.isEmpty else { return }
        chatItems.insert(contentsOf: uniqueItems, at: 0)
        if chatItems.count > limit { chatItems.removeLast(chatItems.count - limit) }
        chatItemsRevision &+= 1
    }
    private func flushDeferredHistoryItems() {
        guard !defersRenderedUpdates, !deferredHistoryItems.isEmpty else { return }
        let itemsToPrepend = deferredHistoryItems
        deferredHistoryItems.removeAll(keepingCapacity: true)
        appendHistoryItems(itemsToPrepend, retainingLimit: deferredHistoryItemsRetainingLimit)
    }
    func clearOverlayItems() {
        pendingLiveItemsFlushTask?.cancel()
        pendingLiveItemsFlushTask = nil
        pendingLiveItems.removeAll(keepingCapacity: true)
        deferredPlaybackTime = nil
        if !items.isEmpty {
            items.removeAll()
            itemsRevision &+= 1
        }
    }
    func clearItems() {
        clearOverlayItems()
        deferredHistoryItems.removeAll(keepingCapacity: true)
        if !chatItems.isEmpty {
            chatItems.removeAll()
            chatItemsRevision &+= 1
        }
    }
}

struct LiveDanmakuOverlaySnapshot: Equatable {
    var items: [DanmakuItem]
    var itemsRevision: Int
    var playbackTime: TimeInterval
    var isEnabled: Bool
    var settings: DanmakuSettings
    init(store: LiveDanmakuRenderStore) {
        items = store.items
        itemsRevision = store.itemsRevision
        playbackTime = store.playbackTime
        isEnabled = store.isEnabled
        settings = store.settings
    }
    static func == (lhs: LiveDanmakuOverlaySnapshot, rhs: LiveDanmakuOverlaySnapshot) -> Bool {
        lhs.itemsRevision == rhs.itemsRevision && lhs.isEnabled == rhs.isEnabled
            && lhs.settings == rhs.settings
            && (lhs.playbackTime == 0) == (rhs.playbackTime == 0)
            && abs(lhs.playbackTime - rhs.playbackTime) < 1.5
    }
}

@MainActor final class LiveDanmakuOverlayState: ObservableObject {
    @Published private(set) var snapshot: LiveDanmakuOverlaySnapshot
    private let store: LiveDanmakuRenderStore
    private let rotationState: LiveRotationSurfaceAlignmentState
    private var cancellables = Set<AnyCancellable>()
    private var publishTask: Task<Void, Never>?
    private var defersUpdates = false
    private var hasDeferredSnapshotUpdate = false
    init(store: LiveDanmakuRenderStore, rotationState: LiveRotationSurfaceAlignmentState) {
        self.store = store
        self.rotationState = rotationState
        self.snapshot = LiveDanmakuOverlaySnapshot(store: store)
        Publishers.MergeMany(
            store.$itemsRevision.map { _ in () }.eraseToAnyPublisher(),
            store.$playbackTime.map { _ in () }.eraseToAnyPublisher(),
            store.$isEnabled.map { _ in () }.eraseToAnyPublisher(),
            store.$settings.map { _ in () }.eraseToAnyPublisher()
        ).sink { [weak self] in self?.schedulePublish() }.store(in: &cancellables)
    }
    deinit { publishTask?.cancel() }
    func setUpdatesDeferred(_ deferred: Bool) {
        guard defersUpdates != deferred else { return }
        defersUpdates = deferred
        if !deferred {
            publishTask?.cancel()
            publishTask = nil
            publishCurrentSnapshot()
        }
    }
    private func schedulePublish() {
        if defersUpdates {
            markDeferredSnapshotUpdateIfNeeded()
            return }
        guard publishTask == nil else { return }
        publishTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            self.publishTask = nil
            self.publishCurrentSnapshot()
        }
    }
    private func publishCurrentSnapshot() {
        let nextSnapshot = LiveDanmakuOverlaySnapshot(store: store)
        guard nextSnapshot != snapshot else {
            hasDeferredSnapshotUpdate = false
            return }
        if defersUpdates {
            markDeferredSnapshotUpdateIfNeeded()
            return }
        let hadDeferred = hasDeferredSnapshotUpdate
        hasDeferredSnapshotUpdate = false
        snapshot = nextSnapshot
        if hadDeferred { rotationState.recordOverlayFlush() }
    }
    private func markDeferredSnapshotUpdateIfNeeded() {
        guard !hasDeferredSnapshotUpdate else { return }
        hasDeferredSnapshotUpdate = true
        rotationState.recordOverlayDeferred()
    }
}

struct LiveDanmakuOverlay: View {
    @ObservedObject var state: LiveDanmakuOverlayState
    @ObservedObject var playerViewModel: PlayerStateViewModel
    let usesLandscapeChrome: Bool
    let isLayoutTransitioning: Bool
    let videoAspectRatio: CGFloat
    var body: some View {
        let snapshot = state.snapshot
        let shouldDriveLiveDanmaku = playerViewModel.isPlaying || playerViewModel.wantsAutoplay
        let isVisibleInCurrentOrientation = usesLandscapeChrome || !snapshot.settings.hidesInPortrait
        GeometryReader { proxy in
            DanmakuOverlayView(
                items: snapshot.items, itemsRevision: snapshot.itemsRevision, currentTime: snapshot.playbackTime,
                isPlaying: shouldDriveLiveDanmaku, playbackRate: 1,
                isEnabled: snapshot.isEnabled && isVisibleInCurrentOrientation,
                hasPresentedPlayback: playerViewModel.hasPresentedPlayback || shouldDriveLiveDanmaku,
                isLoadShedding: false, settings: snapshot.settings, topInset: usesLandscapeChrome ? 28 : 8,
                bottomInset: usesLandscapeChrome ? 84 : 54, isLayoutTransitioning: isLayoutTransitioning,
                playbackClock: nil, onPlaybackTime: nil, clockMode: .standalone
            ).padding(videoContentInsets(in: proxy.size)).padding(.horizontal, usesLandscapeChrome ? 18 : 4)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
    }
    private func videoContentInsets(in size: CGSize) -> EdgeInsets {
        guard size.width > 1, size.height > 1, videoAspectRatio > 0.1 else { return EdgeInsets() }
        if videoAspectRatio > size.width / size.height {
            let verticalInset = max(0, (size.height - size.width / videoAspectRatio) / 2)
            return EdgeInsets(top: verticalInset, leading: 0, bottom: verticalInset, trailing: 0)
        }
        let horizontalInset = max(0, (size.width - size.height * videoAspectRatio) / 2)
        return EdgeInsets(top: 0, leading: horizontalInset, bottom: 0, trailing: horizontalInset)
    }
}

struct LiveDanmakuSettingsSheet: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                DanmakuSettingsUnifiedContent(
                    isDanmakuEnabled: viewModel.isDanmakuEnabled, settings: viewModel.danmakuSettings,
                    hidesDanmakuInPortrait: Binding(
                        get: { viewModel.danmakuSettings.hidesInPortrait }, set: viewModel.setDanmakuHidesInPortrait),
                    style: .sheet, toggleDanmaku: viewModel.toggleDanmaku,
                    updateSettings: viewModel.updateDanmakuSettings).padding(.horizontal, 16).padding(.vertical, 12)
            }.navigationTitle("弹幕设置").toolbarTitleDisplayMode(.inline).toolbar {
                VideoDetailDoneToolbar(finish: { dismiss() })
            }
        }
    }
}
