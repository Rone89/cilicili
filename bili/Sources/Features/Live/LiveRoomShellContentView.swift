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
            .sheet(isPresented: $viewModel.isShowingPortraitPlaybackSettings) {
                LiveRoomPortraitPlaybackSettings(viewModel: viewModel)
                    .softTopScrollEdgeContainer()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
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

            LiveRoomAnchorBar(viewModel: viewModel, onOpenAnchorProfile: onOpenAnchorProfile)
                .frame(height: state.roomHeaderHeight)
                .background(.black)

            // The UIKit surface covers this placeholder.
            Color.clear
                .frame(height: state.playerHeight)
                .accessibilityHidden(true)

            chatHeader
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

private struct LiveRoomPortraitPlaybackSettings: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: LiveRoomViewModel
    @State private var showsDanmakuStyle = false
    @State private var showsDiagnostics = false

    var body: some View {
        NavigationStack {
            Form {
                Section("播放") {
                    if !viewModel.qualityMenuItems.isEmpty {
                        Menu {
                            ForEach(viewModel.qualityMenuItems) { item in
                                Button {
                                    viewModel.selectQuality(qn: item.qn)
                                } label: {
                                    if item.isSelected {
                                        Label(item.title, systemImage: "checkmark")
                                    } else {
                                        Text(item.title)
                                    }
                                }
                            }
                        } label: {
                            LabeledContent("画质", value: viewModel.currentQualityTitle ?? "自动")
                        }
                    }

                    if !viewModel.streamMenuItems.isEmpty {
                        Menu {
                            ForEach(viewModel.streamMenuItems) { item in
                                Button {
                                    viewModel.selectStreamCandidate(id: item.id)
                                } label: {
                                    if item.isSelected {
                                        Label(item.title, systemImage: "checkmark")
                                    } else {
                                        Text(item.title)
                                    }
                                }
                            }
                        } label: {
                            LabeledContent("线路", value: viewModel.currentStreamTitle ?? "自动")
                        }
                    }

                    if let message = viewModel.streamFallbackMessage {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else if viewModel.streamMenuItems.isEmpty, viewModel.qualityMenuItems.isEmpty {
                        Text("等待直播线路")
                            .foregroundStyle(.secondary)
                    }

                    if let playerViewModel = viewModel.playerViewModel {
                        Toggle(
                            "后台播放",
                            isOn: Binding(
                                get: { viewModel.isBackgroundPlaybackEnabled },
                                set: { viewModel.setBackgroundPlaybackEnabled($0) }
                            )
                        )

                        Button {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(180))
                                viewModel.requestInAppMiniPlayer()
                            }
                        } label: {
                            Label("应用内小窗", systemImage: "rectangle.inset.bottomright.filled")
                        }

                        Button {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(180))
                                playerViewModel.togglePictureInPicture()
                            }
                        } label: {
                            Label("画中画", systemImage: "pip.enter")
                        }
                    }
                }

                Section("弹幕") {
                    Toggle(
                        "弹幕总开关",
                        isOn: Binding(get: { viewModel.isDanmakuEnabled }, set: viewModel.setDanmakuEnabled)
                    )
                    Toggle(
                        "竖屏隐藏画面弹幕",
                        isOn: Binding(
                            get: { viewModel.danmakuSettings.hidesInPortrait },
                            set: viewModel.setDanmakuHidesInPortrait
                        )
                    )
                    .disabled(!viewModel.isDanmakuEnabled)

                    Button("弹幕样式", systemImage: "slider.horizontal.3") {
                        showsDanmakuStyle = true
                    }
                }

                Section {
                    Button("播放诊断", systemImage: "waveform.path.ecg.rectangle") {
                        showsDiagnostics = true
                    }
                }
            }
            .navigationTitle("播放设置")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                VideoDetailDoneToolbar(finish: { dismiss() })
            }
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
