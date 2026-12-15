import Combine
import SwiftUI
import UIKit

private enum LiveRoomChatLayoutMetrics {
    static let chatOverlaySpacing: CGFloat = 12
    static let bottomContentClearance: CGFloat = 24
}

private let liveRoomGroupedBackground = Color(.systemGroupedBackground)

struct LiveRoomChatTimelineSnapshot: Equatable {
    var items: [DanmakuItem]
    var itemsRevision: Int
    var isEnabled: Bool
    var connectionPhase: LiveDanmakuDiagnosticPhase
    var connectionError: String?
    var isLoadingHistory: Bool
    var historyError: String?
    init(store: LiveDanmakuRenderStore) {
        items = store.chatItems
        itemsRevision = store.chatItemsRevision
        isEnabled = store.isEnabled
        connectionPhase = store.connectionPhase
        connectionError = store.connectionError
        isLoadingHistory = store.isLoadingHistory
        historyError = store.historyError
    }
    static func == (lhs: LiveRoomChatTimelineSnapshot, rhs: LiveRoomChatTimelineSnapshot) -> Bool {
        lhs.itemsRevision == rhs.itemsRevision && lhs.isEnabled == rhs.isEnabled
            && lhs.connectionPhase == rhs.connectionPhase && lhs.connectionError == rhs.connectionError
            && lhs.isLoadingHistory == rhs.isLoadingHistory && lhs.historyError == rhs.historyError
    }
}

