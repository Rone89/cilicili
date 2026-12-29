import Combine
import Foundation
import SwiftUI

@MainActor final class LiveDanmakuRenderStore: ObservableObject {
    static let maxDisplayedChatItemCount = 120
    private(set) var items: [DanmakuItem] = []
    @Published private(set) var itemsRevision = 0
    private(set) var chatItems: [DanmakuItem] = []
    private(set) var displayedChatItems: [DanmakuItem] = []
    @Published private(set) var chatItemsRevision = 0
    @Published private(set) var playbackTime: TimeInterval = 0
    @Published private(set) var isEnabled: Bool
    @Published private(set) var settings: DanmakuSettings
    @Published private(set) var connectionPhase: LiveDanmakuDiagnosticPhase = .idle
    @Published private(set) var connectionError: String?
    @Published private(set) var isLoadingHistory = false
    @Published private(set) var historyError: String?
    private(set) var prewarmViewportWidth: CGFloat = 0
    private(set) var prewarmDisplayScale: CGFloat = 0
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
    func updateRenderViewport(width: CGFloat, scale: CGFloat = 0) {
        if width.isFinite, width > 1 { prewarmViewportWidth = width }
        if scale.isFinite, scale > 0 { prewarmDisplayScale = scale }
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
        if isEnabled {
            let env = PlaybackEnvironment.current
            let isPowerConstrained = env.isLowPowerModeEnabled || env.isThermallyConstrained
            if !isPowerConstrained {
                let usesSingleStroke = DanmakuGlyphRasterPolicy.usesSimplifiedSingleStroke(
                    isPowerConstrained: isPowerConstrained, isLoadShedding: false)
                DanmakuSharedTextGlyphCache.prewarmPlainLiveItems(
                    newItems,
                    settings: settings,
                    viewportWidth: prewarmViewportWidth > 1 ? prewarmViewportWidth : nil,
                    scale: prewarmDisplayScale > 0 ? prewarmDisplayScale : nil,
                    usesSingleStroke: usesSingleStroke,
                    isPowerConstrained: isPowerConstrained)
            }
        }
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
        rebuildDisplayedChatItems()
        chatItemsRevision &+= 1
    }
    private func schedulePendingLiveItemsFlush() {
        guard !defersRenderedUpdates, !pendingLiveItems.isEmpty, pendingLiveItemsFlushTask == nil else { return }
        let env = PlaybackEnvironment.current
        let delay = LivePlaybackPolicy.danmakuRenderBatchWindowNanoseconds(
            isPowerConstrained: env.isLowPowerModeEnabled || env.isThermallyConstrained)
        pendingLiveItemsFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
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
        rebuildDisplayedChatItems()
        chatItemsRevision &+= 1
    }
    private func rebuildDisplayedChatItems() {
        displayedChatItems = Array(chatItems.suffix(Self.maxDisplayedChatItemCount).reversed())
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
            displayedChatItems.removeAll()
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
    private var coalescer: DeferredSnapshotCoalescer<LiveDanmakuOverlaySnapshot>?
    init(store: LiveDanmakuRenderStore, rotationState: LiveRotationSurfaceAlignmentState) {
        let initial = LiveDanmakuOverlaySnapshot(store: store)
        self.snapshot = initial
        let publisher = Publishers.MergeMany(
            store.$itemsRevision.map { _ in () }.eraseToAnyPublisher(),
            store.$playbackTime.map { _ in () }.eraseToAnyPublisher(),
            store.$isEnabled.map { _ in () }.eraseToAnyPublisher(),
            store.$settings.map { _ in () }.eraseToAnyPublisher()
        ).eraseToAnyPublisher()
        self.coalescer = DeferredSnapshotCoalescer(
            initialSnapshot: initial,
            changePublisher: publisher,
            makeSnapshot: { LiveDanmakuOverlaySnapshot(store: store) },
            onPublish: { [weak self] next in self?.snapshot = next },
            onDeferred: { rotationState.recordOverlayDeferred() },
            onFlush: { rotationState.recordOverlayFlush() }
        )
    }
    func setUpdatesDeferred(_ deferred: Bool) { coalescer?.setUpdatesDeferred(deferred) }
}

nonisolated enum LiveDanmakuCanvasPolicy {
    static func insets(usesLandscapeChrome: Bool) -> (top: CGFloat, bottom: CGFloat) {
        (top: usesLandscapeChrome ? 0 : 8, bottom: usesLandscapeChrome ? 84 : 54)
    }
    static func outerPadding(in _: CGSize, videoAspectRatio _: CGFloat) -> EdgeInsets {
        EdgeInsets()
    }
}

struct LiveDanmakuOverlay: View {
    @ObservedObject var state: LiveDanmakuOverlayState
    let shouldDriveLiveDanmaku: Bool
    let hasPresentedPlayback: Bool
    let usesLandscapeChrome: Bool
    let isLayoutTransitioning: Bool
    var videoAspectRatio: CGFloat = 16.0 / 9.0
    var body: some View {
        let snapshot = state.snapshot
        let isVisibleInCurrentOrientation = usesLandscapeChrome || !snapshot.settings.hidesInPortrait
        let insets = LiveDanmakuCanvasPolicy.insets(usesLandscapeChrome: usesLandscapeChrome)
        DanmakuOverlayView(
            items: snapshot.items, itemsRevision: snapshot.itemsRevision, currentTime: snapshot.playbackTime,
            isPlaying: shouldDriveLiveDanmaku, playbackRate: 1,
            isEnabled: snapshot.isEnabled && isVisibleInCurrentOrientation,
            hasPresentedPlayback: hasPresentedPlayback || shouldDriveLiveDanmaku,
            isLoadShedding: false, settings: snapshot.settings, topInset: insets.top,
            bottomInset: insets.bottom, isLayoutTransitioning: isLayoutTransitioning,
            playbackClock: nil, onPlaybackTime: nil, clockMode: .standalone
        ).frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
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
            }.appNativeSheetRootChrome(title: "弹幕设置") {
                dismiss()
            }
        }
    }
}
