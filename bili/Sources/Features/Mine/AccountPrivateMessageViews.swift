import ImageIO
import PhotosUI
import SwiftUI
import UIKit

nonisolated enum NativePrivateMessageTimeline {
    struct Entry: Identifiable {
        let message: AccountPrivateMessage
        let showsTimestamp, startsSenderGroup: Bool
        var id: Int { message.id }
    }
    static func entries(_ messages: [AccountPrivateMessage], calendar: Calendar = .current) -> [Entry] {
        messages.enumerated().map { index, message in
            let previous = index > 0 ? messages[index - 1] : nil
            let showsTimestamp: Bool =
                if let timestamp = message.timestamp {
                    if let previousTimestamp = previous?.timestamp {
                        !calendar.isDate(timestamp, inSameDayAs: previousTimestamp)
                            || timestamp.timeIntervalSince(previousTimestamp) >= 300
                    } else {
                        true
                    }
                } else { false }
            return Entry(
                message: message, showsTimestamp: showsTimestamp,
                startsSenderGroup: previous?.senderID != message.senderID || showsTimestamp)
        }
    }
}

nonisolated enum PrivateMessageSessionPresentationPolicy {
    static let leadingSwipeAllowsFullSwipe = false
    static let trailingSwipeAllowsFullSwipe = false
    static let minimumInteractiveHeight: CGFloat = 44
    static let usesMutedGrayUnreadBadge = true
    static let mutedUnreadBadgeLightHex = "#636366"
    static let mutedUnreadBadgeDarkHex = "#5A5A5E"

    static func unreadBadgeBackgroundUIColor(isMuted: Bool) -> UIColor {
        if isMuted && usesMutedGrayUnreadBadge {
            return UIColor { traits in
                if traits.accessibilityContrast == .high {
                    return AppThemeTintColor.staticUIColor(hex: "#48484A")
                }
                return traits.userInterfaceStyle == .dark
                    ? AppThemeTintColor.staticUIColor(hex: mutedUnreadBadgeDarkHex)
                    : AppThemeTintColor.staticUIColor(hex: mutedUnreadBadgeLightHex)
            }
        }
        return AccountMessagePresentationPolicy.unreadBadgeBackgroundUIColor()
    }

    static func accessibilitySummary(
        actorName: String,
        preview: String,
        displayTime: String?,
        isPinned: Bool,
        isMuted: Bool,
        unreadCount: Int
    ) -> String {
        var parts = [actorName]
        if isPinned { parts.append("已置顶") }
        if isMuted { parts.append("已免打扰") }
        if unreadCount > 0 {
            parts.append("\(unreadCount) 条未读私信")
        }
        let trimmedPreview = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPreview.isEmpty {
            parts.append(trimmedPreview)
        }
        if let displayTime, !displayTime.isEmpty {
            parts.append(displayTime)
        }
        return parts.joined(separator: "，")
    }
}

nonisolated enum PrivateMessageEmoteGridPolicy {
    static func columnCount(isAccessibilitySize: Bool) -> Int {
        isAccessibilitySize ? 3 : 5
    }
}

nonisolated enum PrivateMessageReportPolicy {
    static func canSubmit(
        selectedReasonRawValue: Int?,
        otherReasonRawValue: Int,
        customReason: String,
        isSubmitting: Bool
    ) -> Bool {
        guard !isSubmitting, let selectedReasonRawValue else { return false }
        return selectedReasonRawValue != otherReasonRawValue
            || !customReason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func resolvedDescription(
        selectedReasonTitle: String,
        isOtherReason: Bool,
        customReason: String
    ) -> String {
        isOtherReason ? customReason.trimmingCharacters(in: .whitespacesAndNewlines) : selectedReasonTitle
    }
}

nonisolated enum PrivateMessageBubbleAccessibilityPolicy {
    static func summary(isOutgoing: Bool, isWithdrawn: Bool, text: String, hasImage: Bool) -> String {
        if isWithdrawn {
            return isOutgoing ? "你撤回了一条消息" : "对方撤回了一条消息"
        }
        let sender = isOutgoing ? "我发送" : "对方发送"
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if hasImage {
            if trimmed.isEmpty || trimmed == "[图片]" {
                return "\(sender)：图片消息"
            }
            return "\(sender)：图片消息，\(trimmed)"
        }
        return trimmed.isEmpty ? "\(sender)的消息" : "\(sender)：\(trimmed)"
    }
}

struct NativePrivateMessageHeader: View {
    let actor: AccountMessageActor
    var body: some View {
        HStack(spacing: 6) {
            AvatarRemoteImage(urlString: actor.avatarURLString, pixelSize: 128) {
                Image(systemName: "person.crop.circle.fill").resizable().scaledToFit().foregroundStyle(.secondary)
            }.frame(width: 44, height: 44).fixedSize().clipShape(Circle()).accessibilityHidden(true)
            Text(actor.name).font(.caption.weight(.semibold)).lineLimit(1)
        }.frame(maxWidth: 200, minHeight: 44, maxHeight: 44).accessibilityIdentifier("privateMessage.header")
            .accessibilityElement(children: .combine).accessibilityLabel("与\(actor.name)的私信")
    }
}

struct NativePrivateMessageComposer: View {
    @Binding var text: String
    let focus: FocusState<Bool>.Binding
    let isSending, isSendingImage, hasEmotes: Bool
    let showPhotos: () -> Void
    let showEmotes: () -> Void
    let send: () -> Void
    @Environment(\.appThemeTintColor) private var tint
    private var isBusy: Bool { isSending || isSendingImage }
    private var canSend: Bool { !isBusy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var baseControlHeight: CGFloat { focus.wrappedValue ? 44 : 48 }
    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                Menu {
                    Button("照片", systemImage: "photo", action: showPhotos)
                    Button("B站表情", systemImage: "face.smiling", action: showEmotes).disabled(!hasEmotes)
                } label: {
                    Group {
                        if isSendingImage {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "plus").font(.title3.weight(.medium))
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }.buttonStyle(.plain).frame(width: baseControlHeight, height: baseControlHeight).foregroundStyle(.primary)
                    .tint(.primary)
                    .biliGlassEffect(interactive: true, in: Circle()).disabled(isBusy).accessibilityLabel("添加附件")
                    .accessibilityIdentifier("privateMessage.attachments")
                HStack(alignment: .bottom, spacing: 2) {
                    TextField("私信", text: $text, axis: .vertical).lineLimit(1...5).appTypography(
                        .messageBody, fallback: .body
                    ).textFieldStyle(.plain).focused(focus).submitLabel(.return).padding(.leading, 14).padding(
                        .vertical, 11
                    ).frame(minHeight: baseControlHeight).disabled(isBusy).accessibilityLabel("私信内容")
                        .accessibilityIdentifier("privateMessage.composer")
                    Button(action: send) {
                        Group {
                            if isSending {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.up.circle.fill").font(.system(size: 30))
                            }
                        }.frame(width: 44, height: baseControlHeight)
                    }.buttonStyle(.plain).foregroundStyle(canSend ? Color.primary : Color.secondary.opacity(0.45)).disabled(
                        !canSend
                    ).keyboardShortcut(.return, modifiers: .command)
                        .accessibilityLabel("发送私信").accessibilityIdentifier("privateMessage.send")
                }.biliGlassEffect(interactive: true, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .accessibilityElement(
                    children: .contain
                ).accessibilityIdentifier("privateMessage.inputContainer")
            }
        }
    }
}

struct NativePrivateMessageComposerPresentation<Content: View>: View {
    let onDismiss: () -> Void
    @ViewBuilder let content: (FocusState<Bool>.Binding) -> Content
    @FocusState private var isFocused: Bool
    var body: some View {
        VStack(spacing: 0) {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: onDismiss).frame(
                maxWidth: .infinity, maxHeight: .infinity)
            content($isFocused).padding(.horizontal, 20).padding(.vertical, 12)
        }.task { isFocused = true }
    }
}