@MainActor final class LiveRoomChatTimelineState: ObservableObject {
    @Published private(set) var snapshot: LiveRoomChatTimelineSnapshot
    private let store: LiveDanmakuRenderStore
    private let rotationState: LiveRotationSurfaceAlignmentState
    private var cancellables = Set<AnyCancellable>()
    private var publishTask: Task<Void, Never>?
    private var defersUpdates = false
    private var hasDeferredSnapshotUpdate = false
    init(store: LiveDanmakuRenderStore, rotationState: LiveRotationSurfaceAlignmentState) {
        self.store = store
        self.rotationState = rotationState
        self.snapshot = LiveRoomChatTimelineSnapshot(store: store)
        Publishers.MergeMany(
            store.$chatItemsRevision.map { _ in () }.eraseToAnyPublisher(),
            store.$isEnabled.map { _ in () }.eraseToAnyPublisher(),
            store.$connectionPhase.map { _ in () }.eraseToAnyPublisher(),
            store.$connectionError.map { _ in () }.eraseToAnyPublisher(),
            store.$isLoadingHistory.map { _ in () }.eraseToAnyPublisher(),
            store.$historyError.map { _ in () }.eraseToAnyPublisher()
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
        let nextSnapshot = LiveRoomChatTimelineSnapshot(store: store)
        guard nextSnapshot != snapshot else {
            hasDeferredSnapshotUpdate = false
            return }
        if defersUpdates {
            markDeferredSnapshotUpdateIfNeeded()
            return }
        let hadDeferred = hasDeferredSnapshotUpdate
        hasDeferredSnapshotUpdate = false
        snapshot = nextSnapshot
        if hadDeferred { rotationState.recordChatFlush() }
    }
    private func markDeferredSnapshotUpdateIfNeeded() {
        guard !hasDeferredSnapshotUpdate else { return }
        hasDeferredSnapshotUpdate = true
        rotationState.recordChatDeferred()
    }
}

struct LiveRoomShellContentView: View {
    @MainActor final class State: ObservableObject {
        struct Layout: Equatable {
            var width, height, topSafeAreaInset, bottomSafeAreaInset, trailingChromeClearance, playerHeight: CGFloat
            var adaptiveMode: VideoDetailAdaptiveMode
            var playerColumnWidth: CGFloat
            var contentColumnWidth: CGFloat
        }
        @Published private(set) var layout: Layout
        @Published private(set) var videoSheetContext: AppVideoSheetContext = .defaultCompact
        let chatTimelineState: LiveRoomChatTimelineState
        var layoutWidth: CGFloat { layout.width }
        var layoutHeight: CGFloat { layout.height }
        var topSafeAreaInset: CGFloat { layout.topSafeAreaInset }
        var bottomSafeAreaInset: CGFloat { layout.bottomSafeAreaInset }
        var trailingChromeClearance: CGFloat { layout.trailingChromeClearance }
        var playerHeight: CGFloat { layout.playerHeight }
        var adaptiveMode: VideoDetailAdaptiveMode { layout.adaptiveMode }
        var playerColumnWidth: CGFloat { layout.playerColumnWidth }
        var contentColumnWidth: CGFloat { layout.contentColumnWidth }
        init(layoutWidth: CGFloat = 393, layoutHeight: CGFloat = 852, chatStore: LiveDanmakuRenderStore,
            rotationState: LiveRotationSurfaceAlignmentState) {
            self.layout = Layout(
                width: layoutWidth, height: layoutHeight, topSafeAreaInset: 0, bottomSafeAreaInset: 0,
                trailingChromeClearance: 0, playerHeight: 0, adaptiveMode: .compactStacked,
                playerColumnWidth: 0, contentColumnWidth: 0)
            self.chatTimelineState = LiveRoomChatTimelineState(store: chatStore, rotationState: rotationState)
        }
        func setChatUpdatesDeferred(_ deferred: Bool) { chatTimelineState.setUpdatesDeferred(deferred) }
        func updateVideoSheetContext(_ context: AppVideoSheetContext) {
            if videoSheetContext != context {
                videoSheetContext = context
            }
        }
        func update(
            layoutWidth: CGFloat, layoutHeight: CGFloat, topSafeAreaInset: CGFloat, bottomSafeAreaInset: CGFloat,
            trailingChromeClearance: CGFloat = 0, playerHeight: CGFloat,
            adaptiveMode: VideoDetailAdaptiveMode = .compactStacked,
            playerColumnWidth: CGFloat = 0, contentColumnWidth: CGFloat = 0) {
            let nextLayout = Layout(
                width: resolved(layout.width, layoutWidth), height: resolved(layout.height, layoutHeight),
                topSafeAreaInset: resolved(layout.topSafeAreaInset, topSafeAreaInset),
                bottomSafeAreaInset: resolved(layout.bottomSafeAreaInset, bottomSafeAreaInset),
                trailingChromeClearance: resolved(layout.trailingChromeClearance, trailingChromeClearance),
                playerHeight: resolved(layout.playerHeight, playerHeight),
                adaptiveMode: adaptiveMode,
                playerColumnWidth: resolved(layout.playerColumnWidth, playerColumnWidth),
                contentColumnWidth: resolved(layout.contentColumnWidth, contentColumnWidth))
            if nextLayout != layout { layout = nextLayout }
        }
        private func resolved(_ current: CGFloat, _ candidate: CGFloat) -> CGFloat {
            abs(current - candidate) > 0.5 ? candidate : current
        }
    }
    let viewModel: LiveRoomViewModel
    @ObservedObject var state: State
    let onOpenAnchorProfile: (VideoOwner) -> Void
    var body: some View {
        Group {
            if state.adaptiveMode == .twoColumnSplit, state.playerColumnWidth > 1, state.contentColumnWidth > 1 {
                LiveRoomSplitLayoutView(viewModel: viewModel, state: state, onOpenAnchorProfile: onOpenAnchorProfile)
            } else {
                LiveRoomPortraitLayoutView(viewModel: viewModel, state: state, onOpenAnchorProfile: onOpenAnchorProfile)
            }
        }.frame(width: state.layoutWidth, height: state.layoutHeight, alignment: .top).clipped().ignoresSafeArea()
    }
}

struct LiveRoomVisualBackdrop: View {
    var body: some View { liveRoomGroupedBackground.frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea() }
}

struct LiveRoomChatFollowState {
    private(set) var followsLatest = true
    private(set) var unreadCount = 0
    private var isUserScrolling = false
    private var lastObservedItemID: String?
    var shouldScrollToLatest: Bool { followsLatest && !isUserScrolling }
    var jumpToLatestTitle: String {
        guard unreadCount > 0 else { return "最新弹幕" }
        return unreadCount > 99 ? "99+ 条新弹幕" : "\(unreadCount) 条新弹幕"
    }
    mutating func update(phase: ScrollPhase, distanceFromLatest: CGFloat) {
        switch phase {
        case .interacting, .decelerating: isUserScrolling = true
        case .idle where isUserScrolling:
            isUserScrolling = false
            followsLatest = distanceFromLatest <= 32
            if followsLatest { unreadCount = 0 }
        default: break
        }
    }
    mutating func recordVisibleItems(_ items: ArraySlice<DanmakuItem>) {
        guard let latestID = items.last?.id else {
            if followsLatest {
                lastObservedItemID = nil
                unreadCount = 0
            }
            return
        }
        if followsLatest {
            lastObservedItemID = latestID
            unreadCount = 0
            return
        }
        defer { lastObservedItemID = latestID }
        guard let previousID = lastObservedItemID else { return }
        guard previousID != latestID else { return }
        if let idx = items.lastIndex(where: { $0.id == previousID }) {
            let delta = items.distance(from: items.index(after: idx), to: items.endIndex)
            if delta > 0 { unreadCount = min(unreadCount + delta, 999) }
        } else {
            unreadCount = min(unreadCount + items.count, 999)
        }
    }
    mutating func jumpToLatest() {
        followsLatest = true
        isUserScrolling = false
        unreadCount = 0
    }
}

nonisolated enum LiveRoomChatDisplayOrder {
    static func newestFirst(_ chronologicalItems: ArraySlice<DanmakuItem>) -> [DanmakuItem] {
        Array(chronologicalItems.reversed())
    }
}

private struct LiveRoomPlainDanmakuTimeline: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var renderState: LiveRoomChatTimelineState
    let isDanmakuEnabled: Bool
    let bottomSafeAreaInset: CGFloat
    var additionalBottomInset: CGFloat = 0
    var trailingChromeClearance: CGFloat = 0
    var usesDarkForeground = true
    let onEnableDanmaku: () -> Void
    var onReconnect: (() -> Void)? = nil
    @State private var followState = LiveRoomChatFollowState()
    private let topAnchorID = "live-room-plain-danmaku-top"
    private var visibleItems: ArraySlice<DanmakuItem> { renderState.snapshot.items.suffix(120) }
    private var displayedItems: [DanmakuItem] { LiveRoomChatDisplayOrder.newestFirst(visibleItems) }
    private var bottomContentInset: CGFloat {
        max(bottomSafeAreaInset, 0) + max(additionalBottomInset, 0) + LiveRoomChatLayoutMetrics.bottomContentClearance
    }
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if !isDanmakuEnabled || !renderState.snapshot.isEnabled {
                ContentUnavailableView {
                    Label("弹幕已关闭", systemImage: "text.bubble")
                } actions: {
                    Button("开启弹幕", action: onEnableDanmaku).buttonStyle(.bordered).controlSize(.large)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleItems.isEmpty {
                LiveRoomDanmakuEmptyState(
                    phase: renderState.snapshot.connectionPhase, error: renderState.snapshot.connectionError,
                    isLoadingHistory: renderState.snapshot.isLoadingHistory,
                    historyError: renderState.snapshot.historyError, onReconnect: onReconnect
                ).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if renderState.snapshot.connectionPhase == .failed, let onReconnect {
                        Button {
                            Haptics.light()
                            onReconnect()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange).accessibilityHidden(true)
                                Text("直播弹幕连接中断").foregroundStyle(.primary)
                                Spacer(minLength: 6)
                                Label("点按重连", systemImage: "arrow.clockwise")
                                    .foregroundStyle(appTintColor).fontWeight(.semibold)
                            }.font(.caption).padding(.horizontal, 12).frame(minHeight: 44)
                                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.75)
                                }.contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }.buttonStyle(.plain).padding(.horizontal, 12).padding(.top, 8)
                            .accessibilityIdentifier("ui.live.danmaku.reconnect")
                    } else if let connectionNotice {
                        Text(connectionNotice).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14)
                            .padding(.top, 8)
                    }
                    timeline
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var connectionNotice: String? {
        switch renderState.snapshot.connectionPhase {
        case .fetchingConfig, .connecting, .authenticating: return "正在连接直播弹幕…"
        case .reconnecting: return "正在重新连接弹幕…"
        case .failed: return "直播弹幕连接失败"
        default: return nil
        }
    }
    private var timeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    Color.clear.frame(height: 1).accessibilityHidden(true).id(topAnchorID)
                    ForEach(displayedItems) { item in
                        LiveRoomPlainDanmakuRow(item: item, usesDarkForeground: usesDarkForeground).id(item.id)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.top, 6)
                    .padding(.bottom, bottomContentInset)
            }.scrollIndicators(.hidden)
                .nativeBottomScrollEdgeBlur(isEnabled: true)
                .defaultScrollAnchor(.top, for: .initialOffset)
                .onScrollPhaseChange { _, phase, context in
                    let wasFollowing = followState.shouldScrollToLatest
                    let distanceFromTop = max(0, context.geometry.contentOffset.y + context.geometry.contentInsets.top)
                    followState.update(phase: phase, distanceFromLatest: distanceFromTop)
                    if !wasFollowing, followState.shouldScrollToLatest { scrollToLatest(using: proxy) }
                }.onAppear {
                    followState.recordVisibleItems(visibleItems)
                    scrollToLatest(using: proxy)
                }.onChange(of: renderState.snapshot.itemsRevision) { _, _ in
                    followState.recordVisibleItems(visibleItems)
                    scrollToLatest(using: proxy)
                }.overlay(alignment: .top) {
                    if !followState.followsLatest {
                        Button {
                            Haptics.light()
                            followState.jumpToLatest()
                            scrollToLatest(using: proxy)
                        } label: {
                            Label(followState.jumpToLatestTitle, systemImage: "arrow.up.to.line")
                                .font(.footnote.weight(.semibold))
                                .monospacedDigit()
                                .padding(.horizontal, 14).frame(minHeight: 44).contentShape(Capsule())
                        }.buttonStyle(.plain).foregroundStyle(usesDarkForeground ? Color.white : Color.primary)
                            .biliRegularGlassEffect(interactive: true, in: Capsule())
                            .padding(.top, 10)
                            .padding(.trailing, trailingChromeClearance)
                            .accessibilityLabel(
                                followState.unreadCount > 0
                                    ? "回到顶部最新弹幕，有 \(followState.unreadCount) 条新弹幕" : "回到顶部最新弹幕")
                    }
                }
        }
    }
    private func scrollToLatest(using proxy: ScrollViewProxy) {
        guard followState.shouldScrollToLatest else { return }
        DispatchQueue.main.async {
            guard followState.shouldScrollToLatest else { return }
            proxy.scrollTo(topAnchorID, anchor: .top)
        }
    }
}

private struct LiveRoomPlainDanmakuRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var scaledEmoteSize: CGFloat = 24
    let item: DanmakuItem
    let usesDarkForeground: Bool
    private var sender: (name: String, usesFallback: Bool) {
        guard let senderName = item.senderName?.nilIfEmpty else { return ("匿名用户", true) }
        return (senderName, false)
    }
    var body: some View {
        messageContent.padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).commentCopyContextMenu(text: item.text, title: "复制弹幕")
            .accessibilityElement(children: .combine).accessibilityLabel("直播弹幕，\(sender.name)：\(item.text)")
    }
    @ViewBuilder private var messageContent: some View {
        let senderColor =
            sender.usesFallback
            ? (usesDarkForeground ? Color.white.opacity(0.72) : Color.secondary)
            : (usesDarkForeground ? Color(uiColor: AppThemeTintColor.staticUIColor(hex: "#40C8E0")) : AppThemeTintColor.liveSenderTeal)
        let messageColor: Color = usesDarkForeground ? .white : .primary
        let category = dynamicTypeSize.uiContentSizeCategory
        let messageFont = Font(AppTypography.Role.liveChatBody.uiFont(contentSizeCategory: category))
        if item.inlineEmotes.isEmpty {
            let senderFont = Font(AppTypography.Role.liveChatName.uiFont(contentSizeCategory: category))
            Text(
                "\(Text("\(sender.name)：").font(senderFont).foregroundColor(senderColor))\(Text(item.text).font(messageFont).foregroundColor(messageColor))"
            ).fixedSize(horizontal: false, vertical: true)
        } else {
            BiliEmoteText(content: nil, plainText: item.text, inlineEmotes: item.inlineEmotes, font: messageFont,
                textColor: messageColor, emoteSize: min(max(scaledEmoteSize, 20), 38), leadingName: sender.name,
                leadingNameColor: senderColor, showsLinkButtons: false, fillsAvailableWidth: true,
                typographyRole: .liveChatBody, leadingNameTypographyRole: .liveChatName)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct LiveRoomPortraitLayoutView: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    @ObservedObject var state: LiveRoomShellContentView.State
    let onOpenAnchorProfile: (VideoOwner) -> Void
    @State private var showsRoomInfo = false
    var body: some View {
        VStack(spacing: 0) {
            Color.black.frame(height: state.topSafeAreaInset).accessibilityHidden(true)
            Color.clear.frame(height: state.playerHeight).accessibilityHidden(true)
            LiveRoomBelowPlayerAnchorStrip(
                viewModel: viewModel, trailingChromeClearance: state.trailingChromeClearance,
                onOpenAnchorProfile: onOpenAnchorProfile, onOpenRoomInfo: { showsRoomInfo = true }
            )
            LiveRoomPlainDanmakuTimeline(
                renderState: state.chatTimelineState, isDanmakuEnabled: viewModel.isDanmakuEnabled,
                bottomSafeAreaInset: state.bottomSafeAreaInset, trailingChromeClearance: state.trailingChromeClearance,
                usesDarkForeground: false,
                onEnableDanmaku: { viewModel.setDanmakuEnabled(true) },
                onReconnect: { viewModel.refreshLiveToLatest() }
            )
        }.background(liveRoomGroupedBackground).ignoresSafeArea()
            .environment(\.appVideoSheetContext, state.videoSheetContext)
            .appFullWidthVideoSheet(
                isPresented: $showsRoomInfo,
                context: state.videoSheetContext,
                kind: .mediumOrLarge,
                anchorsToSplitCommentsColumn: true
            ) {
                LiveRoomInfoSheet(viewModel: viewModel).softTopScrollEdgeContainer()
            }
    }
}

private struct LiveRoomSplitLayoutView: View {
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @ObservedObject var viewModel: LiveRoomViewModel
    @ObservedObject var state: LiveRoomShellContentView.State
    let onOpenAnchorProfile: (VideoOwner) -> Void
    @State private var showsRoomInfo = false

    private var onlineCount: String? {
        viewModel.isLive && viewModel.onlineActionText != "-" ? viewModel.onlineText : nil
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                Color.black.frame(height: state.topSafeAreaInset).accessibilityHidden(true)
                Color.clear.frame(height: state.playerHeight).accessibilityHidden(true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 12) {
                            Button {
                                onOpenAnchorProfile(viewModel.anchorOwner)
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    PlaybackDetailOwnerAvatarImage(
                                        urlString: viewModel.anchorFace, side: 40, pixelSize: 120, showsShadow: false,
                                        showsBorder: false
                                    ).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(viewModel.anchorName)
                                                .appTypography(.commentAuthor, fallback: .subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            if !viewModel.isLive {
                                                LiveRoomStatusBadge(isLive: false, style: .standard)
                                            }
                                            if let onlineCount {
                                                Text(onlineCount)
                                                    .font(.caption)
                                                    .monospacedDigit()
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                                    .fixedSize(horizontal: true, vertical: false)
                                            }
                                        }
                                        if !viewModel.title.isEmpty {
                                            Text(viewModel.title)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }
                                    }
                                }
                                .frame(minHeight: LiveRoomLayoutPolicy.minimumInteractiveControlHeight, alignment: .top)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(
                                "主播 \(viewModel.anchorName)\(viewModel.isLive ? "" : "，未开播")\(viewModel.title.isEmpty ? "" : "，\(viewModel.title)")")
                            .accessibilityHint("打开主播主页")

                            Spacer(minLength: 8)

                            HStack(spacing: 8) {
                                if viewModel.anchorUIDForFollow != nil {
                                    Button {
                                        Task { await viewModel.toggleFollowAnchor() }
                                    } label: {
                                        HStack(spacing: 5) {
                                            if viewModel.isMutatingAnchorFollow {
                                                ProgressView().controlSize(.mini)
                                                    .tint(viewModel.isFollowingAnchor ? .secondary : .white)
                                            }
                                            Text(viewModel.isFollowingAnchor ? "已关注" : "+ 关注")
                                                .font(.caption.weight(.semibold))
                                        }
                                        .foregroundStyle(viewModel.isFollowingAnchor ? Color.secondary : Color.white)
                                        .padding(.horizontal, 12).frame(minHeight: 38).background(
                                            viewModel.isFollowingAnchor ? Color(.tertiarySystemFill) : appTintFillColor,
                                            in: Capsule())
                                        .padding(.vertical, 3).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .frame(minHeight: LiveRoomLayoutPolicy.minimumInteractiveControlHeight)
                                    .disabled(viewModel.isMutatingAnchorFollow)
                                    .sensoryFeedback(.selection, trigger: viewModel.isFollowingAnchor)
                                    .accessibilityLabel(viewModel.isFollowingAnchor ? "已关注主播" : "关注主播")
                                    .accessibilityIdentifier("ui.live.follow")
                                }
                                Button {
                                    showsRoomInfo = true
                                } label: {
                                    Label("简介", systemImage: "info.circle")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10).frame(minHeight: 38)
                                        .background(Color(.tertiarySystemFill), in: Capsule())
                                        .padding(.vertical, 3).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .frame(minHeight: LiveRoomLayoutPolicy.minimumInteractiveControlHeight)
                                .accessibilityIdentifier("ui.live.roomInfo")
                            }
                        }

                        if viewModel.areaText != nil || viewModel.roomID > 0 || viewModel.liveTimeText != nil {
                            Divider()
                            PlaybackSettingsWrappingFlowLayout(spacing: 8, rowSpacing: 8) {
                                if let area = viewModel.areaText {
                                    metadataChip(area, systemImage: "tag")
                                }
                                if viewModel.roomID > 0 {
                                    metadataChip("房间号 \(viewModel.roomID)", systemImage: "number")
                                }
                                if viewModel.isLive, let liveTime = viewModel.liveTimeText,
                                    liveTime != "0000-00-00 00:00:00"
                                {
                                    metadataChip("开播 \(liveTime)", systemImage: "clock")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, max(state.bottomSafeAreaInset, 16) + 12)
                }
                .scrollIndicators(.hidden)
                .nativeBottomScrollEdgeBlur(isEnabled: true)
                .background(Color(.secondarySystemGroupedBackground))
            }
            .frame(width: state.playerColumnWidth, height: state.layoutHeight, alignment: .top)

            Divider()

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text("实时弹幕")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    if let onlineCount {
                        Text(onlineCount)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, max(state.topSafeAreaInset, 10))
                .padding(.bottom, 10)
                .padding(.leading, 14)
                .padding(.trailing, LiveRoomLayoutPolicy.anchorStripTrailingPadding(
                    trailingChromeClearance: state.trailingChromeClearance))
                .background(Color(.secondarySystemGroupedBackground))
                .overlay(alignment: .bottom) { Divider() }

                LiveRoomPlainDanmakuTimeline(
                    renderState: state.chatTimelineState, isDanmakuEnabled: viewModel.isDanmakuEnabled,
                    bottomSafeAreaInset: state.bottomSafeAreaInset,
                    trailingChromeClearance: state.trailingChromeClearance,
                    usesDarkForeground: false,
                    onEnableDanmaku: { viewModel.setDanmakuEnabled(true) },
                    onReconnect: { viewModel.refreshLiveToLatest() }
                )
            }
            .frame(width: max(state.contentColumnWidth - 1, 1), height: state.layoutHeight, alignment: .top)
            .background(liveRoomGroupedBackground)
        }
        .background(liveRoomGroupedBackground)
        .ignoresSafeArea()
        .environment(\.appVideoSheetContext, state.videoSheetContext)
        .appFullWidthVideoSheet(
            isPresented: $showsRoomInfo,
            context: state.videoSheetContext,
            kind: .mediumOrLarge,
            anchorsToSplitCommentsColumn: true
        ) {
            LiveRoomInfoSheet(viewModel: viewModel).softTopScrollEdgeContainer()
        }
    }

    private func metadataChip(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(.tertiarySystemFill), in: Capsule())
    }
}

