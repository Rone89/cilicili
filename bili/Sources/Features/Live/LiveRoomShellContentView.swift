import Combine
import SwiftUI

private enum LiveRoomChatLayoutMetrics {
    static let chatOverlaySpacing: CGFloat = 12
    static let bottomContentClearance: CGFloat = 24
}

private enum LiveRoomTheme {
    static let background = Color(.systemGroupedBackground)
    static let chatBubble = Color(.systemGray5)
    static let chatSender = Color(.secondaryLabel)
    static let highlightedChatBubble = Color.orange.opacity(0.16)
    static let highlightedChatSender = Color.orange
}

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
}

/// Chat can receive several messages per second. During the experimental
/// rotation path, retain the rendered list and publish its newest snapshot once
/// the player surface has settled.
@MainActor
final class LiveRoomChatTimelineState: ObservableObject {
    @Published private(set) var snapshot: LiveRoomChatTimelineSnapshot

    private let store: LiveDanmakuRenderStore
    private let rotationState: LiveRotationSurfaceAlignmentState
    private var cancellables = Set<AnyCancellable>()
    private var publishTask: Task<Void, Never>?
    private var defersUpdates = false
    private var hasDeferredSnapshotUpdate = false

    init(
        store: LiveDanmakuRenderStore,
        rotationState: LiveRotationSurfaceAlignmentState
    ) {
        self.store = store
        self.rotationState = rotationState
        self.snapshot = LiveRoomChatTimelineSnapshot(store: store)

        store.$chatItems
            .sink { [weak self] _ in self?.schedulePublish() }
            .store(in: &cancellables)
        store.$chatItemsRevision
            .sink { [weak self] _ in self?.schedulePublish() }
            .store(in: &cancellables)
        store.$isEnabled
            .sink { [weak self] _ in self?.schedulePublish() }
            .store(in: &cancellables)
        store.$connectionPhase
            .sink { [weak self] _ in self?.schedulePublish() }
            .store(in: &cancellables)
        store.$connectionError
            .sink { [weak self] _ in self?.schedulePublish() }
            .store(in: &cancellables)
        store.$isLoadingHistory
            .sink { [weak self] _ in self?.schedulePublish() }
            .store(in: &cancellables)
        store.$historyError
            .sink { [weak self] _ in self?.schedulePublish() }
            .store(in: &cancellables)
    }

    deinit {
        publishTask?.cancel()
    }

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
        // The rendered list is hidden during rotation. Recording one dirty bit
        // avoids repeatedly copying up to 120 rows on the main actor.
        if defersUpdates {
            markDeferredSnapshotUpdateIfNeeded()
            return
        }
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
            return
        }
        if defersUpdates {
            markDeferredSnapshotUpdateIfNeeded()
            return
        }

        let hadDeferredSnapshotUpdate = hasDeferredSnapshotUpdate
        hasDeferredSnapshotUpdate = false
        snapshot = nextSnapshot
        if hadDeferredSnapshotUpdate {
            rotationState.recordChatFlush()
        }
    }

    private func markDeferredSnapshotUpdateIfNeeded() {
        guard !hasDeferredSnapshotUpdate else { return }
        hasDeferredSnapshotUpdate = true
        rotationState.recordChatDeferred()
    }
}

/// 直播详情的非播放器底层，承载背景、主播栏和聊天时间线。
struct LiveRoomShellContentView: View {
    @MainActor
    final class State: ObservableObject {
        struct Layout: Equatable {
            var width: CGFloat
            var height: CGFloat
            var topSafeAreaInset: CGFloat
            var bottomSafeAreaInset: CGFloat
            var roomHeaderHeight: CGFloat
            var playerHeight: CGFloat
        }

        @Published private(set) var layout: Layout
        let chatTimelineState: LiveRoomChatTimelineState

        var layoutWidth: CGFloat { layout.width }
        var layoutHeight: CGFloat { layout.height }
        var topSafeAreaInset: CGFloat { layout.topSafeAreaInset }
        var bottomSafeAreaInset: CGFloat { layout.bottomSafeAreaInset }
        var roomHeaderHeight: CGFloat { layout.roomHeaderHeight }
        var playerHeight: CGFloat { layout.playerHeight }

        init(
            layoutWidth: CGFloat = 393,
            layoutHeight: CGFloat = 852,
            chatStore: LiveDanmakuRenderStore,
            rotationState: LiveRotationSurfaceAlignmentState
        ) {
            self.layout = Layout(
                width: layoutWidth,
                height: layoutHeight,
                topSafeAreaInset: 0,
                bottomSafeAreaInset: 0,
                roomHeaderHeight: 0,
                playerHeight: 0
            )
            self.chatTimelineState = LiveRoomChatTimelineState(
                store: chatStore,
                rotationState: rotationState
            )
        }

        func setChatUpdatesDeferred(_ deferred: Bool) {
            chatTimelineState.setUpdatesDeferred(deferred)
        }