@MainActor enum PrivateMessageTextLayout {
    private static let sizingLabel: UILabel = {
        let label = UILabel()
        label.numberOfLines = 0
        return label
    }()
    private static let widthCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 400
        return cache
    }()
    private static func makeRenderInput(
        text: String, inlineEmotes: [String: BiliInlineEmote], font: UIFont
    ) -> BiliEmoteRenderInput {
        BiliEmoteRenderInput(
            content: nil, inlineEmotes: inlineEmotes, plainText: text, baseFont: font, textColor: .label,
            accentColor: .systemBlue, leadingName: nil, leadingNameColor: .label, leadingNameFont: nil,
            emoteSize: 21 * font.pointSize / AppTypography.Role.messageBody.pointSize, lineLimit: nil, lineSpacing: 0
        )
    }
    static func attributedText(text: String, inlineEmotes: [String: BiliInlineEmote], font: UIFont)
        -> NSAttributedString
    {
        BiliLinkedText.cachedRenderResult(for: makeRenderInput(text: text, inlineEmotes: inlineEmotes, font: font))
            .attributedString
    }
    static func width(text: String, inlineEmotes: [String: BiliInlineEmote], font: UIFont, maximumWidth: CGFloat)
        -> CGFloat
    {
        let input = makeRenderInput(text: text, inlineEmotes: inlineEmotes, font: font)
        let rendered = BiliLinkedText.cachedRenderResult(for: input)
        let maxWidthBucket = Int(ceil(maximumWidth))
        let cacheKey = "\(rendered.key)|\(maxWidthBucket)" as NSString
        if rendered.missingImageURLs.isEmpty, let cached = widthCache.object(forKey: cacheKey) {
            return CGFloat(cached.doubleValue)
        }
        sizingLabel.attributedText = rendered.attributedString
        let size = sizingLabel.sizeThatFits(CGSize(width: maximumWidth, height: .greatestFiniteMagnitude))
        let resolved = min(max(ceil(size.width), 12), maximumWidth)
        if rendered.missingImageURLs.isEmpty {
            widthCache.setObject(NSNumber(value: Double(resolved)), forKey: cacheKey)
        }
        return resolved
    }
    static func clearWidthCache() {
        widthCache.removeAllObjects()
    }
}