nonisolated enum LiveRoomLayoutPolicy {
    static let minimumInteractiveControlHeight: CGFloat = 44
    static func quickActionColumns(isAccessibilitySize: Bool) -> Int { isAccessibilitySize ? 2 : 3 }
    static func anchorStripTrailingPadding(trailingChromeClearance: CGFloat) -> CGFloat {
        16 + max(0, trailingChromeClearance)
    }
    static func showsOnlineCountBelowAnchorName(isAccessibilitySize: Bool) -> Bool {
        isAccessibilitySize
    }
    static func roomIDCopyBadgeText(roomID: Int, didCopy: Bool) -> String {
        didCopy ? "已复制 \(roomID)" : "\(roomID)"
    }
}

private struct LiveRoomBelowPlayerAnchorStrip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @ObservedObject var viewModel: LiveRoomViewModel
    var trailingChromeClearance: CGFloat = 0
    let onOpenAnchorProfile: (VideoOwner) -> Void
    let onOpenRoomInfo: () -> Void
    private var onlineCount: String? {
        viewModel.isLive && viewModel.onlineActionText != "-" ? viewModel.onlineText : nil
    }
    var body: some View {
        let stacksOnlineBelow = LiveRoomLayoutPolicy.showsOnlineCountBelowAnchorName(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        HStack(spacing: 10) {
            Button {
                onOpenAnchorProfile(viewModel.anchorOwner)
            } label: {
                HStack(spacing: 9) {
                    PlaybackDetailOwnerAvatarImage(
                        urlString: viewModel.anchorFace, side: 34, pixelSize: 96, showsShadow: false, showsBorder: false
                    ).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(viewModel.anchorName)
                                .appTypography(.commentAuthor, fallback: .subheadline.weight(.semibold))
                                .foregroundStyle(.primary).lineLimit(1)
                            if !viewModel.isLive {
                                LiveRoomStatusBadge(isLive: false, style: .standard)
                            }
                            if let onlineCount, !stacksOnlineBelow {
                                Text(onlineCount).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        if let onlineCount, stacksOnlineBelow {
                            Text(onlineCount).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                        }
                        if !viewModel.title.isEmpty {
                            Text(viewModel.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }.frame(minHeight: LiveRoomLayoutPolicy.minimumInteractiveControlHeight).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(
                    "主播 \(viewModel.anchorName)\(viewModel.isLive ? "" : "，未开播")\(viewModel.title.isEmpty ? "" : "，\(viewModel.title)")")
                .accessibilityHint("打开主播主页")
            Spacer(minLength: 8)
            if viewModel.anchorUIDForFollow != nil {
                Button {
                    Task { await viewModel.toggleFollowAnchor() }
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isMutatingAnchorFollow {
                            ProgressView().controlSize(.mini)
                                .tint(viewModel.isFollowingAnchor ? .secondary : .white)
                        }
                        Text(viewModel.isFollowingAnchor ? "已关注" : "+ 关注").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(viewModel.isFollowingAnchor ? Color.secondary : Color.white)
                    .padding(.horizontal, 12).frame(minHeight: 38).background(
                        viewModel.isFollowingAnchor ? Color(.tertiarySystemFill) : appTintFillColor, in: Capsule())
                    .padding(.vertical, 3).contentShape(Rectangle())
                }.buttonStyle(.plain).frame(minHeight: LiveRoomLayoutPolicy.minimumInteractiveControlHeight)
                    .disabled(viewModel.isMutatingAnchorFollow)
                    .sensoryFeedback(.selection, trigger: viewModel.isFollowingAnchor)
                    .accessibilityLabel(viewModel.isFollowingAnchor ? "已关注主播" : "关注主播")
                    .accessibilityIdentifier("ui.live.follow")
            }
            Button(action: onOpenRoomInfo) {
                Label("简介", systemImage: "info.circle").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).frame(minHeight: 38).background(Color(.tertiarySystemFill), in: Capsule())
                    .padding(.vertical, 3).contentShape(Rectangle())
            }.buttonStyle(.plain).frame(minHeight: LiveRoomLayoutPolicy.minimumInteractiveControlHeight)
                .accessibilityIdentifier("ui.live.roomInfo")
        }.padding(.leading, 16)
            .padding(
                .trailing, LiveRoomLayoutPolicy.anchorStripTrailingPadding(trailingChromeClearance: trailingChromeClearance)
            ).padding(.vertical, 6).background(Color(.secondarySystemGroupedBackground))
            .overlay(alignment: .bottom) { Divider() }
    }
}

private struct LiveRoomInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: LiveRoomViewModel
    @State private var didCopyRoomID = false
    @State private var copyResetTask: Task<Void, Never>?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(viewModel.title).appTypography(.liveRoomTitle, fallback: .headline)
                        .accessibilityAddTraits(.isHeader).commentCopyContextMenu(text: viewModel.title, title: "复制标题")
                    if let description = viewModel.descriptionText {
                        Text(description).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    LabeledContent("房间号") {
                        Button {
                            let roomIDString = String(viewModel.roomID)
                            UIPasteboard.general.string = roomIDString
                            Haptics.success()
                            AccessibilityNotification.Announcement("已复制房间号 \(roomIDString)").post()
                            didCopyRoomID = true
                            copyResetTask?.cancel()
                            copyResetTask = Task { @MainActor in
                                try? await Task.sleep(for: .seconds(2))
                                guard !Task.isCancelled else { return }
                                didCopyRoomID = false
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: didCopyRoomID ? "checkmark" : "doc.on.doc")
                                    .font(.caption2.weight(.semibold))
                                Text(
                                    LiveRoomLayoutPolicy.roomIDCopyBadgeText(
                                        roomID: viewModel.roomID, didCopy: didCopyRoomID)
                                ).font(.subheadline.weight(.medium)).monospacedDigit()
                            }.foregroundStyle(didCopyRoomID ? Color.green : Color.primary)
                                .padding(.horizontal, 10).frame(minHeight: 34)
                                .background(
                                    (didCopyRoomID ? Color.green.opacity(0.12) : Color(.tertiarySystemFill)),
                                    in: Capsule()
                                ).padding(.vertical, 5).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .frame(minHeight: LiveRoomLayoutPolicy.minimumInteractiveControlHeight)
                            .accessibilityLabel("房间号 \(viewModel.roomID)")
                            .accessibilityHint("轻点复制房间号")
                            .accessibilityIdentifier("ui.live.info.copyRoomID")
                    }
                    if viewModel.isLive, viewModel.onlineActionText != "-" {
                        detailRow("在线", value: viewModel.onlineActionText)
                    }
                    if let area = viewModel.areaText { detailRow("分区", value: area) }
                    if let liveTime = viewModel.liveTimeText { detailRow("开播时间", value: liveTime) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }.appNativeSheetRootChrome(title: "直播简介") {
                dismiss()
            }.onDisappear {
                copyResetTask?.cancel()
                copyResetTask = nil
            }
        }
    }
    private func detailRow(_ title: String, value: String) -> some View {
        LabeledContent(title) {
            Text(value).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}

private enum LiveRoomPortraitMoreDestination: Hashable { case danmaku, diagnostics }

private struct LiveSettingsToastHostModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var toastMessage: String?
    let topPadding: CGFloat
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let toastMessage {
                PlaybackSettingsToastBanner(message: toastMessage) {
                    dismissToast()
                }.padding(.top, topPadding)
            }
        }.task(id: toastMessage) {
            guard let text = toastMessage else { return }
            AccessibilityNotification.Announcement(text).post()
            let duration = PlaybackSettingsLayoutPolicy.toastDurationSeconds(
                isVoiceOverRunning: UIAccessibility.isVoiceOverRunning,
                isSwitchControlRunning: UIAccessibility.isSwitchControlRunning)
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            dismissToast()
        }
    }
    private func dismissToast() {
        if reduceMotion {
            toastMessage = nil
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { toastMessage = nil }
        }
    }
}

struct LiveRoomPortraitPlaybackSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var viewModel: LiveRoomViewModel
    @State private var toastMessage: String?
    @State private var destination: LiveRoomPortraitMoreDestination?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    LiveRoomQuickActionsGrid(viewModel: viewModel, libraryStore: viewModel.libraryStore, style: .sheet,
                        onDismiss: { dismiss() },
                        onShowToast: { message in
                            if reduceMotion {
                                toastMessage = message
                            } else {
                                withAnimation(.easeInOut(duration: 0.2)) { toastMessage = message }
                            }
                        }
                    ).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                if !viewModel.qualityMenuItems.isEmpty || !viewModel.streamMenuItems.isEmpty {
                    Section {
                        LiveRoomInlineSelectorsCard(viewModel: viewModel, style: .sheet)
                            .listRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
                    }
                }
                if !viewModel.isLiveListenModeEnabled, let playerViewModel = viewModel.playerViewModel {
                    Section {
                        PlayerVideoDisplaySelectorsSection(viewModel: playerViewModel, style: .sheet)
                            .listRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
                    }
                }
                Section {
                    Toggle(
                        isOn: Binding(
                            get: { viewModel.libraryStore.autoPictureInPictureOnExitEnabled },
                            set: { viewModel.libraryStore.setAutoPictureInPictureOnExitEnabled($0) })
                    ) {
                        Label {
                            Text("退出时自动应用内小窗").foregroundStyle(.primary)
                        } icon: {
                            Image(systemName: "rectangle.inset.bottomright.filled").foregroundStyle(.secondary)
                        }
                    }.tint(appTintColor)
                    NavigationLink(value: LiveRoomPortraitMoreDestination.danmaku) {
                        HStack {
                            Label {
                                Text("弹幕设置").foregroundStyle(.primary)
                            } icon: {
                                Image(systemName: "text.bubble").foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(danmakuSummary).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    NavigationLink(value: LiveRoomPortraitMoreDestination.diagnostics) {
                        Label {
                            Text("直播播放诊断").foregroundStyle(.primary)
                        } icon: {
                            Image(systemName: "waveform.path.ecg.rectangle").foregroundStyle(.secondary)
                        }
                    }
                }
            }.listStyle(.insetGrouped).listSectionSpacing(12)
                .appNativeSheetRootChrome(title: "播放设置") {
                    dismiss()
                }.navigationDestination(for: LiveRoomPortraitMoreDestination.self) { destination in
                    liveRoomSubpage(destination)
                }.navigationDestination(item: $destination) { destination in
                    liveRoomSubpage(destination)
                }
        }.modifier(LiveSettingsToastHostModifier(toastMessage: $toastMessage, topPadding: 56))
    }
    @ViewBuilder private func liveRoomSubpage(_ target: LiveRoomPortraitMoreDestination) -> some View {
        switch target {
        case .danmaku:
            LiveRoomPortraitDanmakuSubpage(viewModel: viewModel)
        case .diagnostics:
            LivePlaybackDiagnosticsSheet(viewModel: viewModel, embedsNavigationStack: false)
        }
    }
    private var danmakuSummary: String {
        viewModel.isDanmakuEnabled ? "\(viewModel.danmakuSettings.danmakuKit.displayArea.title) 区域" : "已关闭"
    }
}

