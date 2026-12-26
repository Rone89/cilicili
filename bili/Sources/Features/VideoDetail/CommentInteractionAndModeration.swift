import Combine
import SwiftUI
import UIKit

typealias CommentRowDisplayModel = VideoDetailCommentDisplayModel

extension EnvironmentValues {
    @Entry var commentContentOwnerMID: Int? = nil
    @Entry var commentLikeTarget: CommentLikeTarget? = nil
    @Entry var commentModerationContext: CommentModerationContext? = nil
    @Entry var commentActionCoordinator: CommentActionCoordinator? = nil
    @Entry var commentReplyChainProvider: EnvironmentHandler<Comment, [Comment]>? = nil
    @Entry var commentInlineReplyExpandThreshold: Int = CommentInlineReplyExpandPolicy.defaultThreshold
    @Entry var videoCommentReplyComposerAction: EnvironmentAction<Comment>? = nil
    @Entry var appContentColorScheme: ColorScheme? = nil
    @Entry var commentSheetToolbarConfiguration = CommentSheetToolbarConfiguration(onDismiss: {}, onRefresh: {})
    @Entry var videoDetailBelowPlayerSheetMaxHeight: CGFloat? = nil
}

struct CommentAvatar: View {
    let urlString: String?
    let owner: VideoOwner?
    let size: CGFloat
    init(urlString: String?, owner: VideoOwner? = nil, size: CGFloat) {
        self.urlString = urlString
        self.owner = owner
        self.size = size
    }
    var body: some View {
        Group {
            if let owner {
                VideoOwnerRouteLink(owner: owner) { avatarImage }.accessibilityLabel("查看 \(owner.name) 的个人主页")
            } else {
                avatarImage
            }
        }.dynamicCommentHitArea(.control)
    }
    private var avatarImage: some View {
        let pixelSize = Int(size * 3)
        return AvatarRemoteImage(urlString: urlString, pixelSize: pixelSize, displayCachePolicy: .retained) {
            Image(systemName: "person.crop.circle.fill").font(.system(size: size * 0.9)).foregroundStyle(.tertiary)
        }.frame(width: size, height: size).clipShape(Circle())
    }
}

struct CommentAuthorIdentity: View {
    @Environment(\.commentContentOwnerMID) private var contentOwnerMID
    @Environment(\.appThemeTintColor) private var appTintColor
    let name: String
    let owner: VideoOwner?
    var isVIP: Bool = false
    private var showsUPBadge: Bool {
        guard let contentOwnerMID, contentOwnerMID > 0 else { return false }
        return owner?.mid == contentOwnerMID
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(name).appTypography(.commentAuthor, fallback: .subheadline.weight(.semibold)).foregroundStyle(
                CommentPalette.authorName
            ).lineLimit(1).truncationMode(.tail)
            if showsUPBadge {
                BilibiliUPBadge(size: 15, color: appTintColor).alignmentGuide(.firstTextBaseline) { dimensions in
                    dimensions[.bottom] - 3
                }
            }
        }
    }
}

enum CommentInteractionSettings {
    static let longPressActionsEnabledKey = "cc.bili.commentTapActionsEnabled.v1"
    nonisolated static let limitsSheetMaxHeightKey = "cc.bili.commentSheetLimitsMaxHeight.v1"
    nonisolated static let defaultLimitsSheetMaxHeight = true
    nonisolated static let limitedSheetDetentFraction: CGFloat = 0.72
    nonisolated static let secondarySheetDetentFraction: CGFloat = 0.80
}

@MainActor enum CommentCopyAction { static func copy(_ text: String) { UIPasteboard.general.string = text } }

nonisolated enum CommentContextMenuPolicy {
    static let saveCommentShareCardTitle = "分享评论卡片"
    static let saveThreadShareCardTitle = "分享对话链卡片"
    static let saveCommentShareCardSymbol = "photo.badge.arrow.down"
    static let saveThreadShareCardSymbol = "rectangle.stack"
}