struct PrivateMessageScrollGesturePriority: UIViewRepresentable {
    #if DEBUG
        static var refreshPresentationSuspensions = 0
        static var refreshActionSubmissions = 0
    #endif
    func makeUIView(context: Context) -> ProbeView { ProbeView() }
    func updateUIView(_ uiView: ProbeView, context: Context) { uiView.prioritizeNavigationGestures() }
    static func dismantleUIView(_ uiView: ProbeView, coordinator: ()) { uiView.stopObservingNavigationGestures() }
    final class RefreshPresentationLease {
        private weak var control: UIRefreshControl?
        private var previousAlpha: CGFloat = 1
        func suspend(_ refreshControl: UIRefreshControl?) {
            guard let refreshControl else { return }
            if control !== refreshControl {
                restore()
                control = refreshControl
                previousAlpha = refreshControl.alpha
            }
            refreshControl.alpha = 0
        }
        func restore() {
            control?.alpha = previousAlpha
            control = nil
        }
    }
    final class ProbeView: UIView {
        private weak var configuredScrollView: UIScrollView?
        private weak var navigation: UINavigationController?
        private var observedGestures = [UIGestureRecognizer]()
        private let refreshPresentation = RefreshPresentationLease()
        private var isNavigatingBack = false
        private var awaitsTransitionCompletion = false
        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { stopObservingNavigationGestures() } else { prioritizeNavigationGestures() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            prioritizeNavigationGestures()
        }
        func prioritizeNavigationGestures() {
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let scrollView = ancestor as? UIScrollView else { return }
            var responder: UIResponder? = self
            while let current = responder {
                if let controller = current as? UIViewController, let navigation = controller.navigationController {
                    if configuredScrollView !== scrollView || self.navigation !== navigation {
                        stopObservingNavigationGestures()
                        configuredScrollView = scrollView
                        self.navigation = navigation
                    }
                    for gesture in [
                        navigation.interactivePopGestureRecognizer, navigation.interactiveContentPopGestureRecognizer,
                    ].compactMap({ $0 }) {
                        guard !observedGestures.contains(where: { $0 === gesture }) else { continue }
                        scrollView.panGestureRecognizer.require(toFail: gesture)
                        gesture.addTarget(self, action: #selector(backGestureChanged(_:)))
                        observedGestures.append(gesture)
                    }
                    if isNavigatingBack { refreshPresentation.suspend(scrollView.refreshControl) }
                    return
                }
                responder = current.next
            }
        }
        @objc private func backGestureChanged(_ gesture: UIGestureRecognizer) {
            switch gesture.state {
            case .began, .changed:
                #if DEBUG
                    if !isNavigatingBack, configuredScrollView?.refreshControl != nil,
                        ProcessInfo.processInfo.arguments.contains("--private-message-navigation-chain")
                    {
                        Self.recordRefreshSuspension()
                    }
                #endif
                isNavigatingBack = true
                refreshPresentation.suspend(configuredScrollView?.refreshControl)
                restoreAfterTransition()
            case .ended, .cancelled, .failed:
                guard isNavigatingBack else { return }
                guard !observedGestures.contains(where: { $0.state == .began || $0.state == .changed }) else { return }
                if !restoreAfterTransition() && !awaitsTransitionCompletion { finishNavigationTransition() }
            default: break
            }
        }
        #if DEBUG
            private static func recordRefreshSuspension() {
                PrivateMessageScrollGesturePriority.refreshPresentationSuspensions += 1
            }
        #endif
        @discardableResult private func restoreAfterTransition() -> Bool {
            if awaitsTransitionCompletion { return true }
            guard let transition = navigation?.transitionCoordinator else { return false }
            awaitsTransitionCompletion = transition.animate(alongsideTransition: nil) { [weak self] _ in
                self?.finishNavigationTransition()
            }
            return awaitsTransitionCompletion
        }
        private func finishNavigationTransition() {
            refreshPresentation.restore()
            isNavigatingBack = false
            awaitsTransitionCompletion = false
        }
        func stopObservingNavigationGestures() {
            for gesture in observedGestures { gesture.removeTarget(self, action: #selector(backGestureChanged(_:))) }
            observedGestures.removeAll()
            configuredScrollView = nil
            navigation = nil
            finishNavigationTransition()
        }
    }
}

struct AccountPrivateMessageSessionsView: View {
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @State private var sessions: [AccountPrivateMessageSession] = []
    @State private var state: LoadingState = .idle
    @State private var mutatingTalkerIDs = Set<Int>()
    @State private var pendingRemoval: AccountPrivateMessageSession?
    @State private var actionErrorMessage: String?
    @State private var searchText = ""
    @State private var isMarkingAllRead = false
    var body: some View {
        List {
            if case .failed(let message) = state, !sessions.isEmpty {
                Section {
                    HStack(spacing: 12) {
                        Label("刷新失败", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("重试") { Task { await load() } }.buttonStyle(.bordered).tint(appTintColor)
                            .controlSize(.small).frame(minHeight: 36)
                    }
                } footer: {
                    Text(message)
                }
            }
            Section {
                ForEach(filteredSessions) { session in
                    NavigationLink {
                        AccountPrivateMessageConversationView(
                            session: session, viewModel: viewModel, onMarkedRead: { markRead(session.talkerID) },
                            onConversationChanged: { Task { await load() } })
                    } label: {
                        AccountPrivateMessageSessionRow(
                            session: session, inlineEmotes: viewModel.inlineEmotes,
                            isMutating: mutatingTalkerIDs.contains(session.talkerID))
                    }.contextMenu {
                        Button {
                            Task { await togglePinned(session) }
                        } label: {
                            Label(
                                session.isPinned ? "取消置顶" : "置顶聊天", systemImage: session.isPinned ? "pin.slash" : "pin")
                        }
                        Button {
                            Task { await toggleMuted(session) }
                        } label: {
                            Label(
                                session.isMuted ? "关闭免打扰" : "开启免打扰",
                                systemImage: session.isMuted ? "bell" : "bell.slash")
                        }
                        Button(role: .destructive) {
                            pendingRemoval = session
                        } label: {
                            Label("删除会话", systemImage: "trash")
                        }
                    }.swipeActions(
                        edge: .leading,
                        allowsFullSwipe: PrivateMessageSessionPresentationPolicy.leadingSwipeAllowsFullSwipe
                    ) {
                        Button {
                            Task { await togglePinned(session) }
                        } label: {
                            Label(
                                session.isPinned ? "取消置顶" : "置顶",
                                systemImage: session.isPinned ? "pin.slash.fill" : "pin.fill")
                        }
                        .tint(.orange)
                        .disabled(mutatingTalkerIDs.contains(session.talkerID))
                        Button {
                            Task { await toggleMuted(session) }
                        } label: {
                            Label(
                                session.isMuted ? "恢复提醒" : "免打扰",
                                systemImage: session.isMuted ? "bell.fill" : "bell.slash.fill")
                        }
                        .tint(.indigo)
                        .disabled(mutatingTalkerIDs.contains(session.talkerID))
                    }.swipeActions(
                        edge: .trailing,
                        allowsFullSwipe: PrivateMessageSessionPresentationPolicy.trailingSwipeAllowsFullSwipe
                    ) {
                        Button {
                            pendingRemoval = session
                        } label: {
                            Label("删除会话", systemImage: "trash")
                        }
                        .tint(.red)
                        .disabled(mutatingTalkerIDs.contains(session.talkerID))
                    }.listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
            }
        }.listStyle(.insetGrouped).overlay { sessionListOverlay }.visibleInlineNavigationTitle("私信")
            .standardPageHorizontalContentMargins(maxContentWidth: AdaptiveLayoutPolicy.readableListMaxWidth)
            .nativeTopScrollEdgeEffect().searchable(text: $searchText, prompt: "搜索用户或最近消息").toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if isMarkingAllRead {
                        ProgressView().controlSize(.small)
                    } else {
                        Menu {
                            Button {
                                Task { await markAllRead() }
                            } label: {
                                Label("全部已读", systemImage: "checkmark.circle")
                            }.disabled(!sessions.contains(where: { $0.unreadCount > 0 }) || state.isLoading)
                            Button {
                                Task { await load() }
                            } label: {
                                Label("刷新", systemImage: "arrow.clockwise")
                            }.disabled(state.isLoading)
                        } label: {
                            Label("私信操作", systemImage: "ellipsis.circle")
                        }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("私信操作")
                    }
                }
            }.task { if state == .idle { await load() } }.refreshable { await load() }.confirmationDialog(
                "删除与该用户的会话？",
                isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                titleVisibility: .visible
            ) {
                if let pendingRemoval {
                    Button("删除会话", role: .destructive) {
                        self.pendingRemoval = nil
                        Task { await remove(pendingRemoval) }
                    }
                }
                Button("取消", role: .cancel) { pendingRemoval = nil }
            } message: {
                Text("只会删除会话记录，不会拉黑对方。之后收到或发送新私信时，会话会重新出现。")
            }.alert(
                "会话操作失败",
                isPresented: Binding(get: { actionErrorMessage != nil }, set: { if !$0 { actionErrorMessage = nil } })
            ) {
                Button("好") { actionErrorMessage = nil }
            } message: {
                Text(actionErrorMessage ?? "请稍后重试")
            }
    }
    @ViewBuilder private var sessionListOverlay: some View {
        if sessions.isEmpty {
            switch state {
            case .loading: ProgressView("正在加载私信")
            case .failed(let message):
                ContentUnavailableView {
                    Label("加载私信失败", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                } actions: {
                    Button("重试") { Task { await load() } }.buttonStyle(.borderedProminent).tint(appTintFillColor)
                }
            case .idle, .loaded: ContentUnavailableView("暂时没有私信", systemImage: "bubble.left.and.bubble.right")
            }
        } else if filteredSessions.isEmpty {
            ContentUnavailableView.search(text: searchText)
        }
    }
    private func load() async {
        guard !state.isLoading, !isMarkingAllRead else { return }
        state = .loading
        do {
            let result = try await viewModel.fetchPrivateMessageSessions()
            guard !Task.isCancelled else { return }
            sessions = result
            state = .loaded
        } catch is CancellationError { state = sessions.isEmpty ? .idle : .loaded } catch {
            state = .failed(error.localizedDescription)
        }
    }
    private func markRead(_ talkerID: Int) {
        if let index = sessions.firstIndex(where: { $0.talkerID == talkerID }) { sessions[index].unreadCount = 0 }
    }
    private func markAllRead() async {
        guard !isMarkingAllRead else { return }
        let unreadSessions = sessions.filter { $0.unreadCount > 0 }
        guard !unreadSessions.isEmpty else { return }
        isMarkingAllRead = true
        actionErrorMessage = nil
        let startedAt = Date()
        var succeededCount = 0
        var failureCount = 0
        var missingSequenceCount = 0
        var wasCancelled = false
        defer {
            isMarkingAllRead = false
            viewModel.diagnosticsStore.record(
                operation: "private_mark_all_read", startedAt: startedAt,
                outcome: wasCancelled
                    ? "cancelled" : failureCount == 0 && missingSequenceCount == 0 ? "success" : "failure",
                details: [
                    "requested": String(unreadSessions.count), "success": String(succeededCount),
                    "failure": String(failureCount + missingSequenceCount),
                ])
        }
        for session in unreadSessions {
            guard let sequence = session.lastMessageSequence, sequence > 0 else {
                missingSequenceCount += 1
                continue
            }
            do {
                try await viewModel.markPrivateMessageSessionRead(
                    talkerID: session.talkerID, ackSequence: sequence, unreadCount: session.unreadCount)
                markRead(session.talkerID)
                succeededCount += 1
            } catch is CancellationError {
                wasCancelled = true
                return
            } catch { failureCount += 1 }
        }
        let totalFailureCount = failureCount + missingSequenceCount
        if totalFailureCount > 0 {
            actionErrorMessage =
                succeededCount > 0 ? "已标记 \(succeededCount) 个会话，另有 \(totalFailureCount) 个失败，请刷新后重试" : "私信全部已读失败，请刷新后重试"
        }
    }
    private func togglePinned(_ session: AccountPrivateMessageSession) async {
        await mutate(session) {
            let pinned = !session.isPinned
            try await viewModel.setPrivateMessageSessionPinned(talkerID: session.talkerID, pinned: pinned)
            guard let index = sessions.firstIndex(where: { $0.talkerID == session.talkerID }) else { return }
            sessions[index].isPinned = pinned
            sessions.sort {
                $0.isPinned != $1.isPinned
                    ? $0.isPinned : ($0.timestamp ?? .distantPast) > ($1.timestamp ?? .distantPast)
            }
        }
    }
    private func toggleMuted(_ session: AccountPrivateMessageSession) async {
        await mutate(session) {
            let muted = !session.isMuted
            try await viewModel.setPrivateMessageSessionMuted(talkerID: session.talkerID, muted: muted)
            if let index = sessions.firstIndex(where: { $0.talkerID == session.talkerID }) {
                sessions[index].isMuted = muted
            }
        }
    }
    private func remove(_ session: AccountPrivateMessageSession) async {
        await mutate(session) {
            try await viewModel.removePrivateMessageSession(talkerID: session.talkerID)
            sessions.removeAll { $0.talkerID == session.talkerID }
        }
    }
    private func mutate(_ session: AccountPrivateMessageSession, action: () async throws -> Void) async {
        guard mutatingTalkerIDs.insert(session.talkerID).inserted else { return }
        defer { mutatingTalkerIDs.remove(session.talkerID) }
        actionErrorMessage = nil
        do { try await action() } catch is CancellationError { return } catch {
            actionErrorMessage = error.localizedDescription
        }
    }
    private var filteredSessions: [AccountPrivateMessageSession] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).folding(
            options: [.caseInsensitive, .diacriticInsensitive], locale: .current
        ).lowercased()
        guard !query.isEmpty else { return sessions }
        return sessions.filter {
            "\($0.actor.name) \($0.preview)".folding(
                options: [.caseInsensitive, .diacriticInsensitive], locale: .current
            ).lowercased().contains(query)
        }
    }
}

private struct AccountPrivateMessageSessionRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let session: AccountPrivateMessageSession
    let inlineEmotes: [String: BiliInlineEmote]
    let isMutating: Bool
    var body: some View {
        HStack(spacing: 12) {
            AvatarRemoteImage(urlString: session.actor.avatarURLString, pixelSize: 128) {
                Image(systemName: "person.crop.circle").font(.title3).foregroundStyle(.secondary)
            }.frame(width: 52, height: 52).clipShape(Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(session.actor.name).appTypography(
                        .messageName, fallback: .body.weight(session.unreadCount > 0 ? .semibold : .regular)
                    ).lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    if session.isMuted {
                        Image(systemName: "bell.slash.fill").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    if session.isPinned {
                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                BiliEmoteText(
                    content: nil, plainText: session.preview, inlineEmotes: inlineEmotes, font: .subheadline,
                    textColor: session.unreadCount > 0 ? .primary : .secondary, emoteSize: 19, showsLinkButtons: false,
                    typographyRole: .messagePreview
                ).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 7) {
                if let displayTime = session.displayTime {
                    Text(displayTime).appTypography(.tertiaryMetadata, fallback: .caption2).monospacedDigit()
                        .foregroundStyle(.secondary).lineLimit(1)
                }
                if isMutating {
                    ProgressView().controlSize(.small).frame(minWidth: 20, minHeight: 20)
                } else if session.unreadCount > 0 {
                    Text(session.unreadCount > 99 ? "99+" : String(session.unreadCount)).appTypography(
                        .badge, fallback: .caption2.weight(.bold)
                    ).foregroundStyle(.white).monospacedDigit().padding(.horizontal, 6).frame(
                        minWidth: 20, minHeight: 20
                    ).background(
                        Color(
                            uiColor: PrivateMessageSessionPresentationPolicy.unreadBadgeBackgroundUIColor(
                                isMuted: session.isMuted)),
                        in: Capsule()
                    )
                }
            }
        }.padding(.vertical, 3)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                PrivateMessageSessionPresentationPolicy.accessibilitySummary(
                    actorName: session.actor.name, preview: session.preview, displayTime: session.displayTime,
                    isPinned: session.isPinned, isMuted: session.isMuted, unreadCount: session.unreadCount))
    }
}

struct AccountPrivateMessageConversationView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var conversationSize: CGSize = .zero
    private var conversationWidth: CGFloat { conversationSize.width }
    private var effectiveHorizontalInset: CGFloat {
        conversationSize.width > 0
            ? AdaptiveLayoutPolicy.horizontalInset(
                for: conversationSize.width, horizontalSizeClass: horizontalSizeClass,
                containerHeight: conversationSize.height, adaptiveEnabled: true)
            : LibraryStore.standardPageHorizontalInset
    }
    let session: AccountPrivateMessageSession
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    let onMarkedRead: () -> Void
    let onConversationChanged: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var messages: [AccountPrivateMessage] = []
    @State private var state: LoadingState = .idle
    @State private var loadMoreState: LoadingState = .idle
    @State private var hasMore = false
    @State private var endSequence: Int?
    @State private var didMarkRead = false
    @State private var isMarkingRead = false
    @State private var lastAcknowledgedSequence: Int?
    @State private var isComposerBusy = false
    @State private var isSynchronizingLatest = false
    @State private var pendingWithdrawal: AccountPrivateMessage?
    @State private var reportingMessage: AccountPrivateMessage?
    @State private var mutatingMessageIDs = Set<Int>()
    @State private var messageActionErrorMessage: String?
    @State private var copyToastMessage: String?
    @State private var copyToastTask: Task<Void, Never>?
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    historyControl
                    ForEach(NativePrivateMessageTimeline.entries(messages)) { entry in
                        VStack(spacing: 8) {
                            if entry.showsTimestamp, let timestamp = entry.message.timestamp {
                                Text(timestamp.formatted(.dateTime.month().day().hour().minute())).font(
                                    .caption2.weight(.medium)
                                ).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity)
                                    .accessibilityIdentifier("privateMessage.timestamp.\(entry.id)")
                            }
                            AccountPrivateMessageBubble(
                                message: entry.message, inlineEmotes: viewModel.inlineEmotes,
                                isMutating: mutatingMessageIDs.contains(entry.message.id),
                                availableWidth: conversationWidth > 0
                                    ? min(conversationWidth, AdaptiveLayoutPolicy.readableListMaxWidth)
                                        - effectiveHorizontalInset * 2 : nil
                            ).contextMenu { messageContextMenu(for: entry.message) }
                        }.padding(.top, entry.startsSenderGroup ? 12 : 3).id(entry.id)
                    }
                }.padding(.horizontal, effectiveHorizontalInset).padding(.vertical, 12)
                    .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readableListMaxWidth)
                    .background(PrivateMessageScrollGesturePriority())
            }.defaultScrollAnchor(.top).accessibilityIdentifier("privateMessage.messages").scrollDismissesKeyboard(
                .interactively
            ).contentShape(Rectangle()).refreshable {
                #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--private-message-navigation-chain") {
                        PrivateMessageScrollGesturePriority.refreshActionSubmissions += 1
                    }
                #endif
                await load(reset: true)
                scrollToLatest(using: proxy)
            }.task(id: session.talkerID) {
                guard state == .idle else { return }
                if session.unreadCount == 0 { lastAcknowledgedSequence = session.lastMessageSequence }
                async let readAcknowledgement: Void = markReadIfNeeded(latestSequence: session.lastMessageSequence)
                await load(reset: true)
                scrollToLatest(using: proxy)
                _ = await readAcknowledgement
                await synchronizeLoop(using: proxy)
            }.safeAreaInset(edge: .bottom, spacing: 0) {
                AccountPrivateMessageComposerPanel(
                    talkerID: session.talkerID,
                    viewModel: viewModel,
                    onBusyStateChanged: { busy in
                        if isComposerBusy != busy { isComposerBusy = busy }
                    },
                    onMessageSent: {
                        await load(reset: true)
                        scrollToLatest(using: proxy)
                        onConversationChanged()
                    }
                )
                .padding(.horizontal, effectiveHorizontalInset)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .adaptiveReadableWidth(maxWidth: AdaptiveLayoutPolicy.readableListMaxWidth)
            }
        }.overlay { if messages.isEmpty { emptyContent } }
            .overlay(alignment: .top) {
                if let copyToastMessage {
                    Button {
                        copyToastTask?.cancel()
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            self.copyToastMessage = nil
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                .accessibilityHidden(true)
                            Text(copyToastMessage).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: PrivateMessageSessionPresentationPolicy.minimumInteractiveHeight)
                        .biliGlassEffect(in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .accessibilityLabel(copyToastMessage)
                    .accessibilityHint("轻点关闭提示")
                    .accessibilityAction(named: "关闭提示") { self.copyToastMessage = nil }
                }
            }
            .duoCoverFullWidthContainer()
            .background(Color(uiColor: .systemBackground))
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: { _, size in
                if abs(size.width - conversationSize.width) > 0.5 || abs(size.height - conversationSize.height) > 0.5 {
                    conversationSize = size
                }
            }.navigationTitle(session.actor.name).toolbarTitleDisplayMode(.inline).toolbarBackground(
                .hidden, for: .navigationBar
            ).nativeTopScrollEdgeEffect().toolbar {
                ToolbarItem(placement: .principal) { NativePrivateMessageHeader(actor: session.actor) }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let owner = session.actor.owner {
                            VideoOwnerRouteLink(owner: owner) { Label("个人空间", systemImage: "person.crop.circle") }
                        }
                        Button("刷新消息", systemImage: "arrow.clockwise") { Task { await load(reset: true) } }.disabled(
                            state.isLoading || isComposerBusy)
                    } label: {
                        Label("会话操作", systemImage: "ellipsis")
                    }.tint(.primary).foregroundStyle(.primary).accessibilityLabel("会话操作")
                        .accessibilityIdentifier("privateMessage.actions")
                }
            }.sheet(item: $reportingMessage) { message in
                AccountPrivateMessageReportSheet(message: message, viewModel: viewModel).softTopScrollEdgeContainer()
                    .appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
            }.confirmationDialog(
                "撤回这条私信？",
                isPresented: Binding(get: { pendingWithdrawal != nil }, set: { if !$0 { pendingWithdrawal = nil } }),
                titleVisibility: .visible
            ) {
                if let pendingWithdrawal {
                    Button("撤回", role: .destructive) {
                        self.pendingWithdrawal = nil
                        Task { await withdraw(pendingWithdrawal) }
                    }
                }
                Button("取消", role: .cancel) { pendingWithdrawal = nil }
            } message: {
                Text("撤回后，对方将无法继续查看这条消息。是否能撤回仍由 B站服务器判断。")
            }.alert(
                "消息操作失败",
                isPresented: Binding(
                    get: { messageActionErrorMessage != nil }, set: { if !$0 { messageActionErrorMessage = nil } })
            ) {
                Button("好") { messageActionErrorMessage = nil }
            } message: {
                Text(messageActionErrorMessage ?? "请稍后重试")
            }
            .onDisappear {
                copyToastTask?.cancel()
                onConversationChanged()
            }
    }
    @ViewBuilder private var historyControl: some View {
        if loadMoreState.isLoading {
            ProgressView("正在加载更早消息").font(.caption).padding(.vertical, 8)
        } else if case .failed(let message) = loadMoreState {
            Button {
                Haptics.light()
                Task { await load(reset: false) }
            } label: {
                Label("加载更早消息失败，点击重试", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .frame(minHeight: PrivateMessageSessionPresentationPolicy.minimumInteractiveHeight)
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.orange).accessibilityHint(message)
                .padding(.vertical, 4)
        } else if hasMore {
            Button {
                Haptics.light()
                Task { await load(reset: false) }
            } label: {
                Text("加载更早消息").font(.caption.weight(.semibold)).padding(.horizontal, 14)
                    .frame(minHeight: PrivateMessageSessionPresentationPolicy.minimumInteractiveHeight)
            }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor).padding(.vertical, 4)
        }
    }
    @ViewBuilder private var emptyContent: some View {
        switch state {
        case .loading: ProgressView("正在加载私信内容")
        case .failed(let message):
            ContentUnavailableView {
                Label("加载私信失败", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button {
                    Haptics.light()
                    Task { await load(reset: true) }
                } label: {
                    Text("重试").font(.subheadline.weight(.semibold))
                        .frame(minWidth: 88, minHeight: PrivateMessageSessionPresentationPolicy.minimumInteractiveHeight)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(appTintFillColor)
            }
        case .idle, .loaded: ContentUnavailableView("暂无私信内容", systemImage: "bubble.left.and.bubble.right")
        }
    }
    private func load(reset: Bool) async {
        guard !state.isLoading, !loadMoreState.isLoading else { return }
        if reset { state = .loading } else { loadMoreState = .loading }
        do {
            let previousEndSequence = endSequence
            let page = try await viewModel.fetchPrivateMessages(
                talkerID: session.talkerID, endSequence: reset ? nil : endSequence)
            guard !Task.isCancelled else { return }
            if reset {
                let locallyWithdrawnKeys = Set(messages.filter(\.isWithdrawn).compactMap(\.messageKey))
                messages = page.items.map { item in
                    var item = item
                    if let messageKey = item.messageKey, locallyWithdrawnKeys.contains(messageKey) {
                        item.isWithdrawn = true
                    }
                    return item
                }
                hasMore = page.hasMore && !page.items.isEmpty
            } else {
                var seen = Set(messages.map(\.id))
                let newItems = page.items.filter { seen.insert($0.id).inserted }
                messages.insert(contentsOf: newItems, at: 0)
                hasMore = page.hasMore && !newItems.isEmpty && page.nextEndSequence != previousEndSequence
            }
            endSequence = page.nextEndSequence
            state = .loaded
            loadMoreState = .idle
            if reset {
                Task { await markReadIfNeeded(latestSequence: page.items.last(where: { !$0.isOutgoing })?.sequence) }
            }
        } catch is CancellationError {
            state = messages.isEmpty ? .idle : .loaded
            loadMoreState = .idle
        } catch {
            if reset {
                state = .failed(error.localizedDescription)
            } else {
                loadMoreState = .failed(error.localizedDescription)
            }
        }
    }
    private func scrollToLatest(using proxy: ScrollViewProxy) {
        guard let id = messages.last?.id else { return }
        Task { @MainActor in
            await Task.yield()
            proxy.scrollTo(id)
        }
    }
    private func synchronizeLoop(using proxy: ScrollViewProxy) async {
        var consecutiveFailures = 0
        let delays = [15, 30, 60]
        while !Task.isCancelled {
            let delay = delays[min(consecutiveFailures, delays.count - 1)]
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard scenePhase == .active else { continue }
            guard let didUpdate = await synchronizeLatestMessages() else {
                consecutiveFailures += 1
                continue
            }
            consecutiveFailures = 0
            if didUpdate { scrollToLatest(using: proxy) }
        }
    }
    private func synchronizeLatestMessages() async -> Bool? {
        guard !isSynchronizingLatest, !state.isLoading, !isComposerBusy else { return false }
        isSynchronizingLatest = true
        defer { isSynchronizingLatest = false }
        do {
            let page = try await viewModel.fetchPrivateMessages(talkerID: session.talkerID)
            guard !Task.isCancelled else { return false }
            let previousLatestSequence = messages.last?.sequence ?? 0
            messages = AccountPrivateMessage.mergedBySequence(messages, with: page.items)
            if let latestIncomingSequence = page.items.last(where: { !$0.isOutgoing })?.sequence,
                latestIncomingSequence > previousLatestSequence
            {
                await markReadIfNeeded(latestSequence: latestIncomingSequence)
            }
            return (messages.last?.sequence ?? 0) > previousLatestSequence
        } catch { return nil }
    }
    private func copyToPasteboard(_ content: String, feedback: String) {
        UIPasteboard.general.string = content
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        AccessibilityNotification.Announcement(feedback).post()
        copyToastTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            copyToastMessage = feedback
        }
        copyToastTask = Task {
            guard !UIAccessibility.isVoiceOverRunning, !UIAccessibility.isSwitchControlRunning else { return }
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) {
                copyToastMessage = nil
            }
        }
    }
    @ViewBuilder private func messageContextMenu(for message: AccountPrivateMessage) -> some View {
        let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !message.isWithdrawn, !trimmed.isEmpty, trimmed != "[图片]" {
            Button {
                copyToPasteboard(trimmed, feedback: "已复制文字")
            } label: {
                Label("复制文字", systemImage: "doc.on.doc")
            }
        }
        if let imageURLString = message.imageURLString, !message.isWithdrawn {
            Button {
                copyToPasteboard(imageURLString, feedback: "已复制图片链接")
            } label: {
                Label("复制图片链接", systemImage: "link")
            }
        }
        if message.canWithdraw {
            Button(role: .destructive) {
                pendingWithdrawal = message
            } label: {
                Label("撤回", systemImage: "arrow.uturn.backward")
            }.disabled(mutatingMessageIDs.contains(message.id))
        } else if message.canReport {
            Button(role: .destructive) {
                reportingMessage = message
            } label: {
                Label("举报", systemImage: "exclamationmark.bubble")
            }.disabled(mutatingMessageIDs.contains(message.id))
        }
    }
    private func withdraw(_ message: AccountPrivateMessage) async {
        guard let messageKey = message.messageKey, mutatingMessageIDs.insert(message.id).inserted else { return }
        defer { mutatingMessageIDs.remove(message.id) }
        messageActionErrorMessage = nil
        do {
            try await viewModel.withdrawPrivateMessage(talkerID: session.talkerID, messageKey: messageKey)
            guard !Task.isCancelled else { return }
            if let index = messages.firstIndex(where: { $0.id == message.id }) { messages[index].isWithdrawn = true }
            Haptics.light()
            AccessibilityNotification.Announcement("已撤回一条私信").post()
            onConversationChanged()
        } catch is CancellationError { return } catch { messageActionErrorMessage = error.localizedDescription }
    }
    private func markReadIfNeeded(latestSequence: Int?) async {
        guard !isMarkingRead, let latestSequence, latestSequence > (lastAcknowledgedSequence ?? 0) else { return }
        isMarkingRead = true
        defer { isMarkingRead = false }
        do {
            try await viewModel.markPrivateMessageSessionRead(
                talkerID: session.talkerID, ackSequence: latestSequence,
                unreadCount: didMarkRead ? 0 : session.unreadCount)
            lastAcknowledgedSequence = latestSequence
            if !didMarkRead {
                didMarkRead = true
                if session.unreadCount > 0 { onMarkedRead() }
            }
        } catch {}
    }
}