private struct LiveRoomQuickActionsGrid: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var viewModel: LiveRoomViewModel
    @ObservedObject var libraryStore: LibraryStore
    let style: PlaybackSettingsSurfaceStyle
    let onDismiss: () -> Void
    let onShowToast: (String) -> Void
    @State private var isCapturingScreenshot = false
    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 8),
            count: LiveRoomLayoutPolicy.quickActionColumns(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize))
    }
    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            quickTile(title: viewModel.isDanmakuEnabled ? "弹幕已开" : "弹幕已关",
                systemImage: viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble",
                isActive: viewModel.isDanmakuEnabled, isToggle: true, action: viewModel.toggleDanmaku
            ).sensoryFeedback(.selection, trigger: viewModel.isDanmakuEnabled)
            quickTile(title: isCapturingScreenshot ? "保存中" : "截图", systemImage: "camera", isActive: false,
                isLoading: isCapturingScreenshot, isDisabled: isCapturingScreenshot) {
                guard !isCapturingScreenshot else { return }
                isCapturingScreenshot = true
                Task { @MainActor in
                    defer { isCapturingScreenshot = false }
                    let result = await PlaybackScreenshotSaver.captureAndSave(from: viewModel.playerViewModel)
                    if result == .saved { Haptics.success() }
                    onShowToast(result.toastMessage)
                }
            }
            quickTile(title: "立即小窗", systemImage: "pip.enter", isActive: false,
                isDisabled: viewModel.playerViewModel == nil || viewModel.isLiveListenModeEnabled) {
                guard !viewModel.isLiveListenModeEnabled else { return }
                viewModel.pendingInAppMiniPlayerAfterSettingsDismiss = true
                onDismiss()
            }
            quickTile(title: "画中画", systemImage: libraryStore.pictureInPictureEnabled ? "pip.fill" : "pip",
                isActive: libraryStore.pictureInPictureEnabled, isToggle: true
            ) { libraryStore.setPictureInPictureEnabled(!libraryStore.pictureInPictureEnabled) }
            quickTile(title: "后台播放",
                systemImage: viewModel.isBackgroundPlaybackEnabled ? "speaker.wave.2.fill" : "speaker.wave.2",
                isActive: viewModel.isBackgroundPlaybackEnabled, isToggle: true
            ) { viewModel.setBackgroundPlaybackEnabled(!viewModel.isBackgroundPlaybackEnabled) }
            quickTile(title: viewModel.isSwitchingLiveListenMode
                    ? "切换中" : (viewModel.isLiveListenModeEnabled ? "听直播中" : "听直播"), systemImage: "headphones",
                isActive: viewModel.isLiveListenModeEnabled, isToggle: true,
                isLoading: viewModel.isSwitchingLiveListenMode, isDisabled: viewModel.isSwitchingLiveListenMode,
                action: viewModel.toggleLiveListenMode)
        }
    }
    private func quickTile(
        title: String, systemImage: String, isActive: Bool, isToggle: Bool = false, isLoading: Bool = false,
        isDisabled: Bool = false, action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 5) {
                if isLoading {
                    ProgressView().controlSize(.small).frame(height: 18)
                } else {
                    Image(systemName: systemImage).font(.system(size: 18, weight: .medium)).frame(height: 18)
                        .accessibilityHidden(true)
                }
                Text(title).font(.caption2.weight(.medium)).monospacedDigit()
                    .lineLimit(2).minimumScaleFactor(0.85).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(isActive ? appTintColor : Color.primary).padding(.horizontal, 6)
                .padding(.vertical, 8).frame(
                    maxWidth: .infinity, minHeight: PlaybackSettingsLayoutPolicy.quickTileMinHeight,
                    maxHeight: .infinity)
                .background(
                    isActive ? style.activeTileBackground(tint: appTintColor) : style.tileBackground, in: shape
                ).overlay {
                    shape.strokeBorder(
                        isActive ? style.activeTileBorder(tint: appTintColor) : style.cardBorder, lineWidth: 0.7)
                }.contentShape(shape)
        }.buttonStyle(.borderless).disabled(isDisabled).opacity(isDisabled ? 0.45 : 1)
            .accessibilityValue(isToggle ? (isActive ? "已开启" : "已关闭") : "")
            .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