struct CommentActionsMenu: ViewModifier {
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var coordinator
    @Environment(\.commentReplyChainProvider) private var replyChainProvider
    let longPressEnabled: Bool
    let text: String?
    let copyTitle: String
    let replyAction: (() -> Void)?
    let comment: Comment?
    func body(content: Content) -> some View {
        let copyText = text?.commentCopyText
        let hasModeration = comment != nil && moderationContext != nil
        if copyText != nil || replyAction != nil || hasModeration || (comment != nil && coordinator != nil) {
            content.contextMenu {
                Section {
                    if let replyAction { Button("回复", systemImage: "arrowshape.turn.up.left", action: replyAction) }
                    if let comment, let moderationContext {
                        let isDisliked = moderationContext.isDisliked(comment)
                        Button(
                            isDisliked ? "取消点踩" : "点踩",
                            systemImage: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown"
                        ) { Task { await moderationContext.toggleDislike(comment) } }
                        if moderationContext.canPin(comment) {
                            Button(
                                comment.isPinned ? "取消置顶" : "设为置顶",
                                systemImage: comment.isPinned ? "pin.slash" : "pin"
                            ) { Task { await moderationContext.togglePin(comment) } }
                        }
                    }
                }
                Section {
                    if let copyText {
                        Button(copyTitle, systemImage: "doc.on.doc") { CommentCopyAction.copy(copyText) }
                        if let coordinator {
                            Button("自由选择与过滤", systemImage: "text.viewfinder") {
                                coordinator.presentFreeCopy(text: copyText)
                            }
                        }
                    }
                    if let comment, let coordinator {
                        Button(
                            CommentContextMenuPolicy.saveCommentShareCardTitle,
                            systemImage: CommentContextMenuPolicy.saveCommentShareCardSymbol
                        ) {
                            coordinator.presentShareCard(
                                CommentShareCardPayload(
                                    comments: [comment], target: moderationContext?.target,
                                    contentOwnerMID: moderationContext?.contentOwnerMID))
                        }
                        if let replyChainProvider, (comment.rootID ?? 0) > 0, comment.rootID != comment.rpid {
                            Button(
                                CommentContextMenuPolicy.saveThreadShareCardTitle,
                                systemImage: CommentContextMenuPolicy.saveThreadShareCardSymbol
                            ) {
                                let chain = replyChainProvider(comment)
                                coordinator.presentShareCard(
                                    CommentShareCardPayload(
                                        comments: chain.isEmpty ? [comment] : chain, target: moderationContext?.target,
                                        contentOwnerMID: moderationContext?.contentOwnerMID))
                            }
                        }
                    }
                }
                if let comment, let moderationContext {
                    Section {
                        if moderationContext.canDelete(comment) {
                            Button("删除评论", systemImage: "trash", role: .destructive) {
                                if let coordinator {
                                    coordinator.requestDelete(comment, context: moderationContext)
                                } else {
                                    Task { await moderationContext.deleteComment(comment) }
                                }
                            }
                        } else if comment.rpid > 0 {
                            if let coordinator {
                                Button("举报评论", systemImage: "exclamationmark.bubble") {
                                    coordinator.requestReport(comment, context: moderationContext)
                                }
                            }
                            if moderationContext.canBlockAuthor(comment) {
                                Button("屏蔽该用户", systemImage: "person.slash", role: .destructive) {
                                    if let coordinator {
                                        coordinator.requestBlock(comment, context: moderationContext)
                                    } else {
                                        Task { await moderationContext.blockAuthor(of: comment) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        } else {
            content
        }
    }
}

extension String {
    var commentCopyText: String? {
        let value = removingHTMLTags().trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

nonisolated struct CommentLikeDisplayState: Equatable, Sendable {
    let isLiked: Bool
    let likeCount: Int
    func toggled() -> Self { Self(isLiked: !isLiked, likeCount: max(0, likeCount + (isLiked ? -1 : 1))) }
}

nonisolated struct CommentLikeEntryKey: Hashable, Sendable {
    let accountScope, oid: String
    let type, rpid: Int
}

@MainActor final class CommentLikeStateStore {
    static let shared = CommentLikeStateStore()
    private static let maximumEntryCount = 512
    private var overrides: [CommentLikeEntryKey: CommentLikeDisplayState] = [:]
    private var insertionOrder: [CommentLikeEntryKey] = []
    private var inFlightKeys: Set<CommentLikeEntryKey> = []
    private var dislikedKeys: Set<CommentLikeEntryKey> = []
    let didChange = PassthroughSubject<(key: CommentLikeEntryKey, state: CommentLikeDisplayState), Never>()
    let didChangeDislike = PassthroughSubject<(key: CommentLikeEntryKey, isDisliked: Bool), Never>()
    init() {}
    func resolvedState(for comment: Comment, key: CommentLikeEntryKey?) -> CommentLikeDisplayState {
        if let key, let override = overrides[key] { return override }
        return CommentLikeDisplayState(isLiked: comment.likeState == 1, likeCount: max(0, comment.like ?? 0))
    }
    func setOverride(_ state: CommentLikeDisplayState, for key: CommentLikeEntryKey) {
        let existed = overrides[key] != nil
        overrides[key] = state
        if state.isLiked { setDisliked(false, for: key, comment: nil) }
        if !existed {
            insertionOrder.append(key)
            if insertionOrder.count > Self.maximumEntryCount {
                let evicted = insertionOrder.removeFirst()
                overrides.removeValue(forKey: evicted)
            }
        }
        didChange.send((key: key, state: state))
    }
    func isDisliked(for key: CommentLikeEntryKey?) -> Bool {
        guard let key else { return false }
        return dislikedKeys.contains(key)
    }
    func setDisliked(_ disliked: Bool, for key: CommentLikeEntryKey, comment: Comment?) {
        let changed: Bool
        if disliked {
            changed = dislikedKeys.insert(key).inserted
            if let comment {
                let current = resolvedState(for: comment, key: key)
                if current.isLiked { setOverride(current.toggled(), for: key) }
            }
        } else {
            changed = dislikedKeys.remove(key) != nil
        }
        if changed { didChangeDislike.send((key: key, isDisliked: disliked)) }
    }
    func beginMutation(for key: CommentLikeEntryKey) -> Bool { inFlightKeys.insert(key).inserted }
    func endMutation(for key: CommentLikeEntryKey) { inFlightKeys.remove(key) }
    func isMutating(_ key: CommentLikeEntryKey?) -> Bool {
        guard let key else { return false }
        return inFlightKeys.contains(key)
    }
    func clear() {
        overrides.removeAll()
        insertionOrder.removeAll()
        inFlightKeys.removeAll()
        dislikedKeys.removeAll()
    }
}

struct CommentLikeTarget: Equatable, Sendable {
    let oid: String
    let type: Int
    let referer: String
    init?(oid: String?, type: Int?, referer: String) {
        guard let oid = oid?.trimmingCharacters(in: .whitespacesAndNewlines), !oid.isEmpty, let type, type > 0 else {
            return nil
        }
        self.oid = oid
        self.type = type
        self.referer = referer
    }
}

nonisolated enum CommentLikePresentationPolicy {
    static let minimumHitSize: CGFloat = 44
    static func visibleCountText(for likeCount: Int) -> String? {
        guard likeCount > 0 else { return nil }
        return BiliFormatters.compactCount(likeCount)
    }
    static func accessibilityValue(for likeCount: Int) -> String {
        "\(max(0, likeCount)) 个赞"
    }
}

struct CommentLikeButton: View {
    private struct SyncSignature: Equatable {
        let key: CommentLikeEntryKey?
        let likeState: Int?
        let like: Int?
    }
    @Environment(\.commentLikeTarget) private var target
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var coordinator
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isOffscreenCommentHeightMeasurement) private var isOffscreenMeasurement
    @EnvironmentObject private var dependencies: AppDependencies
    let comment: Comment
    private let likeStore: CommentLikeStateStore
    @State private var displayState: CommentLikeDisplayState?
    @State private var isMutating = false
    @State private var fallbackErrorMessage: String?
    init(comment: Comment, likeStore: CommentLikeStateStore = .shared) {
        self.comment = comment
        self.likeStore = likeStore
    }
    var body: some View {
        if isOffscreenMeasurement {
            badge(for: CommentLikeDisplayState(isLiked: comment.likeState == 1, likeCount: max(0, comment.like ?? 0)))
        } else {
            let key = entryKey
            let resolved = displayState ?? likeStore.resolvedState(for: comment, key: key)
            let signature = SyncSignature(key: key, likeState: comment.likeState, like: comment.like)
            Group {
                if target != nil {
                    Button(action: toggleLike) { badge(for: resolved) }
                        .buttonStyle(.plain)
                        .disabled(isMutating || likeStore.isMutating(key))
                        .accessibilityLabel(resolved.isLiked ? "取消点赞评论" : "点赞评论")
                        .accessibilityValue(CommentLikePresentationPolicy.accessibilityValue(for: resolved.likeCount))
                        .accessibilityAddTraits(resolved.isLiked ? .isSelected : [])
                } else {
                    badge(for: resolved)
                }
            }.onChange(of: comment.rpid) { _, _ in
                isMutating = false
                fallbackErrorMessage = nil
                displayState = likeStore.resolvedState(for: comment, key: entryKey)
            }.onChange(of: signature) { _, newSignature in
                guard !isMutating else { return }
                displayState = likeStore.resolvedState(for: comment, key: newSignature.key)
            }.onReceive(likeStore.didChange) { change in
                guard change.key == key else { return }
                if displayState != change.state {
                    applyStateChange(change.state)
                }
            }.alert("评论点赞", isPresented: showsFallbackError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(fallbackErrorMessage ?? "操作失败")
            }.dynamicCommentHitArea(.control)
        }
    }
    private func badge(for state: CommentLikeDisplayState) -> some View {
        let countText = CommentLikePresentationPolicy.visibleCountText(for: state.likeCount)
        return HStack(spacing: 3.5) {
            Image(systemName: state.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                .imageScale(.small)
            if let countText {
                Text(countText)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(state.isLiked ? appTintColor : CommentPalette.secondaryMeta)
        .frame(minWidth: 32, minHeight: 22, alignment: .trailing)
        .padding(.vertical, 11)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .padding(.vertical, -11)
        .padding(.trailing, -6)
    }
    private func applyStateChange(_ next: CommentLikeDisplayState) {
        if reduceMotion {
            displayState = next
        } else {
            withAnimation(.snappy(duration: 0.2)) { displayState = next }
        }
    }
    private func emitNonBlockingFeedback(_ message: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        UIAccessibility.post(notification: .announcement, argument: message)
        if let coordinator {
            coordinator.showToast(message)
        } else if let moderationContext {
            moderationContext.onToast(message)
        } else {
            fallbackErrorMessage = message
        }
    }
    private var interactionAccountScope: String {
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled)
        return account.accountMID.map(String.init) ?? "guest"
    }
    private var entryKey: CommentLikeEntryKey? {
        guard let target, comment.rpid > 0 else { return nil }
        return CommentLikeEntryKey(
            accountScope: interactionAccountScope, oid: target.oid, type: target.type, rpid: comment.rpid)
    }
    private var effectiveState: CommentLikeDisplayState {
        displayState ?? likeStore.resolvedState(for: comment, key: entryKey)
    }
    private var showsFallbackError: Binding<Bool> {
        Binding(
            get: { fallbackErrorMessage != nil },
            set: { isPresented in if !isPresented { fallbackErrorMessage = nil } })
    }
    private func toggleLike() {
        guard !isMutating, let target, let key = entryKey else { return }
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled)
        guard account.isLoggedIn else {
            emitNonBlockingFeedback("请先登录互动账号")
            return
        }
        guard likeStore.beginMutation(for: key) else { return }
        Haptics.light()
        let previousState = effectiveState
        let targetState = previousState.toggled()
        isMutating = true
        applyStateChange(targetState)
        likeStore.setOverride(targetState, for: key)
        Task { @MainActor in
            defer {
                likeStore.endMutation(for: key)
                isMutating = false
            }
            do {
                try await dependencies.api.setCommentLike(
                    oid: target.oid, type: target.type, rpid: comment.rpid, liked: targetState.isLiked,
                    referer: target.referer)
                Haptics.success()
            } catch {
                applyStateChange(previousState)
                likeStore.setOverride(previousState, for: key)
                emitNonBlockingFeedback("点赞未成功：\(error.localizedDescription)")
            }
        }
    }
}

struct CommentReportReason: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    var requiresDetail = false
}

struct CommentReportCategory: Identifiable, Hashable, Sendable {
    let title: String
    let reasons: [CommentReportReason]
    var id: String { title }
    static let allCategories: [CommentReportCategory] = [
        CommentReportCategory(
            title: "违反法律法规",
            reasons: [
                CommentReportReason(id: 9, title: "违法违规"), CommentReportReason(id: 2, title: "色情"),
                CommentReportReason(id: 10, title: "低俗"), CommentReportReason(id: 12, title: "赌博诈骗"),
                CommentReportReason(id: 23, title: "违法信息外链"),
            ]),
        CommentReportCategory(
            title: "谣言类不实信息",
            reasons: [
                CommentReportReason(id: 19, title: "涉政谣言"),
                CommentReportReason(id: 22, title: "虚假不实信息", requiresDetail: true),
                CommentReportReason(id: 20, title: "涉社会事件谣言"),
            ]),
        CommentReportCategory(
            title: "侵犯个人权益",
            reasons: [CommentReportReason(id: 7, title: "人身攻击"), CommentReportReason(id: 15, title: "侵犯隐私")]),
        CommentReportCategory(
            title: "有害社区环境",
            reasons: [
                CommentReportReason(id: 1, title: "垃圾广告"), CommentReportReason(id: 4, title: "引战"),
                CommentReportReason(id: 5, title: "剧透"), CommentReportReason(id: 3, title: "刷屏"),
                CommentReportReason(id: 8, title: "视频不相关"), CommentReportReason(id: 18, title: "违规抽奖"),
                CommentReportReason(id: 17, title: "青少年不良信息"),
            ]),
        CommentReportCategory(title: "其他", reasons: [CommentReportReason(id: 0, title: "其他问题", requiresDetail: true)]),
    ]
}

@MainActor final class CommentModerationContext {
    let target: CommentLikeTarget
    let api: BiliAPIClient
    let contentOwnerMID: Int?
    let onDeleteLocal: @MainActor (Comment) -> Void
    let onPinLocal: @MainActor (Comment, Bool) -> Void
    let onBlockAuthorLocal: @MainActor (Int64) -> Void
    let onToast: @MainActor (String) -> Void
    init(
        target: CommentLikeTarget, api: BiliAPIClient, contentOwnerMID: Int?,
        onDeleteLocal: @escaping @MainActor (Comment) -> Void, onPinLocal: @escaping @MainActor (Comment, Bool) -> Void,
        onBlockAuthorLocal: @escaping @MainActor (Int64) -> Void, onToast: @escaping @MainActor (String) -> Void
    ) {
        self.target = target
        self.api = api
        self.contentOwnerMID = contentOwnerMID
        self.onDeleteLocal = onDeleteLocal
        self.onPinLocal = onPinLocal
        self.onBlockAuthorLocal = onBlockAuthorLocal
        self.onToast = onToast
    }
    private var interactionSnapshot: BiliAccountCredentialSnapshot {
        api.sessionStore.credentialSnapshot(
            for: .interaction, multiAccountEnabled: api.libraryStore.multiAccountEnabled)
    }
    var currentAccountMID: Int? { interactionSnapshot.accountMID }
    var isLoggedIn: Bool { interactionSnapshot.isLoggedIn }
    func authorMID(for comment: Comment) -> Int? {
        guard let raw = comment.member?.mid?.trimmingCharacters(in: .whitespacesAndNewlines), let mid = Int(raw),
            mid > 0
        else { return nil }
        return mid
    }
    func canDelete(_ comment: Comment) -> Bool {
        guard comment.rpid > 0, let currentAccountMID else { return false }
        return authorMID(for: comment) == currentAccountMID || contentOwnerMID == currentAccountMID
    }
    func canPin(_ comment: Comment) -> Bool {
        guard comment.rpid > 0, comment.rootID == nil || comment.rootID == 0, let currentAccountMID,
            let contentOwnerMID, contentOwnerMID > 0
        else { return false }
        return currentAccountMID == contentOwnerMID
    }
    func canBlockAuthor(_ comment: Comment) -> Bool {
        guard let authorMID = authorMID(for: comment) else { return false }
        return currentAccountMID != authorMID
    }
    func likeEntryKey(for comment: Comment) -> CommentLikeEntryKey? {
        guard comment.rpid > 0 else { return nil }
        return CommentLikeEntryKey(
            accountScope: currentAccountMID.map(String.init) ?? "guest", oid: target.oid, type: target.type,
            rpid: comment.rpid)
    }
    func isDisliked(_ comment: Comment) -> Bool {
        CommentLikeStateStore.shared.isDisliked(for: likeEntryKey(for: comment))
    }
    func toggleDislike(_ comment: Comment) async {
        guard let key = likeEntryKey(for: comment) else { return }
        guard isLoggedIn else {
            onToast("请先登录互动账号")
            return
        }
        let targetDisliked = !CommentLikeStateStore.shared.isDisliked(for: key)
        CommentLikeStateStore.shared.setDisliked(targetDisliked, for: key, comment: comment)
        do {
            try await api.setCommentDislike(
                oid: target.oid, type: target.type, rpid: comment.rpid, disliked: targetDisliked,
                referer: target.referer)
            Haptics.light()
            onToast(targetDisliked ? "已点踩" : "已取消点踩")
        } catch {
            CommentLikeStateStore.shared.setDisliked(!targetDisliked, for: key, comment: nil)
            onToast(error.localizedDescription)
        }
    }
    func togglePin(_ comment: Comment) async {
        guard canPin(comment) else { return }
        let targetPinned = !comment.isPinned
        do {
            try await api.setCommentPinned(
                oid: target.oid, type: target.type, rpid: comment.rpid, pinned: targetPinned, referer: target.referer)
            onPinLocal(comment, targetPinned)
            Haptics.success()
            onToast(targetPinned ? "已设为置顶评论" : "已取消置顶")
        } catch { onToast(error.localizedDescription) }
    }
    func deleteComment(_ comment: Comment) async {
        guard canDelete(comment) else { return }
        do {
            try await api.deleteComment(oid: target.oid, type: target.type, rpid: comment.rpid, referer: target.referer)
            onDeleteLocal(comment)
            Haptics.success()
            onToast("已删除评论")
        } catch { onToast(error.localizedDescription) }
    }
    func blockAuthor(of comment: Comment) async {
        guard let mid = authorMID(for: comment) else { return }
        let mid64 = Int64(mid)
        do {
            if api.sessionStore.isLoggedIn { try await api.blockUploader(mid: mid) }
            api.libraryStore.addBlockedCommentAuthorMID(mid64)
            onBlockAuthorLocal(mid64)
            Haptics.success()
            onToast("已屏蔽该用户的评论")
        } catch { onToast(error.localizedDescription) }
    }
    func reportComment(_ comment: Comment, reasonType: Int, reasonDesc: String?, addToBlacklist: Bool) async throws {
        guard isLoggedIn else { throw BiliAPIError.missingSESSDATA }
        try await api.reportComment(
            oid: target.oid, type: target.type, rpid: comment.rpid, reasonType: reasonType, reasonDesc: reasonDesc,
            addToBlacklist: addToBlacklist, referer: target.referer)
        if addToBlacklist, let mid = authorMID(for: comment) {
            let mid64 = Int64(mid)
            api.libraryStore.addBlockedCommentAuthorMID(mid64)
            onBlockAuthorLocal(mid64)
        }
        onDeleteLocal(comment)
        Haptics.success()
        onToast("举报已提交")
    }
}

struct CommentFreeCopyPayload: Identifiable {
    let id = UUID()
    let text: String
}

struct CommentModerationTargetPayload: Identifiable {
    let id = UUID()
    let comment: Comment
    let context: CommentModerationContext
}

enum CommentActionModalRoute: Identifiable {
    case freeCopy(CommentFreeCopyPayload)
    case emotePreview(BiliEmotePreviewItem)
    case shareCard(CommentShareCardPayload)
    case report(CommentModerationTargetPayload)
    var id: String {
        switch self {
        case .freeCopy(let payload): "freeCopy-\(payload.id.uuidString)"
        case .emotePreview(let item): "emote-\(item.id)"
        case .shareCard(let payload): "shareCard-\(payload.id.uuidString)"
        case .report(let target): "report-\(target.id.uuidString)"
        }
    }
}

@MainActor final class CommentActionCoordinator: ObservableObject {
    @Published var activeModal: CommentActionModalRoute?
    @Published var deleteTarget: CommentModerationTargetPayload?
    @Published var blockTarget: CommentModerationTargetPayload?
    @Published var toastMessage: String?
    private var toastTask: Task<Void, Never>?
    func presentFreeCopy(text: String) { activeModal = .freeCopy(CommentFreeCopyPayload(text: text)) }
    func presentEmotePreview(_ item: BiliEmotePreviewItem) { activeModal = .emotePreview(item) }
    func presentShareCard(_ payload: CommentShareCardPayload) { activeModal = .shareCard(payload) }
    func requestDelete(_ comment: Comment, context: CommentModerationContext) {
        deleteTarget = CommentModerationTargetPayload(comment: comment, context: context)
    }
    func requestBlock(_ comment: Comment, context: CommentModerationContext) {
        blockTarget = CommentModerationTargetPayload(comment: comment, context: context)
    }
    func requestReport(_ comment: Comment, context: CommentModerationContext) {
        activeModal = .report(CommentModerationTargetPayload(comment: comment, context: context))
    }
    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        AccessibilityNotification.Announcement(message).post()
        let durationMilliseconds =
            (UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning) ? 5_000 : 2_200
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(durationMilliseconds))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
            self?.toastTask = nil
        }
    }
}

struct CommentActionModalsModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.colorScheme) private var inheritedColorScheme
    @ObservedObject var coordinator: CommentActionCoordinator
    let libraryStore: LibraryStore
    var forcedColorScheme: ColorScheme? = nil
    let onToast: ((String) -> Void)?
    func body(content: Content) -> some View {
        let resolvedScheme = forcedColorScheme ?? AppSheetAppearancePolicy.resolvedColorScheme(
            appearanceMode: libraryStore.appearanceMode,
            appContentColorScheme: appContentColorScheme,
            inheritedColorScheme: inheritedColorScheme
        )
        content.environment(\.commentActionCoordinator, coordinator).environment(
            \.commentEmoteTapHandler,
            .init { item in coordinator.presentEmotePreview(item) }
        ).sheet(item: $coordinator.activeModal) { route in
            Group {
                switch route {
                case .freeCopy(let payload):
                    CommentFreeCopySheet(text: payload.text, libraryStore: libraryStore, onToast: notifyToast)
                case .emotePreview(let item):
                    CommentEmotePreviewSheet(item: item, onToast: notifyToast)
                case .shareCard(let payload):
                    CommentShareCardSheet(payload: payload, onToast: notifyToast)
                case .report(let target):
                    CommentReportSheet(comment: target.comment, context: target.context)
                }
            }
            .appSynchronizedSheetAppearance(colorScheme: resolvedScheme)
        }.confirmationDialog(
            "确认删除这条评论？",
            isPresented: Binding(
                get: { coordinator.deleteTarget != nil }, set: { if !$0 { coordinator.deleteTarget = nil } }),
            titleVisibility: .visible
        ) {
            if let target = coordinator.deleteTarget {
                Button("删除评论", role: .destructive) {
                    coordinator.deleteTarget = nil
                    Task { await target.context.deleteComment(target.comment) }
                }
            }
            Button("取消", role: .cancel) { coordinator.deleteTarget = nil }
        } message: {
            if let message = coordinator.deleteTarget?.comment.content?.message { Text(message) }
        }.confirmationDialog(
            "屏蔽「\(coordinator.blockTarget?.comment.member?.uname ?? "该用户")」？",
            isPresented: Binding(
                get: { coordinator.blockTarget != nil }, set: { if !$0 { coordinator.blockTarget = nil } }),
            titleVisibility: .visible
        ) {
            if let target = coordinator.blockTarget {
                Button("屏蔽该用户", role: .destructive) {
                    coordinator.blockTarget = nil
                    Task { await target.context.blockAuthor(of: target.comment) }
                }
            }
            Button("取消", role: .cancel) { coordinator.blockTarget = nil }
        } message: {
            Text("屏蔽后将隐藏该用户发布的评论（已登录时同步加入 Bilibili 账号黑名单）。")
        }.overlay(alignment: .top) {
            if let toastMessage = coordinator.toastMessage {
                Text(toastMessage).font(.footnote.weight(.medium)).foregroundStyle(.primary).padding(.horizontal, 14)
                    .padding(.vertical, 8).biliGlassEffect(interactive: false, in: Capsule()).padding(.top, 16)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }.animation(reduceMotion ? nil : .snappy(duration: 0.22), value: coordinator.toastMessage)
    }
    private func notifyToast(_ message: String) {
        if let onToast { onToast(message) } else { coordinator.showToast(message) }
    }
}

nonisolated enum CommentFreeCopyLayoutPolicy {
    static func usesStackedActionLayout(isAccessibilitySize: Bool) -> Bool {
        isAccessibilitySize
    }
    static func validationError(candidate: String, existingKeywords: [String]) -> String? {
        KeywordFilterInputValidationPolicy.validationError(
            draft: candidate, existing: existingKeywords, allowsRegex: true)
    }
}

private struct CommentFreeCopySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let text: String
    let libraryStore: LibraryStore
    let onToast: (String) -> Void
    @State private var selectedText = ""
    @State private var keywordDraft = ""
    private var usesStackedLayout: Bool {
        CommentFreeCopyLayoutPolicy.usesStackedActionLayout(isAccessibilitySize: dynamicTypeSize.isAccessibilitySize)
    }
    private var keywordValidationError: String? {
        CommentFreeCopyLayoutPolicy.validationError(
            candidate: resolvedKeywordCandidate, existingKeywords: libraryStore.blockedCommentKeywords)
    }
    private var canAddKeyword: Bool {
        !resolvedKeywordCandidate.isEmpty && keywordValidationError == nil
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("可长按拖动选区精准复制片段，或直接添加到评论过滤词。").font(.footnote).foregroundStyle(.secondary)
                    SelectableCommentTextView(text: text, selectedText: $selectedText).frame(minHeight: 140, maxHeight: 260)
                        .padding(12).background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(
                                Color(.secondarySystemGroupedBackground)))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("加入评论屏蔽词").font(.subheadline.weight(.semibold))
                        if usesStackedLayout {
                            VStack(alignment: .leading, spacing: 10) {
                                keywordInputField
                                addKeywordButton(expandsHorizontally: true)
                            }
                        } else {
                            HStack(spacing: 8) {
                                keywordInputField
                                addKeywordButton(expandsHorizontally: false)
                            }
                        }
                        if let keywordValidationError {
                            Label(keywordValidationError, systemImage: "exclamationmark.circle").font(.caption)
                                .foregroundStyle(.red)
                        }
                        if !trimmedSelectedText.isEmpty {
                            Button {
                                keywordDraft = trimmedSelectedText
                            } label: {
                                Label("填入当前选中文字：「\(trimmedSelectedText)」", systemImage: "text.cursor").font(.caption)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                            }.buttonStyle(.borderless).tint(appTintColor).frame(minHeight: 36, alignment: .leading)
                        }
                    }
                    if usesStackedLayout {
                        VStack(spacing: 10) { copyActionButtons }
                    } else {
                        HStack(spacing: 12) { copyActionButtons }
                    }
                }.padding(16)
            }.softTopScrollEdgeContainer().appNativeSheetRootChrome(title: "自由选择与过滤") {
                dismiss()
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
    }
    private var keywordInputField: some View {
        TextField("输入关键词或 /正则表达式/", text: $keywordDraft).textFieldStyle(.roundedBorder)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
    }
    private func addKeywordButton(expandsHorizontally: Bool) -> some View {
        Button {
            let candidate = resolvedKeywordCandidate
            guard canAddKeyword else { return }
            libraryStore.addBlockedCommentKeyword(candidate)
            Haptics.success()
            onToast("已加入评论屏蔽词：\(candidate)")
            dismiss()
        } label: {
            Text("加入屏蔽").frame(maxWidth: expandsHorizontally ? .infinity : nil, minHeight: 30)
        }.buttonStyle(.borderedProminent).tint(appTintFillColor).controlSize(.regular)
            .frame(minHeight: 44).disabled(!canAddKeyword)
    }
    @ViewBuilder private var copyActionButtons: some View {
        if !trimmedSelectedText.isEmpty {
            Button {
                CommentCopyAction.copy(trimmedSelectedText)
                Haptics.success()
                onToast("已复制选中内容")
                dismiss()
            } label: {
                Label("复制选中", systemImage: "doc.on.doc").frame(maxWidth: .infinity, minHeight: 30)
            }.buttonStyle(.bordered).frame(minHeight: 44)
        }
        Button {
            CommentCopyAction.copy(text)
            Haptics.success()
            onToast("已复制全文")
            dismiss()
        } label: {
            Label("复制全文", systemImage: "doc.on.doc.fill").frame(maxWidth: .infinity, minHeight: 30)
        }.buttonStyle(.bordered).frame(minHeight: 44)
    }
    private var trimmedSelectedText: String { selectedText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var resolvedKeywordCandidate: String {
        let draft = keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return draft.isEmpty ? trimmedSelectedText : draft
    }
}

private struct SelectableCommentTextView: UIViewRepresentable {
    let text: String
    @Binding var selectedText: String
    func makeCoordinator() -> Coordinator { Coordinator(selectedText: $selectedText) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.font = .preferredFont(forTextStyle: .body)
        view.textColor = .label
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.text = text
        return view
    }
    func updateUIView(_ uiView: UITextView, context: Context) { if uiView.text != text { uiView.text = text } }
    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var selectedText: String
        init(selectedText: Binding<String>) { _selectedText = selectedText }
        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            guard range.location != NSNotFound, range.length > 0, let nsText = textView.text as NSString?,
                NSMaxRange(range) <= nsText.length
            else {
                if !selectedText.isEmpty { selectedText = "" }
                return
            }
            let substring = nsText.substring(with: range)
            if selectedText != substring { selectedText = substring }
        }
    }
}