private struct AccountPrivateMessageComposerPanel: View {
    let talkerID: Int
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    let onBusyStateChanged: (Bool) -> Void
    let onMessageSent: () async -> Void
    @Environment(\.appThemeTintColor) private var appTintColor
    @FocusState private var isComposerFocused: Bool
    @State private var draft = ""
    @State private var isSending = false
    @State private var isSendingImage = false
    @State private var sendErrorMessage: String?
    @State private var showsEmotePicker = false
    @State private var showsPhotoPicker = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var failedImageData: Data?
    @State private var lastFailureWasImage = false
    @State private var draftSaveTask: Task<Void, Never>?
    var body: some View {
        let trimmedDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasRetryPayload = lastFailureWasImage ? failedImageData != nil : !trimmedDraft.isEmpty
        VStack(spacing: 8) {
            if let sendErrorMessage {
                HStack(spacing: 8) {
                    Label(sendErrorMessage, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.red)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    if hasRetryPayload {
                        Button {
                            Haptics.light()
                            Task { await retryFailedSend() }
                        } label: {
                            Text("重试").font(.caption.weight(.semibold)).padding(.horizontal, 12)
                                .frame(minHeight: PrivateMessageSessionPresentationPolicy.minimumInteractiveHeight)
                        }.buttonStyle(.bordered).buttonBorderShape(.capsule).tint(appTintColor)
                            .disabled(isSending || isSendingImage)
                    }
                }.padding(.horizontal, 10).padding(.vertical, 8).background(
                    Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            NativePrivateMessageComposer(
                text: $draft, focus: $isComposerFocused, isSending: isSending, isSendingImage: isSendingImage,
                hasEmotes: !viewModel.inlineEmotes.isEmpty,
                showPhotos: {
                    isComposerFocused = false
                    showsPhotoPicker = true
                },
                showEmotes: {
                    isComposerFocused = false
                    showsEmotePicker = true
                }, send: { Task { await send() } })
        }
        .task(id: talkerID) {
            draft = viewModel.privateMessageDraft(talkerID: talkerID)
        }
        .sheet(isPresented: $showsEmotePicker) {
            AccountPrivateMessageEmotePicker(emotes: Array(viewModel.inlineEmotes.values)) { token in
                draft.append(token)
                isComposerFocused = true
            }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
        }
        .photosPicker(isPresented: $showsPhotoPicker, selection: $selectedPhoto, matching: .images)
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task { await sendSelectedPhoto(item) }
        }
        .onChange(of: draft) { _, _ in scheduleDraftSave() }
        .onChange(of: sendErrorMessage) { _, newValue in
            if let newValue {
                AccessibilityNotification.Announcement(newValue).post()
            }
        }
        .onDisappear {
            draftSaveTask?.cancel()
            viewModel.savePrivateMessageDraft(draft, talkerID: talkerID)
        }
    }
    private func scheduleDraftSave() {
        draftSaveTask?.cancel()
        let value = draft
        draftSaveTask = Task {
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard !Task.isCancelled else { return }
            viewModel.savePrivateMessageDraft(value, talkerID: talkerID)
        }
    }
    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending, !isSendingImage else { return }
        isSending = true
        onBusyStateChanged(true)
        defer {
            isSending = false
            onBusyStateChanged(isSendingImage)
        }
        sendErrorMessage = nil
        failedImageData = nil
        lastFailureWasImage = false
        do {
            try await viewModel.sendPrivateTextMessage(talkerID: talkerID, text: text)
            guard !Task.isCancelled else { return }
            draft = ""
            viewModel.savePrivateMessageDraft("", talkerID: talkerID)
            Haptics.light()
            await onMessageSent()
        } catch is CancellationError { return } catch { sendErrorMessage = error.localizedDescription }
    }
    private func sendSelectedPhoto(_ item: PhotosPickerItem) async {
        defer { selectedPhoto = nil }
        await performImageSend {
            guard let sourceData = try await item.loadTransferable(type: Data.self) else {
                throw AccountPrivateMessageImageError.unreadable
            }
            return try await Task.detached(priority: .userInitiated) {
                try AccountPrivateMessageImagePreparation.jpegData(from: sourceData)
            }.value
        }
    }
    private func retryFailedSend() async {
        if let failedImageData {
            await performImageSend { failedImageData }
        } else {
            await send()
        }
    }
    private func performImageSend(prepare: () async throws -> Data) async {
        guard !isSending, !isSendingImage else { return }
        isSendingImage = true
        onBusyStateChanged(true)
        defer {
            isSendingImage = false
            onBusyStateChanged(isSending)
        }
        sendErrorMessage = nil
        var preparedData: Data?
        do {
            let data = try await prepare()
            preparedData = data
            try await viewModel.sendPrivateImageMessage(talkerID: talkerID, imageData: data)
            guard !Task.isCancelled else { return }
            failedImageData = nil
            lastFailureWasImage = false
            Haptics.success()
            await onMessageSent()
        } catch is CancellationError { return } catch {
            let isPermanent: Bool = {
                guard let apiError = error as? BiliAPIError, case .api(let code, _) = apiError else { return false }
                return code == 25_006
            }()
            lastFailureWasImage = true
            failedImageData = isPermanent ? nil : (preparedData ?? failedImageData)
            sendErrorMessage = isPermanent ? "当前会话暂时不能发图，请先等对方回复或关注你后再试" : error.localizedDescription
        }
    }
}