private struct LiveRoomInlineSelectorsCard: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @ObservedObject var viewModel: LiveRoomViewModel
    let style: PlaybackSettingsSurfaceStyle
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !viewModel.qualityMenuItems.isEmpty {
                selectorGroup(title: "画质", current: viewModel.currentQualityTitle) {
                    ForEach(viewModel.qualityMenuItems) { item in
                        selectorChip(title: item.title, isSelected: item.isSelected) {
                            viewModel.selectQuality(qn: item.qn)
                        }
                    }
                }
            }
            if !viewModel.qualityMenuItems.isEmpty && !viewModel.streamMenuItems.isEmpty {
                Rectangle().fill(style.dividerColor).frame(height: 0.5)
            }
            if !viewModel.streamMenuItems.isEmpty {
                selectorGroup(title: "线路", current: viewModel.currentStreamTitle) {
                    ForEach(viewModel.streamMenuItems) { item in
                        selectorChip(title: item.title, isSelected: item.isSelected) {
                            viewModel.selectStreamCandidate(id: item.id)
                        }
                    }
                }
            }
        }
    }
    private func selectorGroup<Chips: View>(title: String, current: String?, @ViewBuilder chips: () -> Chips
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                if let current { Text(current).font(.caption.weight(.semibold)).foregroundStyle(appTintColor) }
            }
            PlaybackSettingsWrappingFlowLayout(spacing: 7, rowSpacing: 7) { chips() }
        }
    }
    private func selectorChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark").font(.caption2.weight(.bold)).accessibilityHidden(true)
                }
                Text(title).font(.caption.weight(isSelected ? .semibold : .regular))
            }.foregroundStyle(isSelected ? appTintColor : Color.primary).padding(.horizontal, 12).padding(.vertical, 6)
                .frame(minHeight: PlaybackSettingsLayoutPolicy.selectorPillMinHeight).background(
                    isSelected ? style.activePillBackground(tint: appTintColor) : style.pillBackground, in: Capsule()
                ).overlay {
                    Capsule().strokeBorder(
                        isSelected ? style.activeTileBorder(tint: appTintColor) : .clear, lineWidth: 0.7)
                }.contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct LiveRoomLandscapeSettingsDrawerOverlay: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var viewModel: LiveRoomViewModel
    let drawerWidth: CGFloat
    let close: () -> Void
    @State private var navigationPath: [LiveRoomPortraitMoreDestination] = []
    @State private var toastMessage: String?
    @State private var dragTranslationX: CGFloat = 0
    var body: some View {
        let panelShape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let usesOpaqueSurface = reduceTransparency || colorSchemeContrast == .increased
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.32).ignoresSafeArea().onTapGesture(perform: close)
            NavigationStack(path: $navigationPath) {
                ScrollView {
                    LiveRoomPlaybackSettingsPanel(style: .landscapeGlass, viewModel: viewModel, onDismiss: close,
                        onOpenDanmakuStyle: { navigationPath.append(.danmaku) },
                        onOpenDiagnostics: { navigationPath.append(.diagnostics) },
                        onShowToast: { message in
                            if reduceMotion {
                                toastMessage = message
                            } else {
                                withAnimation(.easeInOut(duration: 0.2)) { toastMessage = message }
                            }
                        }
                    ).padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 16)
                }
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .appNativeSheetRootChrome(title: "播放设置") {
                    close()
                }
                .navigationDestination(for: LiveRoomPortraitMoreDestination.self) { destination in
                    switch destination {
                    case .danmaku:
                        LiveRoomPortraitDanmakuSubpage(viewModel: viewModel, style: .landscapeGlass)
                            .scrollContentBackground(.hidden)
                            .background(Color.clear)
                    case .diagnostics:
                        LivePlaybackDiagnosticsSheet(viewModel: viewModel, embedsNavigationStack: false)
                            .scrollContentBackground(.hidden)
                            .background(Color.clear)
                    }
                }
            }
            .modifier(LiveSettingsToastHostModifier(toastMessage: $toastMessage, topPadding: 52))
            .frame(width: drawerWidth)
            .frame(maxHeight: .infinity)
            .background {
                if usesOpaqueSurface {
                    panelShape.fill(Color(uiColor: .secondarySystemBackground))
                } else {
                    panelShape.fill(.ultraThinMaterial)
                }
            }
            .clipShape(panelShape)
            .overlay {
                panelShape.strokeBorder(
                    Color.white.opacity(usesOpaqueSurface ? 0.28 : 0.16), lineWidth: usesOpaqueSurface ? 1 : 0.5)
            }
            .offset(x: max(0, dragTranslationX))
            .gesture(
                DragGesture(minimumDistance: 20, coordinateSpace: .local)
                    .onChanged { value in
                        guard navigationPath.isEmpty, value.translation.width > 0,
                            abs(value.translation.width) > abs(value.translation.height)
                        else { return }
                        dragTranslationX = value.translation.width
                    }
                    .onEnded { value in
                        guard navigationPath.isEmpty else {
                            dragTranslationX = 0
                            return
                        }
                        let shouldDismiss =
                            value.translation.width > min(drawerWidth * 0.28, 72)
                            || value.predictedEndTranslation.width > drawerWidth * 0.45
                        if shouldDismiss {
                            dragTranslationX = 0
                            close()
                        } else if reduceMotion {
                            dragTranslationX = 0
                        } else {
                            withAnimation(.snappy(duration: 0.22)) { dragTranslationX = 0 }
                        }
                    }
            )
            .padding(.vertical, 12).padding(.trailing, 12).environment(\.colorScheme, .dark)
        }
    }
}