        func update(
            layoutWidth: CGFloat,
            layoutHeight: CGFloat,
            topSafeAreaInset: CGFloat,
            bottomSafeAreaInset: CGFloat,
            roomHeaderHeight: CGFloat,
            playerHeight: CGFloat
        ) {
            let nextLayout = Layout(
                width: resolvedLayoutValue(current: layout.width, candidate: layoutWidth),
                height: resolvedLayoutValue(current: layout.height, candidate: layoutHeight),
                topSafeAreaInset: resolvedLayoutValue(
                    current: layout.topSafeAreaInset,
                    candidate: topSafeAreaInset
                ),
                bottomSafeAreaInset: resolvedLayoutValue(
                    current: layout.bottomSafeAreaInset,
                    candidate: bottomSafeAreaInset
                ),
                roomHeaderHeight: resolvedLayoutValue(
                    current: layout.roomHeaderHeight,
                    candidate: roomHeaderHeight
                ),
                playerHeight: resolvedLayoutValue(
                    current: layout.playerHeight,
                    candidate: playerHeight
                )
            )
            guard nextLayout != layout else { return }
            layout = nextLayout
        }

        private func resolvedLayoutValue(current: CGFloat, candidate: CGFloat) -> CGFloat {
            abs(current - candidate) > 0.5 ? candidate : current
        }
    }

    @ObservedObject var viewModel: LiveRoomViewModel
    @ObservedObject var state: State
    let onOpenAnchorProfile: (VideoOwner) -> Void

    var body: some View {
        LiveRoomPortraitLayoutView(
            viewModel: viewModel,
            state: state,
            onOpenAnchorProfile: onOpenAnchorProfile
        )
            .frame(width: state.layoutWidth, height: state.layoutHeight, alignment: .top)
            .clipped()
            .ignoresSafeArea()
    }
}

/// A stable system background remains visible while the chat tree is frozen
/// during rotation, without exposing the live cover or a fixed fallback color.
struct LiveRoomVisualBackdrop: View {
    var body: some View {
        LiveRoomTheme.background
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
    }
}

struct LiveRoomChatFollowState {
    private(set) var followsLatest = true
    private var isUserScrolling = false

    var shouldScrollToLatest: Bool { followsLatest && !isUserScrolling }

    mutating func update(phase: ScrollPhase, distanceToBottom: CGFloat) {
        switch phase {
        case .interacting, .decelerating:
            isUserScrolling = true
        case .idle where isUserScrolling:
            isUserScrolling = false
            followsLatest = distanceToBottom <= 32
        default:
            break
        }
    }

    mutating func jumpToLatest() {
        followsLatest = true
        isUserScrolling = false
    }
}

private struct LiveRoomPlainDanmakuTimeline: View {
    @ObservedObject var renderState: LiveRoomChatTimelineState
    let isDanmakuEnabled: Bool
    let bottomSafeAreaInset: CGFloat
    var additionalBottomInset: CGFloat = 0
    var usesDarkForeground = true
    let onEnableDanmaku: () -> Void
    @State private var followState = LiveRoomChatFollowState()
    private let bottomAnchorID = "live-room-plain-danmaku-bottom"

    private var visibleItems: ArraySlice<DanmakuItem> {
        renderState.snapshot.items.suffix(120)
    }