private nonisolated enum AccountPrivateMessageImageError: LocalizedError {
    case unreadable, encodingFailed, tooLarge
    var errorDescription: String? {
        switch self {
        case .unreadable: "无法读取这张图片"
        case .encodingFailed: "图片处理失败"
        case .tooLarge: "图片处理后仍超过 20 MB"
        }
    }
}

private nonisolated enum AccountPrivateMessageImagePreparation {
    static func jpegData(from data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw AccountPrivateMessageImageError.unreadable
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: 2_048,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw AccountPrivateMessageImageError.encodingFailed
        }
        let image = UIImage(cgImage: cgImage, scale: 1, orientation: .up)
        var lastData: Data?
        for quality in [0.88, 0.76, 0.64, 0.52] {
            guard let encoded = image.jpegData(compressionQuality: quality) else { continue }
            lastData = encoded
            if encoded.count <= 12 * 1_024 * 1_024 { return encoded }
        }
        guard let lastData else { throw AccountPrivateMessageImageError.encodingFailed }
        guard lastData.count <= 20 * 1_024 * 1_024 else { throw AccountPrivateMessageImageError.tooLarge }
        return lastData
    }
}

private nonisolated enum AccountPrivateMessageReportReason: Int, CaseIterable, Identifiable {
    case sexualContent = 1
    case politicalContent = 2
    case illegalContent = 3
    case advertising = 4
    case personalAttack = 5
    case fraud = 6
    case other = 0
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .sexualContent: "色情低俗"
        case .politicalContent: "政治敏感"
        case .illegalContent: "违法有害"
        case .advertising: "广告骚扰"
        case .personalAttack: "人身攻击"
        case .fraud: "诈骗"
        case .other: "其他问题"
        }
    }
}