private struct LiveRoomPortraitDanmakuSubpage: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: LiveRoomViewModel
    var style: PlaybackSettingsSurfaceStyle = .sheet

    var body: some View {
        ScrollView {
            DanmakuSettingsUnifiedContent(
                isDanmakuEnabled: viewModel.isDanmakuEnabled,
                settings: viewModel.danmakuSettings,
                hidesDanmakuInPortrait: Binding(
                    get: { viewModel.danmakuSettings.hidesInPortrait },
                    set: viewModel.setDanmakuHidesInPortrait
                ),
                style: style,
                toggleDanmaku: viewModel.toggleDanmaku,
                updateSettings: viewModel.updateDanmakuSettings
            ).padding(.horizontal, 16).padding(.vertical, 12)
        }.appNativeSheetSubpageChrome(title: "弹幕设置") {
            dismiss()
        }
    }
}

struct LiveRoomPlaybackSettingsPanel: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let style: PlaybackSettingsSurfaceStyle
    @ObservedObject var viewModel: LiveRoomViewModel
    let onDismiss: () -> Void
    let onOpenDanmakuStyle: () -> Void
    let onOpenDiagnostics: () -> Void
    var onShowToast: (String) -> Void = { _ in }
    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            LiveRoomQuickActionsGrid(
                viewModel: viewModel, libraryStore: viewModel.libraryStore, style: style, onDismiss: onDismiss,
                onShowToast: onShowToast)
            if !viewModel.qualityMenuItems.isEmpty {
                pillCard(title: "画质") {
                    ForEach(viewModel.qualityMenuItems) { item in
                        optionPill(title: item.title, isSelected: item.isSelected) {
                            viewModel.selectQuality(qn: item.qn)
                        }
                    }
                }
            }
            if !viewModel.streamMenuItems.isEmpty {
                pillCard(title: "线路") {
                    ForEach(viewModel.streamMenuItems) { item in
                        optionPill(title: item.title, isSelected: item.isSelected) {
                            viewModel.selectStreamCandidate(id: item.id)
                        }
                    }
                }
            }
            if !viewModel.isLiveListenModeEnabled, let playerViewModel = viewModel.playerViewModel {
                PlayerVideoDisplaySelectorsSection(viewModel: playerViewModel, style: style)
                    .padding(14)
                    .background(style.cardBackground, in: cardShape)
                    .overlay { cardShape.strokeBorder(style.cardBorder, lineWidth: 0.5) }
            }
            VStack(spacing: 0) {
                Toggle(
                    isOn: Binding(
                        get: { viewModel.libraryStore.autoPictureInPictureOnExitEnabled },
                        set: { viewModel.libraryStore.setAutoPictureInPictureOnExitEnabled($0) })
                ) {
                    Label {
                        Text("退出时自动应用内小窗").foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "rectangle.inset.bottomright.filled").foregroundStyle(.secondary)
                    }.font(.subheadline)
                }.tint(appTintColor).padding(.horizontal, 14).padding(.vertical, 10)
                Divider().overlay(style.dividerColor)
                actionRow(title: "弹幕设置", systemImage: "text.bubble",
                    value: viewModel.isDanmakuEnabled ? "\(viewModel.danmakuSettings.danmakuKit.displayArea.title) 区域" : "已关闭",
                    action: onOpenDanmakuStyle)
                Divider().overlay(style.dividerColor)
                actionRow(
                    title: "直播播放诊断", systemImage: "waveform.path.ecg.rectangle", value: nil, action: onOpenDiagnostics)
            }.background(style.cardBackground, in: cardShape)
                .overlay { cardShape.strokeBorder(style.cardBorder, lineWidth: 0.5) }
        }
    }
    private func pillCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            PlaybackSettingsWrappingFlowLayout(spacing: 8, rowSpacing: 8) { content() }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(style.cardBackground, in: shape)
            .overlay { shape.strokeBorder(style.cardBorder, lineWidth: 0.5) }
    }
    private func optionPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark").font(.caption2.weight(.bold)).accessibilityHidden(true)
                }
                Text(title).font(.caption.weight(isSelected ? .semibold : .regular))
            }.foregroundStyle(isSelected ? appTintColor : .primary).padding(.horizontal, 12).padding(.vertical, 6)
                .frame(minHeight: PlaybackSettingsLayoutPolicy.selectorPillMinHeight)
                .background(
                    isSelected ? style.activePillBackground(tint: appTintColor) : style.pillBackground, in: Capsule()
                ).overlay {
                    Capsule().strokeBorder(
                        isSelected ? style.activeTileBorder(tint: appTintColor) : .clear, lineWidth: 0.7)
                }.contentShape(Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
    }
    private func actionRow(title: String, systemImage: String, value: String?,
        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Label {
                    Text(title).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: systemImage).foregroundStyle(.secondary)
                }.font(.subheadline)
                Spacer(minLength: 8)
                if let value, !value.isEmpty { Text(value).font(.caption).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }.frame(minHeight: 44).padding(.horizontal, 14).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct LiveRoomDanmakuEmptyState: View {
    let phase: LiveDanmakuDiagnosticPhase
    let error: String?
    let isLoadingHistory: Bool
    let historyError: String?
    var onReconnect: (() -> Void)? = nil
    var body: some View {
        if showsLoadingIndicator {
            ProgressView(title)
                .accessibilityLabel(title)
        } else {
            ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } description: {
                if let subtitle { Text(subtitle) }
            } actions: {
                if showsReconnectAction, let onReconnect {
                    Button(action: onReconnect) {
                        Label("重新连接", systemImage: "arrow.clockwise")
                    }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                }
            }
        }
    }
    private var showsReconnectAction: Bool {
        phase == .failed || phase == .stopped
    }
    private var showsLoadingIndicator: Bool {
        if isLoadingHistory { return true }
        switch phase {
        case .idle, .fetchingConfig, .connecting, .authenticating: return true
        default: return false
        }
    }
    private var systemImage: String {
        switch phase {
        case .reconnecting: return "arrow.clockwise"
        case .failed: return "exclamationmark.triangle"
        case .stopped: return "pause.circle"
        default: return "text.bubble"
        }
    }
    private var title: String {
        if isLoadingHistory { return "正在加载最近弹幕" }
        if historyError != nil { return "最近弹幕暂时无法加载" }
        switch phase {
        case .waitingForPackets, .receiving, .rendering: return "暂时没有新弹幕"
        case .reconnecting: return "弹幕正在重新连接"
        case .failed: return "弹幕暂时不可用"
        case .stopped: return "弹幕已暂停"
        case .idle, .fetchingConfig, .connecting, .authenticating: return "正在连接直播弹幕"
        }
    }
    private var subtitle: String? {
        if historyError != nil { return "实时弹幕仍会继续接收" }
        switch phase {
        case .reconnecting: return error?.nilIfEmpty ?? "网络恢复后会继续显示"
        case .failed: return error?.nilIfEmpty ?? "请稍后再试"
        default: return nil
        }
    }
}