private struct CommentReportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    let comment: Comment
    let context: CommentModerationContext
    @State private var selectedReason: CommentReportReason?
    @State private var detailText = ""
    @State private var addToBlacklist = true
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill").font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                ForEach(CommentReportCategory.allCategories) { category in
                    Section(category.title) {
                        ForEach(category.reasons) { reason in
                            let isSelected = selectedReason?.id == reason.id
                            Button {
                                selectedReason = reason
                                errorMessage = nil
                            } label: {
                                HStack {
                                    Text(reason.requiresDetail ? "\(reason.title)（需填写说明）" : reason.title)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark").foregroundStyle(appTintColor).fontWeight(
                                            .semibold
                                        ).accessibilityHidden(true)
                                    }
                                }.contentShape(Rectangle())
                            }.accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
                if let selectedReason {
                    Section(selectedReason.requiresDetail ? "补充说明（必填）" : "补充说明（可选）") {
                        TextField("补充举报详情", text: $detailText, axis: .vertical).lineLimit(2...4)
                    }
                }
                Section { Toggle("举报后同时拉黑该用户", isOn: $addToBlacklist).tint(appTintColor) }
            }.navigationTitle("举报评论").navigationBarTitleDisplayMode(.inline).softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false).toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("取消") { dismiss() }.tint(.primary).foregroundStyle(.primary)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            submit()
                        } label: {
                            if isSubmitting {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("提交中")
                                }
                            } else {
                                Text("提交")
                            }
                        }.buttonStyle(.borderedProminent).tint(appTintFillColor).disabled(!canSubmit || isSubmitting)
                            .accessibilityIdentifier("comment.report.submit")
                    }
                }.toolbarVisibility(.hidden, for: .bottomBar)
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
    }
    private var canSubmit: Bool {
        guard let selectedReason else { return false }
        if selectedReason.requiresDetail { return !detailText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return true
    }
    private func submit() {
        guard let selectedReason, canSubmit, !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        let trimmedDetail = detailText.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                try await context.reportComment(
                    comment, reasonType: selectedReason.id, reasonDesc: trimmedDetail.isEmpty ? nil : trimmedDetail,
                    addToBlacklist: addToBlacklist)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                AccessibilityNotification.Announcement("举报提交失败：\(error.localizedDescription)").post()
                isSubmitting = false
            }
        }
    }
}