private struct AccountPrivateMessageReportSheet: View {
    let message: AccountPrivateMessage
    @ObservedObject var viewModel: AccountMessageCenterViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @State private var selectedReason: AccountPrivateMessageReportReason?
    @State private var customReason = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                }
                Section("选择举报原因") {
                    ForEach(AccountPrivateMessageReportReason.allCases) { reason in
                        let isSelected = selectedReason == reason
                        Button {
                            selectedReason = reason
                            errorMessage = nil
                            UISelectionFeedbackGenerator().selectionChanged()
                        } label: {
                            HStack(spacing: 12) {
                                Text(reason.title)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 8)
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(appTintColor)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                if selectedReason == .other {
                    Section("补充说明") { TextField("请说明具体问题", text: $customReason, axis: .vertical).lineLimit(2...5) }
                }
            }.appNativeSheetRootChrome(title: "举报私信") {
                dismiss()
            } trailing: {
                Button {
                    Task { await submit() }
                } label: {
                    if isSubmitting { ProgressView().controlSize(.small) } else { Text("提交") }
                }
                .fontWeight(.semibold)
                .buttonStyle(.borderedProminent)
                .tint(appTintFillColor)
                .disabled(!canSubmit)
            }
        }.onChange(of: errorMessage) { _, newValue in
            if let newValue {
                AccessibilityNotification.Announcement(newValue).post()
            }
        }.interactiveDismissDisabled(isSubmitting)
    }
    private var canSubmit: Bool {
        PrivateMessageReportPolicy.canSubmit(
            selectedReasonRawValue: selectedReason?.rawValue,
            otherReasonRawValue: AccountPrivateMessageReportReason.other.rawValue,
            customReason: customReason,
            isSubmitting: isSubmitting)
    }
    private func submit() async {
        guard let selectedReason, let messageKey = message.messageKey, canSubmit, !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        errorMessage = nil
        let description = PrivateMessageReportPolicy.resolvedDescription(
            selectedReasonTitle: selectedReason.title,
            isOtherReason: selectedReason == .other,
            customReason: customReason)
        do {
            try await viewModel.reportPrivateMessage(
                accusedUserID: message.senderID, messageKey: messageKey, reasonType: selectedReason.rawValue,
                reasonDescription: description)
            guard !Task.isCancelled else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            dismiss()
        } catch is CancellationError { return } catch { errorMessage = error.localizedDescription }
    }
}