    private var bottomContentInset: CGFloat {
        max(bottomSafeAreaInset, 0)
            + max(additionalBottomInset, 0)
            + LiveRoomChatLayoutMetrics.bottomContentClearance
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if !isDanmakuEnabled || !renderState.snapshot.isEnabled {
                ContentUnavailableView {
                    Label("弹幕已关闭", systemImage: "text.bubble")
                } actions: {
                    Button("开启弹幕", action: onEnableDanmaku)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if visibleItems.isEmpty {
                LiveRoomDanmakuEmptyState(
                    phase: renderState.snapshot.connectionPhase,
                    error: renderState.snapshot.connectionError,
                    isLoadingHistory: renderState.snapshot.isLoadingHistory,
                    historyError: renderState.snapshot.historyError
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if let connectionNotice {
                        Text(connectionNotice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.top, 8)
                    }
                    timeline
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var connectionNotice: String? {
        switch renderState.snapshot.connectionPhase {
        case .fetchingConfig, .connecting, .authenticating:
            return "正在连接直播弹幕…"
        case .reconnecting:
            return "正在重新连接弹幕…"
        case .failed:
            return "直播弹幕连接失败"
        default:
            return nil
        }
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(visibleItems) { item in
                        LiveRoomPlainDanmakuRow(
                            item: item,
                            usesDarkForeground: usesDarkForeground
                        )
                            .id(item.id)
                    }

                    Color.clear
                        .frame(height: 1)
                        .accessibilityHidden(true)
                        .id(bottomAnchorID)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .padding(.bottom, bottomContentInset)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollPhaseChange { _, phase, context in
                let wasFollowing = followState.shouldScrollToLatest
                let distanceToBottom = context.geometry.contentSize.height - context.geometry.visibleRect.maxY
                followState.update(phase: phase, distanceToBottom: distanceToBottom)
                if !wasFollowing, followState.shouldScrollToLatest {
                    scrollToLatest(using: proxy)
                }
            }
            .onAppear {
                scrollToLatest(using: proxy)
            }
            .onChange(of: renderState.snapshot.itemsRevision) { _, _ in
                scrollToLatest(using: proxy)
            }
            .overlay(alignment: .bottomTrailing) {
                if !followState.followsLatest {
                    Button {
                        followState.jumpToLatest()
                        scrollToLatest(using: proxy)
                    } label: {
                        Label("最新弹幕", systemImage: "arrow.down.to.line")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(usesDarkForeground ? Color.white : Color.primary)
                    .biliRegularGlassEffect(interactive: true, in: Capsule())
                    .padding(.trailing, 12)
                    .padding(.bottom, bottomContentInset + LiveRoomChatLayoutMetrics.chatOverlaySpacing)
                    .accessibilityLabel("回到最新弹幕")
                }
            }
        }
    }

    private func scrollToLatest(using proxy: ScrollViewProxy) {
        guard followState.shouldScrollToLatest else { return }
        DispatchQueue.main.async {
            guard followState.shouldScrollToLatest else { return }
            proxy.scrollTo(bottomAnchorID, anchor: .bottom)
        }
    }
}

private struct LiveRoomPlainDanmakuRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let item: DanmakuItem
    let usesDarkForeground: Bool

    private var sender: (name: String, usesFallback: Bool) {
        guard let senderName = item.senderName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty
        else {
            return ("匿名用户", true)
        }
        return (senderName, false)
    }

    var body: some View {
        messageContent
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .commentCopyContextMenu(text: item.text, title: "复制弹幕")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    @ViewBuilder
    private var messageContent: some View {
        if item.inlineEmotes.isEmpty {
            Text(
                "\(Text("\(sender.name)：").font(senderFont).foregroundColor(senderColor))\(Text(item.text).font(messageFont).foregroundColor(messageColor))"
            )
                .fixedSize(horizontal: false, vertical: true)
        } else {
            BiliEmoteText(
                content: nil,
                plainText: item.text,
                inlineEmotes: item.inlineEmotes,
                font: .system(size: 15),
                textColor: messageColor,
                emoteSize: 24,
                leadingName: sender.name,
                leadingNameColor: senderColor,
                showsLinkButtons: false,
                fillsAvailableWidth: true,
                typographyRole: .liveChatBody,
                leadingNameTypographyRole: .liveChatName
            )
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var senderColor: Color {
        sender.usesFallback
            ? (usesDarkForeground ? Color.white.opacity(0.62) : Color.secondary)
            : Color.teal
    }

    private var messageColor: Color {
        usesDarkForeground ? .white : .primary
    }

    private var senderFont: Font {
        Font(
            AppTypography.Role.liveChatName.uiFont(
                contentSizeCategory: dynamicTypeSize.uiContentSizeCategory
            )
        )
    }

    private var messageFont: Font {
        Font(
            AppTypography.Role.liveChatBody.uiFont(
                contentSizeCategory: dynamicTypeSize.uiContentSizeCategory
            )
        )
    }

    private var accessibilityLabel: String {
        "直播弹幕，\(sender.name)：\(item.text)"
    }
}

private struct LiveRoomPortraitLayoutView: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    @ObservedObject var state: LiveRoomShellContentView.State
    let onOpenAnchorProfile: (VideoOwner) -> Void
    @State private var showsRoomInfo = false

    var body: some View {
        VStack(spacing: 0) {
            Color.black
                .frame(height: state.topSafeAreaInset)
                .accessibilityHidden(true)

            // The UIKit surface covers this placeholder.
            Color.clear
                .frame(height: state.playerHeight)
                .accessibilityHidden(true)

            LiveRoomBelowPlayerAnchorStrip(
                viewModel: viewModel,
                onOpenAnchorProfile: onOpenAnchorProfile,
                onOpenRoomInfo: { showsRoomInfo = true }
            )
            LiveRoomPlainDanmakuTimeline(
                renderState: state.chatTimelineState,
                isDanmakuEnabled: viewModel.isDanmakuEnabled,
                bottomSafeAreaInset: 0,
                usesDarkForeground: false,
                onEnableDanmaku: { viewModel.setDanmakuEnabled(true) }
            )
            .padding(.bottom, state.bottomSafeAreaInset)
        }
        .background(LiveRoomTheme.background)
        .ignoresSafeArea()
        .sheet(isPresented: $showsRoomInfo) {
            LiveRoomInfoSheet(viewModel: viewModel)
                .softTopScrollEdgeContainer()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var chatHeader: some View {
        HStack(spacing: 8) {
            Text("聊天")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button {
                showsRoomInfo = true
            } label: {
                Label("简介", systemImage: "info.circle")
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("ui.live.roomInfo")
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct LiveRoomBelowPlayerAnchorStrip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var viewModel: LiveRoomViewModel
    let onOpenAnchorProfile: (VideoOwner) -> Void
    let onOpenRoomInfo: () -> Void

    private var onlineCount: String? {
        viewModel.isLive && viewModel.onlineActionText != "-" ? viewModel.onlineText : nil
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                onOpenAnchorProfile(viewModel.anchorOwner)
            } label: {
                HStack(spacing: 9) {
                    PlaybackDetailOwnerAvatarImage(
                        urlString: viewModel.anchorFace,
                        side: 34,
                        pixelSize: 96,
                        showsShadow: false,
                        showsBorder: false
                    )
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(viewModel.anchorName)
                                .appTypography(.commentAuthor, fallback: .subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let onlineCount, !dynamicTypeSize.isAccessibilitySize {
                                Text(onlineCount)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        if !viewModel.title.isEmpty {
                            Text(viewModel.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            if viewModel.anchorUIDForFollow != nil {
                Button {
                    Task { await viewModel.toggleFollowAnchor() }
                } label: {
                    Text(viewModel.isFollowingAnchor ? "已关注" : "+ 关注")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(viewModel.isFollowingAnchor ? Color.secondary : Color.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .background(
                            viewModel.isFollowingAnchor
                                ? Color(.tertiarySystemFill)
                                : Color.accentColor,
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isMutatingAnchorFollow)
            }

            Button(action: onOpenRoomInfo) {
                Label("简介", systemImage: "info.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 30)
                    .background(Color(.tertiarySystemFill), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("ui.live.roomInfo")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground))
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct LiveRoomAnchorBar: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject var viewModel: LiveRoomViewModel
    let onOpenAnchorProfile: (VideoOwner) -> Void

    private var onlineCount: String? {
        viewModel.isLive && viewModel.onlineActionText != "-" ? viewModel.onlineText : nil
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                onOpenAnchorProfile(viewModel.anchorOwner)
            } label: {
                HStack(spacing: 9) {
                    PlaybackDetailOwnerAvatarImage(
                        urlString: viewModel.anchorFace,
                        side: 34,
                        pixelSize: 96,
                        showsShadow: false,
                        showsBorder: true
                    )
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(viewModel.anchorName)
                                .appTypography(.commentAuthor, fallback: .subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if let onlineCount, !dynamicTypeSize.isAccessibilitySize {
                                Text(onlineCount)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.70))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        Text(viewModel.title)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(viewModel.anchorUIDForFollow == nil)
            .accessibilityLabel("主播 \(viewModel.anchorName)，\(viewModel.title)")
            .accessibilityValue(onlineCount ?? "")
            .accessibilityHint("进入个人空间")
            .accessibilityIdentifier("ui.live.anchorProfile")

            DetailToolbarFollowButton(
                isFollowing: viewModel.isFollowingAnchor,
                isLoading: viewModel.isMutatingAnchorFollow,
                canFollow: viewModel.anchorUIDForFollow != nil
            ) {
                Task { await viewModel.toggleFollowAnchor() }
            }
        }
        .padding(.horizontal, 16)
        .environment(\.colorScheme, .dark)
    }
}

private struct LiveRoomInfoSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: LiveRoomViewModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(viewModel.title)
                        .appTypography(.liveRoomTitle, fallback: .headline)
                        .accessibilityAddTraits(.isHeader)
                        .commentCopyContextMenu(text: viewModel.title, title: "复制标题")

                    if let description = viewModel.descriptionText {
                        Text(description)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider()
                    detailRow("房间号", value: String(viewModel.roomID))
                    if viewModel.isLive, viewModel.onlineActionText != "-" {
                        detailRow("在线", value: viewModel.onlineActionText)
                    }
                    if let area = viewModel.areaText {
                        detailRow("分区", value: area)
                    }
                    if let liveTime = viewModel.liveTimeText {
                        detailRow("开播时间", value: liveTime)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .navigationTitle("直播简介")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                VideoDetailDoneToolbar(finish: { dismiss() })
            }
        }
    }

    private func detailRow(_ title: String, value: String) -> some View {
        LabeledContent(title) {
            Text(value)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

private enum LiveRoomPortraitMoreDestination: Hashable {
    case danmaku
}

struct LiveRoomPortraitPlaybackSettings: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: LiveRoomViewModel
    @State private var destination: LiveRoomPortraitMoreDestination?
    @State private var showsDiagnostics = false
    @State private var toastMessage: String?

    private var libraryStore: LibraryStore {
        viewModel.libraryStore
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LiveRoomQuickActionsGrid(
                        viewModel: viewModel,
                        libraryStore: libraryStore,
                        style: .sheet,
                        onDismiss: { dismiss() },
                        onShowToast: { message in
                            withAnimation(.easeInOut(duration: 0.2)) {
                                toastMessage = message
                            }
                        }
                    )
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                if !viewModel.qualityMenuItems.isEmpty || !viewModel.streamMenuItems.isEmpty {
                    Section {
                        LiveRoomInlineSelectorsCard(viewModel: viewModel, style: .sheet)
                            .listRowInsets(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
                    }
                }

                Section {
                    NavigationLink(value: LiveRoomPortraitMoreDestination.danmaku) {
                        HStack {
                            Label("弹幕设置", systemImage: "text.bubble")
                                .tint(.primary)
                            Spacer()
                            Text(danmakuSummary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Button {
                        showsDiagnostics = true
                    } label: {
                        HStack {
                            Label("直播播放诊断", systemImage: "waveform.path.ecg.rectangle")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(12)
            .navigationTitle("播放设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .accessibilityLabel("关闭")
                }
            }
            .navigationDestination(for: LiveRoomPortraitMoreDestination.self) { target in
                destinationView(for: target)
            }
            .navigationDestination(item: $destination) { target in
                destinationView(for: target)
            }
        }
        .nativeTopNavigationChrome()
        .overlay(alignment: .top) {
            if let toastMessage {
                PlaybackSettingsToastBanner(message: toastMessage)
                    .padding(.top, 56)
            }
        }
        .task(id: toastMessage) {
            guard toastMessage != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                toastMessage = nil
            }
        }
        .sheet(isPresented: $showsDiagnostics) {
            LivePlaybackDiagnosticsSheet(viewModel: viewModel)
                .softTopScrollEdgeContainer()
        }
    }

    @ViewBuilder
    private func destinationView(for target: LiveRoomPortraitMoreDestination) -> some View {
        switch target {
        case .danmaku:
            ScrollView {
                DanmakuSettingsUnifiedContent(
                    isDanmakuEnabled: viewModel.isDanmakuEnabled,
                    settings: viewModel.danmakuSettings,
                    hidesDanmakuInPortrait: Binding(
                        get: { viewModel.danmakuSettings.hidesInPortrait },
                        set: viewModel.setDanmakuHidesInPortrait
                    ),
                    style: .sheet,
                    toggleDanmaku: viewModel.toggleDanmaku,
                    updateSettings: viewModel.updateDanmakuSettings
                )
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle("弹幕设置")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var danmakuSummary: String {
        viewModel.isDanmakuEnabled
            ? "\(viewModel.danmakuSettings.danmakuKit.displayArea.title) 区域"
            : "已关闭"
    }
}

private struct LiveRoomQuickActionsGrid: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    @ObservedObject var libraryStore: LibraryStore
    let style: PlaybackSettingsSurfaceStyle
    let onDismiss: () -> Void
    let onShowToast: (String) -> Void

    @State private var isCapturingScreenshot = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            quickTile(
                title: viewModel.isDanmakuEnabled ? "弹幕已开" : "弹幕已关",
                systemImage: viewModel.isDanmakuEnabled ? "text.bubble.fill" : "text.bubble",
                isActive: viewModel.isDanmakuEnabled
            ) {
                viewModel.toggleDanmaku()
            }

            quickTile(
                title: isCapturingScreenshot ? "保存中" : "截图",
                systemImage: "camera",
                isActive: false,
                isDisabled: isCapturingScreenshot
            ) {
                guard !isCapturingScreenshot else { return }
                isCapturingScreenshot = true
                Task { @MainActor in
                    defer { isCapturingScreenshot = false }
                    let result = await PlaybackScreenshotSaver.captureAndSave(from: viewModel.playerViewModel)
                    if result == .saved {
                        Haptics.success()
                    }
                    onShowToast(result.toastMessage)
                }
            }

            quickTile(
                title: "刷新最新",
                systemImage: "arrow.clockwise",
                isActive: false
            ) {
                viewModel.refreshLiveToLatest()
            }

            quickTile(
                title: "立即小窗",
                systemImage: "rectangle.inset.bottomright.filled",
                isActive: false,
                isDisabled: viewModel.playerViewModel == nil || viewModel.isLiveListenModeEnabled
            ) {
                guard !viewModel.isLiveListenModeEnabled else { return }
                onDismiss()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    viewModel.requestInAppMiniPlayer()
                }
            }

            quickTile(
                title: "应用外画中画",
                systemImage: libraryStore.pictureInPictureEnabled ? "pip.fill" : "pip",
                isActive: libraryStore.pictureInPictureEnabled
            ) {
                libraryStore.setPictureInPictureEnabled(!libraryStore.pictureInPictureEnabled)
            }

            quickTile(
                title: "应用内小窗",
                systemImage: libraryStore.autoPictureInPictureOnExitEnabled ? "rectangle.inset.bottomright.filled" : "rectangle.on.rectangle",
                isActive: libraryStore.autoPictureInPictureOnExitEnabled
            ) {
                libraryStore.setAutoPictureInPictureOnExitEnabled(!libraryStore.autoPictureInPictureOnExitEnabled)
            }

            quickTile(
                title: "后台播放",
                systemImage: viewModel.isBackgroundPlaybackEnabled ? "speaker.wave.2.fill" : "speaker.wave.2",
                isActive: viewModel.isBackgroundPlaybackEnabled
            ) {
                viewModel.setBackgroundPlaybackEnabled(!viewModel.isBackgroundPlaybackEnabled)
            }

            quickTile(
                title: viewModel.isSwitchingLiveListenMode
                    ? "切换中"
                    : (viewModel.isLiveListenModeEnabled ? "听直播中" : "听直播"),
                systemImage: "headphones",
                isActive: viewModel.isLiveListenModeEnabled,
                isDisabled: viewModel.isSwitchingLiveListenMode
            ) {
                viewModel.toggleLiveListenMode()
            }
        }
    }

    private func quickTile(
        title: String,
        systemImage: String,
        isActive: Bool,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: .medium))
                    .frame(height: 18)

                Text(title)
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .foregroundStyle(isActive ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(isActive ? style.activeTileBackground : style.tileBackground, in: shape)
            .overlay {
                shape.strokeBorder(isActive ? style.activeTileBorder : style.cardBorder, lineWidth: 0.7)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }
}

private struct LiveRoomInlineSelectorsCard: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    let style: PlaybackSettingsSurfaceStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !viewModel.qualityMenuItems.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("画质")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let title = viewModel.currentQualityTitle {
                            Text(title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    PlaybackSettingsWrappingFlowLayout(spacing: 7, rowSpacing: 7) {
                        ForEach(viewModel.qualityMenuItems) { item in
                            selectorChip(title: item.title, isSelected: item.isSelected) {
                                viewModel.selectQuality(qn: item.qn)
                            }
                        }
                    }
                }
            }

            if !viewModel.qualityMenuItems.isEmpty && !viewModel.streamMenuItems.isEmpty {
                Rectangle()
                    .fill(style.dividerColor)
                    .frame(height: 0.5)
            }

            if !viewModel.streamMenuItems.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("线路")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let title = viewModel.currentStreamTitle {
                            Text(title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }

                    PlaybackSettingsWrappingFlowLayout(spacing: 7, rowSpacing: 7) {
                        ForEach(viewModel.streamMenuItems) { item in
                            selectorChip(title: item.title, isSelected: item.isSelected) {
                                viewModel.selectStreamCandidate(id: item.id)
                            }
                        }
                    }
                }
            }
        }
    }

    private func selectorChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(isSelected ? style.activePillBackground : style.pillBackground, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct LiveRoomPictureInPictureAndBackgroundPage: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    @ObservedObject var libraryStore: LibraryStore
    let closeSheet: () -> Void

    var body: some View {
        Form {
            Section("快捷操作") {
                Button {
                    viewModel.toggleLiveListenMode()
                } label: {
                    Label(
                        viewModel.isSwitchingLiveListenMode
                            ? "切换中..."
                            : (viewModel.isLiveListenModeEnabled ? "退出听直播模式" : "开启听直播模式"),
                        systemImage: "headphones"
                    )
                }
                .disabled(viewModel.isSwitchingLiveListenMode)

                if viewModel.playerViewModel != nil, !viewModel.isLiveListenModeEnabled {
                    Button {
                        closeSheet()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(180))
                            viewModel.requestInAppMiniPlayer()
                        }
                    } label: {
                        Label("应用内小窗（缩成小窗并返回）", systemImage: "rectangle.inset.bottomright.filled")
                    }
                }
            }

            Section("自动行为") {
                Toggle(
                    "应用外画中画",
                    isOn: Binding(
                        get: { libraryStore.pictureInPictureEnabled },
                        set: { libraryStore.setPictureInPictureEnabled($0) }
                    )
                )
                Toggle(
                    "退出时自动小窗",
                    isOn: Binding(
                        get: { libraryStore.autoPictureInPictureOnExitEnabled },
                        set: { libraryStore.setAutoPictureInPictureOnExitEnabled($0) }
                    )
                )
                Toggle(
                    "后台播放",
                    isOn: Binding(
                        get: { viewModel.isBackgroundPlaybackEnabled },
                        set: { viewModel.setBackgroundPlaybackEnabled($0) }
                    )
                )
            }
        }
        .formStyle(.grouped)
        .navigationTitle("画中画&后台播放")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LiveRoomLandscapeSettingsDrawerOverlay: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    let drawerWidth: CGFloat
    let close: () -> Void
    @State private var showsDanmakuStyle = false
    @State private var showsDiagnostics = false
    @State private var toastMessage: String?

    var body: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture(perform: close)

            VStack(spacing: 0) {
                HStack {
                    Text("直播设置")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 8)

                ScrollView {
                    LiveRoomPlaybackSettingsPanel(
                        style: .landscapeGlass,
                        viewModel: viewModel,
                        onDismiss: close,
                        onOpenDanmakuStyle: { showsDanmakuStyle = true },
                        onOpenDiagnostics: { showsDiagnostics = true },
                        onShowToast: { message in
                            withAnimation(.easeInOut(duration: 0.2)) {
                                toastMessage = message
                            }
                        }
                    )
                    .padding(.horizontal, 14)
                    .padding(.bottom, 16)
                }
            }
            .overlay(alignment: .top) {
                if let toastMessage {
                    PlaybackSettingsToastBanner(message: toastMessage)
                        .padding(.top, 52)
                }
            }
            .task(id: toastMessage) {
                guard toastMessage != nil else { return }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    toastMessage = nil
                }
            }
            .frame(width: drawerWidth)
            .frame(maxHeight: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
            }
            .padding(.vertical, 12)
            .padding(.trailing, 12)
            .environment(\.colorScheme, .dark)
        }
        .sheet(isPresented: $showsDanmakuStyle) {
            LiveDanmakuSettingsSheet(viewModel: viewModel)
                .softTopScrollEdgeContainer()
        }
        .sheet(isPresented: $showsDiagnostics) {
            LivePlaybackDiagnosticsSheet(viewModel: viewModel)
                .softTopScrollEdgeContainer()
        }
    }
}

struct LiveRoomPlaybackSettingsPanel: View {
    let style: PlaybackSettingsSurfaceStyle
    @ObservedObject var viewModel: LiveRoomViewModel
    let onDismiss: () -> Void
    let onOpenDanmakuStyle: () -> Void
    let onOpenDiagnostics: () -> Void
    var onShowToast: (String) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LiveRoomQuickActionsGrid(
                viewModel: viewModel,
                libraryStore: viewModel.libraryStore,
                style: style,
                onDismiss: onDismiss,
                onShowToast: onShowToast
            )

            if !viewModel.qualityMenuItems.isEmpty {
                pillCard(title: "画质") {
                    PlaybackSettingsWrappingFlowLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(viewModel.qualityMenuItems) { item in
                            optionPill(title: item.title, isSelected: item.isSelected) {
                                viewModel.selectQuality(qn: item.qn)
                            }
                        }
                    }
                }
            }

            if !viewModel.streamMenuItems.isEmpty {
                pillCard(title: "线路") {
                    PlaybackSettingsWrappingFlowLayout(spacing: 8, rowSpacing: 8) {
                        ForEach(viewModel.streamMenuItems) { item in
                            optionPill(title: item.title, isSelected: item.isSelected) {
                                viewModel.selectStreamCandidate(id: item.id)
                            }
                        }
                    }
                }
            }

            VStack(spacing: 0) {
                if viewModel.playerViewModel != nil, !viewModel.isLiveListenModeEnabled {
                    actionRow(
                        title: "应用内小窗",
                        systemImage: "rectangle.inset.bottomright.filled",
                        value: "缩成小窗并返回"
                    ) {
                        onDismiss()
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(180))
                            viewModel.requestInAppMiniPlayer()
                        }
                    }
                    Divider().overlay(style.dividerColor)
                }

                Toggle(isOn: Binding(
                    get: { viewModel.danmakuSettings.hidesInPortrait },
                    set: viewModel.setDanmakuHidesInPortrait
                )) {
                    Label("竖屏隐藏画面弹幕", systemImage: "eye.slash")
                        .font(.subheadline)
                }
                .disabled(!viewModel.isDanmakuEnabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().overlay(style.dividerColor)

                actionRow(
                    title: "弹幕显示设置",
                    systemImage: "slider.horizontal.3",
                    value: viewModel.isDanmakuEnabled ? viewModel.danmakuSettings.danmakuKit.displayArea.title : "已关闭"
                ) {
                    onOpenDanmakuStyle()
                }

                Divider().overlay(style.dividerColor)

                actionRow(
                    title: "直播播放诊断",
                    systemImage: "waveform.path.ecg.rectangle",
                    value: nil
                ) {
                    onOpenDiagnostics()
                }
            }
            .background(style.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(style.cardBorder, lineWidth: 0.5)
            }
        }
    }

    private func quickTile(
        title: String,
        systemImage: String,
        isActive: Bool,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? Color.accentColor : .primary)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(isActive ? style.activeTileBackground : style.tileBackground, in: shape)
            .overlay {
                shape.strokeBorder(isActive ? style.activeTileBorder : style.cardBorder, lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.45 : 1)
    }

    private func pillCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(style.cardBorder, lineWidth: 0.5)
        }
    }

    private func optionPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? Color.accentColor : .primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isSelected ? style.activePillBackground : style.pillBackground, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func actionRow(
        title: String,
        systemImage: String,
        value: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Label(title, systemImage: systemImage)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let value, !value.isEmpty {
                    Text(value)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct LiveDanmakuShellDiagnosticsOverlay: View {
    @ObservedObject var store: LiveDanmakuDiagnosticsStore

    var body: some View {
        LiveDanmakuDiagnosticsHUD(snapshot: store.snapshot, isExpanded: false)
            .allowsHitTesting(false)
    }
}

private struct LiveRoomPortraitHeader: View {
    @ObservedObject var viewModel: LiveRoomViewModel
    let onNavigateBack: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onNavigateBack) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 21, weight: .semibold))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .contentShape(Circle())
            .biliRegularGlassEffect(interactive: true, in: Circle())
            .accessibilityLabel("返回")

            PlaybackDetailOwnerAvatar(
                owner: viewModel.anchorOwner,
                fallbackURLString: viewModel.anchorFace,
                side: 42,
                pixelSize: 128
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(viewModel.anchorName)
                    .appTypography(
                        .commentAuthor,
                        fallback: .subheadline.weight(.semibold)
                    )
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(liveStatusText)
                    .appTypography(.metadata, fallback: .caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            followButton
        }
        .padding(.horizontal, 10)
        .background(LiveRoomTheme.background)
    }

    private var liveStatusText: String {
        if viewModel.isLive {
            return "\(viewModel.onlineText)  正在直播"
        }
        return viewModel.onlineText
    }

    private var followButton: some View {
        DetailToolbarFollowButton(
            isFollowing: viewModel.isFollowingAnchor,
            isLoading: viewModel.isMutatingAnchorFollow,
            canFollow: viewModel.anchorUIDForFollow != nil
        ) {
            Task {
                await viewModel.toggleFollowAnchor()
            }
        }
    }
}

private struct LiveRoomDanmakuTimeline: View {
    @ObservedObject var renderState: LiveRoomChatTimelineState
    let isDanmakuEnabled: Bool
    let bottomSafeAreaInset: CGFloat
    let onEnableDanmaku: () -> Void
    @State private var followsLatest = true

    private var visibleItems: ArraySlice<DanmakuItem> {
        renderState.snapshot.items.suffix(120)
    }

    var body: some View {
        let snapshot = renderState.snapshot
        ZStack(alignment: .bottomTrailing) {
            if !isDanmakuEnabled || !snapshot.isEnabled {
                Button(action: onEnableDanmaku) {
                    Label("开启弹幕", systemImage: "text.bubble")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("开启直播弹幕")
            } else if visibleItems.isEmpty {
                LiveRoomDanmakuEmptyState(
                    phase: snapshot.connectionPhase,
                    error: snapshot.connectionError,
                    isLoadingHistory: snapshot.isLoadingHistory,
                    historyError: snapshot.historyError
                )
            } else {
                timeline
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LiveRoomTheme.background)
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(visibleItems) { item in
                        LiveRoomDanmakuBubble(
                            item: item
                        )
                            .id(item.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(
                    .bottom,
                    bottomSafeAreaInset + LiveRoomChatLayoutMetrics.chatOverlaySpacing
                )
            }
            .scrollIndicators(.hidden)
            .simultaneousGesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { _ in
                        followsLatest = false
                    }
            )
            .onAppear {
                scrollToLatest(using: proxy)
            }
            .onChange(of: renderState.snapshot.itemsRevision) { _, _ in
                guard followsLatest else { return }
                scrollToLatest(using: proxy)
            }
            .overlay(alignment: .bottomTrailing) {
                if !followsLatest {
                    Button {
                        followsLatest = true
                        scrollToLatest(using: proxy)
                    } label: {
                        Image(systemName: "arrow.down.to.line.compact")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .contentShape(Circle())
                    .biliRegularGlassEffect(interactive: true, in: Circle())
                    .padding(.trailing, 16)
                    .padding(
                        .bottom,
                        bottomSafeAreaInset + 4
                    )
                    .accessibilityLabel("回到最新弹幕")
                }
            }
        }
    }

    private func scrollToLatest(using proxy: ScrollViewProxy) {
        guard let latestID = visibleItems.last?.id else { return }
        DispatchQueue.main.async {
            proxy.scrollTo(latestID, anchor: .bottom)
        }
    }
}

private struct LiveRoomDanmakuEmptyState: View {
    let phase: LiveDanmakuDiagnosticPhase
    let error: String?
    let isLoadingHistory: Bool
    let historyError: String?

    var body: some View {
        Group {
            if showsLoadingIndicator {
                ProgressView(title)
            } else {
                ContentUnavailableView {
                    Label(title, systemImage: systemImage)
                } description: {
                    if let subtitle {
                        Text(subtitle)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var showsLoadingIndicator: Bool {
        if isLoadingHistory {
            return true
        }
        switch phase {
        case .idle, .fetchingConfig, .connecting, .authenticating:
            return true
        case .waitingForPackets, .receiving, .rendering, .reconnecting, .stopped, .failed:
            return false
        }
    }

    private var systemImage: String {
        switch phase {
        case .reconnecting:
            return "arrow.clockwise"
        case .failed:
            return "exclamationmark.triangle"
        case .stopped:
            return "pause.circle"
        case .waitingForPackets, .receiving, .rendering:
            return "text.bubble"
        case .idle, .fetchingConfig, .connecting, .authenticating:
            return "text.bubble"
        }
    }

    private var title: String {
        if isLoadingHistory {
            return "正在加载最近弹幕"
        }
        if historyError != nil {
            return "最近弹幕暂时无法加载"
        }
        switch phase {
        case .waitingForPackets, .receiving, .rendering:
            return "暂时没有新弹幕"
        case .reconnecting:
            return "弹幕正在重新连接"
        case .failed:
            return "弹幕暂时不可用"
        case .stopped:
            return "弹幕已暂停"
        case .idle, .fetchingConfig, .connecting, .authenticating:
            return "正在连接直播弹幕"
        }
    }

    private var subtitle: String? {
        if historyError != nil {
            return "实时弹幕仍会继续接收"
        }
        switch phase {
        case .reconnecting:
            return error?.nilIfEmpty ?? "网络恢复后会继续显示"
        case .failed:
            return error?.nilIfEmpty ?? "请稍后再试"
        default:
            return nil
        }
    }

    private var accessibilityLabel: String {
        [title, subtitle]
            .compactMap { $0 }
            .joined(separator: "，")
    }

}

private struct LiveRoomDanmakuBubble: View {
    let item: DanmakuItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let senderName {
                Text(senderName)
                    .appTypography(.liveChatName, fallback: .caption.weight(.semibold))
                    .foregroundStyle(senderColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.leading, 4)
            }

            messageContent
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(bubbleBackground, in: IncomingMessageBubbleShape())
                .frame(maxWidth: 320, alignment: .leading)
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityLabel)
    }

    private var senderName: String? {
        guard let name = item.senderName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty
        else { return nil }
        return name
    }

    private var bubbleBackground: Color {
        return item.mode == 5 ? LiveRoomTheme.highlightedChatBubble : LiveRoomTheme.chatBubble
    }

    @ViewBuilder
    private var messageContent: some View {
        if item.inlineEmotes.isEmpty {
            Text(item.text)
                .appTypography(.liveChatBody, fallback: .body)
                .foregroundStyle(messageColor)
        } else {
            BiliEmoteText(
                content: nil,
                plainText: item.text,
                inlineEmotes: item.inlineEmotes,
                font: .body,
                textColor: messageColor,
                emoteSize: 26,
                showsLinkButtons: false,
                fillsAvailableWidth: false,
                typographyRole: .liveChatBody
            )
        }
    }

    private var senderColor: Color {
        return item.mode == 5 ? LiveRoomTheme.highlightedChatSender : LiveRoomTheme.chatSender
    }

    private var messageColor: Color {
        .primary
    }

    private var accessibilityLabel: String {
        if let senderName {
            return "直播弹幕，\(senderName)：\(item.text)"
        }
        return "直播弹幕：\(item.text)"
    }
}

/// 左侧收到消息的非对称圆角，接近系统信息的气泡比例，并避免长弹幕占满整行。
private struct IncomingMessageBubbleShape: Shape {
    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(
            topLeadingRadius: 18,
            bottomLeadingRadius: 5,
            bottomTrailingRadius: 18,
            topTrailingRadius: 18,
            style: .continuous
        )
        .path(in: rect)
    }

}