private struct AccountPrivateMessageEmotePicker: View {
    let emotes: [BiliInlineEmote]
    let onSelect: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var columns: [GridItem] {
        let count = PrivateMessageEmoteGridPolicy.columnCount(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
        return Array(repeating: GridItem(.flexible(minimum: 44), spacing: 10), count: count)
    }
    private static let priority: [String: Int] = Dictionary(
        uniqueKeysWithValues: [
            "[doge]", "[笑哭]", "[支持]", "[点赞]", "[抱拳]", "[呲牙]", "[吃瓜]", "[妙啊]", "[打call]", "[星星眼]", "[滑稽]", "[藏狐]",
            "[辣眼睛]", "[OK]", "[捂脸]",
        ].enumerated().map { ($1, $0) })
    var body: some View {
        let sorted = Array(
            emotes.sorted {
                let left = Self.priority[$0.token] ?? Int.max
                let right = Self.priority[$1.token] ?? Int.max
                return left != right ? left < right : $0.token.localizedStandardCompare($1.token) == .orderedAscending
            }.prefix(60))
        NavigationStack {
            Group {
                if sorted.isEmpty {
                    ContentUnavailableView("暂无可用表情", systemImage: "face.smiling")
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(sorted, id: \.token) { emote in
                                Button {
                                    onSelect(emote.token)
                                    dismiss()
                                } label: {
                                    VStack(spacing: 5) {
                                        CachedRemoteImage(
                                            url: emote.displayURL.flatMap(URL.init(string:)), targetPixelSize: 88
                                        ) { image in
                                            image.resizable().scaledToFit()
                                        } placeholder: {
                                            Image(systemName: "face.smiling").foregroundStyle(.secondary)
                                        }.frame(width: 38, height: 38)
                                        Text(emote.token).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }.frame(maxWidth: .infinity, minHeight: 62)
                                }.buttonStyle(.plain).accessibilityLabel(emote.token)
                            }
                        }.padding(16)
                    }
                }
            }.appNativeSheetRootChrome(title: "选择表情") {
                dismiss()
            }
        }
    }
}

private struct AccountPrivateMessageBubble: View {
    let message: AccountPrivateMessage
    let inlineEmotes: [String: BiliInlineEmote]
    let isMutating: Bool
    var availableWidth: CGFloat? = nil
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        HStack {
            if message.isOutgoing { Spacer(minLength: 54) }
            VStack(alignment: message.isOutgoing ? .trailing : .leading, spacing: 4) {
                if let routeURL = message.isWithdrawn ? nil : message.routeURL {
                    AppLinkButton(url: routeURL) { bubble }
                } else {
                    bubble
                }
                if isMutating { ProgressView().controlSize(.mini) }
            }
            if !message.isOutgoing { Spacer(minLength: 54) }
        }
    }
    private var bubble: some View {
        VStack(alignment: .leading, spacing: 7) {
            if message.isWithdrawn {
                Label(message.isOutgoing ? "你撤回了一条消息" : "对方撤回了一条消息", systemImage: "arrow.uturn.backward").font(.caption)
                    .foregroundStyle(.secondary)
            } else if let imageURLString = message.imageURLString {
                let thumbURL = URL(string: imageURLString.biliCoverThumbnailURL(width: 480, height: 360))
                let originalURL = URL(string: imageURLString)
                if message.messageType == 2 || message.messageType == 6 {
                    ZoomyRemoteImage(
                        url: thumbURL, fallbackURL: originalURL, viewerURL: originalURL, targetPixelSize: 480,
                        cornerRadius: 10, contentMode: .fill,
                        phasePlaceholder: { phase in BiliMediaPlaceholder(style: .image, phase: phase, iconSize: 18) }
                    ).frame(width: 200, height: 140)
                } else {
                    CachedRemoteImage(url: thumbURL, fallbackURL: originalURL, targetPixelSize: 480) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        BiliMediaPlaceholder(style: .image, phase: .loading, iconSize: 18)
                    }.frame(width: 200, height: 140).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            if message.imageURLString == nil || message.text != "[图片]", !message.isWithdrawn {
                BiliEmoteText(
                    content: nil, plainText: message.text, inlineEmotes: inlineEmotes, font: .subheadline,
                    textColor: message.isOutgoing ? .white : .primary, emoteSize: 21, showsLinkButtons: false,
                    typographyRole: .messageBody
                ).frame(width: messageTextWidth, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.horizontal, 12).padding(.vertical, 8).background(
            message.isWithdrawn
                ? Color(uiColor: .tertiarySystemFill)
                : (message.isOutgoing ? appTintFillColor : Color(uiColor: .secondarySystemFill)),
            in: UnevenRoundedRectangle(
                topLeadingRadius: 18, bottomLeadingRadius: message.isOutgoing ? 18 : 6,
                bottomTrailingRadius: message.isOutgoing ? 6 : 18, topTrailingRadius: 18, style: .continuous)
        ).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                PrivateMessageBubbleAccessibilityPolicy.summary(
                    isOutgoing: message.isOutgoing,
                    isWithdrawn: message.isWithdrawn,
                    text: message.text,
                    hasImage: message.imageURLString != nil))
    }
    private var messageTextWidth: CGFloat {
        let preferredWidth: CGFloat = horizontalSizeClass == .regular ? 420 : 300
        let maximumWidth = availableWidth.map { min(preferredWidth, max(44, $0 - 54 - 24 - 8)) } ?? preferredWidth
        let font = AppTypography.Role.messageBody.uiFont(contentSizeCategory: dynamicTypeSize.uiContentSizeCategory)
        return PrivateMessageTextLayout.width(
            text: message.text, inlineEmotes: inlineEmotes, font: font, maximumWidth: maximumWidth)
    }
}
