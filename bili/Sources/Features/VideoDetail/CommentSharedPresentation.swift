import Combine
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

typealias CommentRowDisplayModel = VideoDetailCommentDisplayModel

extension EnvironmentValues {
    @Entry var commentContentOwnerMID: Int? = nil
    @Entry var commentLikeTarget: CommentLikeTarget? = nil
    @Entry var commentModerationContext: CommentModerationContext? = nil
    @Entry var commentActionCoordinator: CommentActionCoordinator? = nil
    @Entry var commentReplyChainProvider: (@MainActor (Comment) -> [Comment])? = nil
    @Entry var commentInlineReplyExpandThreshold: Int = CommentInlineReplyExpandPolicy.defaultThreshold
    @Entry var videoCommentReplyComposerAction: ((Comment) -> Void)? = nil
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
    static let saveCommentShareCardTitle = "生成评论分享卡"
    static let saveThreadShareCardTitle = "生成对话链分享卡"
    static let saveCommentShareCardSymbol = "photo.badge.arrow.down"
    static let saveThreadShareCardSymbol = "rectangle.stack"
}

private struct CommentActionsMenu: ViewModifier {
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
    fileprivate var commentCopyText: String? {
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

private struct CommentActionModalsModifier: ViewModifier {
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
        content.environment(\.commentActionCoordinator, coordinator).environment(\.commentEmoteTapHandler) { item in
            coordinator.presentEmotePreview(item)
        }.sheet(item: $coordinator.activeModal) { route in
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
            }.appNativeSheetRootChrome(title: "自由选择与过滤") {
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

private struct CommentOwnerProfileRoute: Identifiable {
    let owner: VideoOwner
    var id: Int { owner.mid }
}

struct CommentOwnerProfileNavigationContainer<Content: View>: View {
    @Environment(\.commentSheetToolbarConfiguration) private var toolbarConfiguration
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    @State private var profileRoute: CommentOwnerProfileRoute?
    var title: String = "评论"
    @ViewBuilder let content: () -> Content
    init(title: String = "评论", @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }
    var body: some View {
        NavigationStack {
            let page = commentContent
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        AppSheetCloseButton(action: toolbarConfiguration.onDismiss, accessibilityLabel: "关闭")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("刷新", systemImage: "arrow.clockwise", action: toolbarConfiguration.onRefresh)
                            .tint(.primary)
                            .accessibilityLabel("刷新评论")
                    }
                }
                .toolbarVisibility(.hidden, for: .bottomBar)
                .applyManagedStackedBelowVideoDetents()
            if usesSplitCommentsTopBarChrome {
                page.ignoresSafeArea(.container, edges: .trailing)
            } else {
                page
            }
        }
        .commentOwnerProfileSheet(route: $profileRoute)
    }
    private var commentContent: some View {
        content().commentChildRouteEnvironment(openProfile: openProfile, fallbackOpenURL: openAppURL)
    }
    private func openProfile(_ owner: VideoOwner) {
        if owner.mid > 0 { profileRoute = CommentOwnerProfileRoute(owner: owner) }
    }
}

struct CommentThreadNavigationContainer<Destination: Hashable, RootContent: View, DestinationContent: View>: View {
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    @Binding var path: [Destination]
    var rootTitle: String = "评论回复"
    var destinationTitle: String = "查看对话"
    let onDismiss: () -> Void
    let onRefreshRoot: () -> Void
    let onRefreshDestination: (Destination) -> Void
    @ViewBuilder let rootContent: () -> RootContent
    @ViewBuilder let destinationContent: (Destination) -> DestinationContent
    @State private var profileRoute: CommentOwnerProfileRoute?
    var body: some View {
        NavigationStack(path: $path) {
            wrappedContent(rootContent())
                .navigationTitle(rootTitle)
                .navigationBarTitleDisplayMode(.inline)
                .softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        AppSheetCloseButton(action: onDismiss, accessibilityLabel: "关闭")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("刷新", systemImage: "arrow.clockwise", action: onRefreshRoot)
                            .tint(.primary)
                            .accessibilityLabel("刷新评论")
                    }
                }
                .toolbarVisibility(.hidden, for: .bottomBar)
                .applyManagedStackedBelowVideoDetents()
                .navigationDestination(for: Destination.self) { destination in
                    wrappedContent(destinationContent(destination))
                        .navigationTitle(destinationTitle)
                        .navigationBarTitleDisplayMode(.inline)
                        .navigationBarBackButtonHidden(true)
                        .softTopScrollEdgeContainer()
                        .nativeBottomScrollEdgeBlur(isEnabled: false)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                AppSheetBackButton {
                                    if !path.isEmpty { _ = path.popLast() }
                                }
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("刷新", systemImage: "arrow.clockwise") {
                                    onRefreshDestination(destination)
                                }
                                .tint(.primary)
                                .accessibilityLabel("刷新对话")
                            }
                        }
                        .toolbarVisibility(.hidden, for: .bottomBar)
                        .applyManagedStackedBelowVideoDetents()
                }
        }
        .commentOwnerProfileSheet(route: $profileRoute)
    }
    @ViewBuilder
    private func wrappedContent<Page: View>(_ page: Page) -> some View {
        let base = page.commentChildRouteEnvironment(openProfile: openProfile, fallbackOpenURL: openAppURL)
        if usesSplitCommentsTopBarChrome {
            base.ignoresSafeArea(.container, edges: .trailing)
        } else {
            base
        }
    }
    private func openProfile(_ owner: VideoOwner) {
        if owner.mid > 0 { profileRoute = CommentOwnerProfileRoute(owner: owner) }
    }
}

nonisolated enum CommentInlineReplyExpandPolicy {
    static let maximumEmbeddedPreviewCount = 3
    static let supportedThresholds = [1, 2, 3]
    static let defaultThreshold = 2
    struct Resolution: Equatable {
        let visibleReplies: [Comment]
        let isFullyExpandedInline, showsReplyCountAction: Bool
    }
    static func normalizedThreshold(_ value: Int?) -> Int {
        guard let value, supportedThresholds.contains(value) else { return defaultThreshold }
        return value
    }
    static func resolve(embeddedReplies: [Comment], visibleReplyCount: Int, threshold: Int) -> Resolution {
        let previewLimit = normalizedThreshold(threshold)
        let clampedCount = max(visibleReplyCount, 0)
        let visibleReplies = Array(embeddedReplies.prefix(previewLimit))
        let isFullyExpandedInline =
            clampedCount > 0 && clampedCount <= previewLimit && !embeddedReplies.isEmpty
            && embeddedReplies.count >= clampedCount
        return Resolution(
            visibleReplies: visibleReplies, isFullyExpandedInline: isFullyExpandedInline,
            showsReplyCountAction: !isFullyExpandedInline && clampedCount > 0)
    }
    static func needsPreviewHydration(embeddedReplyCount: Int, visibleReplyCount: Int, threshold: Int) -> Bool {
        let targetCount = min(normalizedThreshold(threshold), max(visibleReplyCount, 0))
        return targetCount > 0 && embeddedReplyCount < targetCount
    }
}

@MainActor final class CommentReplyPreviewHydrator {
    let maxConcurrent: Int
    let maxQueuedCount: Int
    let minRequestInterval: Duration
    private var generation: Int = 0
    private var attemptedIDs: Set<Int> = []
    private var pendingQueue: [(id: Int, work: @MainActor () async -> Void)] = []
    private var activeTasks: [Int: Task<Void, Never>] = [:]
    private var lastLaunchInstant: ContinuousClock.Instant?
    init(maxConcurrent: Int = 2, maxQueuedCount: Int = 8, minRequestInterval: Duration = .milliseconds(120)) {
        self.maxConcurrent = max(1, maxConcurrent)
        self.maxQueuedCount = max(1, maxQueuedCount)
        self.minRequestInterval = minRequestInterval
    }
    deinit { for task in activeTasks.values { task.cancel() } }
    func enqueue(rootID: Int, work: @escaping @MainActor () async -> Void) {
        guard rootID > 0, !attemptedIDs.contains(rootID) else { return }
        if pendingQueue.count >= maxQueuedCount {
            let dropped = pendingQueue.removeFirst()
            attemptedIDs.remove(dropped.id)
        }
        attemptedIDs.insert(rootID)
        pendingQueue.append((id: rootID, work: work))
        drainIfNeeded()
    }
    func reset() {
        generation &+= 1
        for task in activeTasks.values { task.cancel() }
        activeTasks.removeAll()
        pendingQueue.removeAll()
        attemptedIDs.removeAll()
        lastLaunchInstant = nil
    }
    private func drainIfNeeded() {
        let clock = ContinuousClock()
        while activeTasks.count < maxConcurrent, !pendingQueue.isEmpty {
            let entry = pendingQueue.removeFirst()
            let currentGeneration = generation
            let now = clock.now
            let delay: Duration
            if let lastLaunchInstant {
                let earliestNext = lastLaunchInstant + minRequestInterval
                delay = earliestNext > now ? (earliestNext - now) : .zero
            } else {
                delay = .zero
            }
            lastLaunchInstant = now + delay
            activeTasks[entry.id] = Task { @MainActor [weak self] in
                defer {
                    if let self, self.generation == currentGeneration {
                        self.activeTasks[entry.id] = nil
                        self.drainIfNeeded()
                    }
                }
                if delay > .zero { try? await Task.sleep(for: delay) }
                guard let self, self.generation == currentGeneration, !Task.isCancelled else { return }
                await entry.work()
            }
        }
    }
}

nonisolated enum CommentReplyPreviewContainerMetrics {
    static let cornerRadius: CGFloat = 12
    static let horizontalPadding: CGFloat = 11
    static let verticalPadding: CGFloat = 8
    static let minimumHitHeight: CGFloat = 44
}

struct CommentReplyPreviewContainer<Content: View>: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let replyCount: Int
    let isUpReplied, showsPreview, showsReplyCountAction: Bool
    let showReplies: (() -> Void)?
    let content: Content
    init(
        replyCount: Int, isUpReplied: Bool = false, showsPreview: Bool, showsReplyCountAction: Bool = true,
        showReplies: (() -> Void)? = nil, @ViewBuilder content: () -> Content
    ) {
        self.replyCount = replyCount
        self.isUpReplied = isUpReplied
        self.showsPreview = showsPreview
        self.showsReplyCountAction = showsReplyCountAction
        self.showReplies = showReplies
        self.content = content()
    }
    var body: some View {
        let shape = RoundedRectangle(
            cornerRadius: CommentReplyPreviewContainerMetrics.cornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: showsPreview && showsReplyCountAction ? 4 : 0) {
            if showsPreview {
                VStack(alignment: .leading, spacing: 4) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if showsReplyCountAction { replyCountAction }
        }
        .padding(.horizontal, CommentReplyPreviewContainerMetrics.horizontalPadding)
        .padding(.top, showsPreview ? CommentReplyPreviewContainerMetrics.verticalPadding : 2)
        .padding(.bottom, showsReplyCountAction ? 3 : CommentReplyPreviewContainerMetrics.verticalPadding)
        .background(Color(uiColor: .secondarySystemFill).opacity(0.62), in: shape)
        .contentShape(shape)
    }
    @ViewBuilder private var replyCountAction: some View {
        let actionColor = isUpReplied ? appTintColor : CommentPalette.replyAction
        let label = CommentInlineActionLabel(
            title: replyCountTitle,
            systemImage: "bubble.left.and.bubble.right",
            showsTrailingChevron: true,
            fillsMaxWidth: true
        ).foregroundStyle(actionColor)
        if let showReplies {
            Button(action: showReplies) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
    private var replyCountTitle: String { Self.replyCountTitle(replyCount: replyCount, isUpReplied: isUpReplied) }
    nonisolated static func replyCountTitle(replyCount: Int, isUpReplied: Bool) -> String {
        if isUpReplied { return replyCount > 1 ? "UP主等人 · 共 \(replyCount) 条回复" : "UP主 · 共 1 条回复" }
        return "共 \(replyCount) 条回复"
    }
}

struct CommentInlineActionLabel: View {
    static let minimumHitHeight: CGFloat = 44
    let title, systemImage: String
    var showsTrailingChevron = false
    var fillsMaxWidth = false
    var body: some View {
        HStack(spacing: 4) {
            Label(title, systemImage: systemImage)
                .font(.footnote.weight(.medium))
                .monospacedDigit()
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .minimumScaleFactor(0.86)
            if showsTrailingChevron {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            if fillsMaxWidth {
                Spacer(minLength: 4)
            }
        }
        .frame(maxWidth: fillsMaxWidth ? .infinity : nil, minHeight: 34, alignment: .leading)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .padding(.vertical, -5)
    }
}

nonisolated enum CommentTreePlaceholderReason: Equatable, Hashable, Sendable {
    case deleted
    case blocked
    var localizedTitle: String {
        switch self {
        case .deleted: return "原评论已删除"
        case .blocked: return "原评论已屏蔽"
        }
    }
}

nonisolated struct CommentReplyTreeNode: Identifiable, Equatable, Sendable {
    let id: Int
    let comment: Comment
    let depth: Int
    let parentID: Int?
    let placeholderReason: CommentTreePlaceholderReason?
    let hasChildren: Bool
    let collapsedChildCount: Int
}

nonisolated enum CommentReplyTreeBuilder {
    static func buildVisibleNodes(
        replies: [Comment], rootID: Int, collapsedNodeIDs: Set<Int> = [], blockedMIDs: Set<Int> = []
    ) -> [CommentReplyTreeNode] {
        guard !replies.isEmpty else { return [] }
        var byID: [Int: Comment] = [:]
        var orderedUnique: [Comment] = []
        for reply in replies {
            guard reply.rpid > 0, reply.rpid != rootID, byID[reply.rpid] == nil else { continue }
            byID[reply.rpid] = reply
            orderedUnique.append(reply)
        }
        var childrenByParent: [Int: [Comment]] = [:]
        var placeholders: [Int: CommentTreePlaceholderReason] = [:]
        for reply in orderedUnique {
            let directParent: Int = {
                guard let pid = reply.parentID, pid > 0 else { return rootID }
                return pid
            }()
            childrenByParent[directParent, default: []].append(reply)
            if let dialogID = reply.dialogID, dialogID > 0, dialogID != reply.rpid, dialogID != rootID,
                byID[dialogID] == nil, placeholders[dialogID] == nil
            {
                placeholders[dialogID] = .deleted
            }
            if directParent != rootID, byID[directParent] == nil, placeholders[directParent] == nil {
                placeholders[directParent] = .deleted
            }
        }
        for (missingID, reason) in placeholders.sorted(by: { $0.key < $1.key }) {
            let children = childrenByParent[missingID] ?? []
            guard !children.isEmpty else { continue }
            let synthesized = synthesizePlaceholder(id: missingID, rootID: rootID, children: children, byID: byID)
            byID[missingID] = synthesized
            let attachParent = synthesized.parentID ?? rootID
            childrenByParent[attachParent, default: []].append(synthesized)
            if let rawMID = synthesized.member?.mid, let mid = Int(rawMID), blockedMIDs.contains(mid) {
                placeholders[missingID] = .blocked
            } else {
                placeholders[missingID] = reason
            }
        }
        for key in childrenByParent.keys {
            childrenByParent[key]?.sort { lhs, rhs in
                let lhsTime = lhs.ctime ?? 0
                let rhsTime = rhs.ctime ?? 0
                if lhsTime != rhsTime { return lhsTime < rhsTime }
                return lhs.rpid < rhs.rpid
            }
        }
        func countDescendants(of nodeID: Int, visited: inout Set<Int>) -> Int {
            guard let children = childrenByParent[nodeID], !children.isEmpty else { return 0 }
            var total = 0
            for child in children where visited.insert(child.rpid).inserted {
                total += 1 + countDescendants(of: child.rpid, visited: &visited)
            }
            return total
        }
        var result: [CommentReplyTreeNode] = []
        var visited: Set<Int> = []
        var hiddenByCollapse: Set<Int> = []
        func walk(comment: Comment, depth: Int, parentID: Int?) {
            guard visited.insert(comment.rpid).inserted else { return }
            let children = childrenByParent[comment.rpid] ?? []
            let isCollapsed = !children.isEmpty && collapsedNodeIDs.contains(comment.rpid)
            let collapsedCount: Int
            if isCollapsed {
                var descendantVisited = visited
                collapsedCount = countDescendants(of: comment.rpid, visited: &descendantVisited)
                hiddenByCollapse.formUnion(descendantVisited)
            } else {
                collapsedCount = 0
            }
            result.append(
                CommentReplyTreeNode(
                    id: comment.rpid, comment: comment, depth: depth, parentID: parentID,
                    placeholderReason: placeholders[comment.rpid], hasChildren: !children.isEmpty,
                    collapsedChildCount: collapsedCount))
            guard !isCollapsed else { return }
            for child in children { walk(comment: child, depth: depth + 1, parentID: comment.rpid) }
        }
        for rootChild in childrenByParent[rootID] ?? [] { walk(comment: rootChild, depth: 0, parentID: nil) }
        for reply in orderedUnique where !visited.contains(reply.rpid) && !hiddenByCollapse.contains(reply.rpid) {
            walk(comment: reply, depth: 0, parentID: nil)
        }
        return result
    }
    static func replyChain(endingAt target: Comment, in replies: [Comment], rootComment: Comment) -> [Comment] {
        guard target.rpid != rootComment.rpid else { return [rootComment] }
        var byID: [Int: Comment] = [rootComment.rpid: rootComment]
        for reply in replies where reply.rpid > 0 { byID[reply.rpid] = reply }
        var chain: [Comment] = [target]
        var seen: Set<Int> = [target.rpid]
        var currentParentID = target.parentID
        var steps = 0
        while let pid = currentParentID, pid > 0, steps < 256 {
            steps += 1
            if pid == rootComment.rpid { break }
            guard seen.insert(pid).inserted, let parent = byID[pid] else { break }
            chain.append(parent)
            currentParentID = parent.parentID
        }
        if !seen.contains(rootComment.rpid) { chain.append(rootComment) }
        return chain.reversed()
    }
    private static func synthesizePlaceholder(id: Int, rootID: Int, children: [Comment], byID: [Int: Comment])
        -> Comment
    {
        let minTime = children.compactMap(\.ctime).min() ?? 0
        var targetName: String?
        var targetMID: Int?
        var anchorID: Int?
        for child in children {
            if let mention = child.content?.mentions.first {
                targetName = mention.name
                targetMID = mention.mid
            } else if let message = child.content?.message, let extracted = extractReplyMentionName(from: message) {
                targetName = extracted
            }
            if let dialogID = child.dialogID, dialogID > 0, dialogID != id, byID[dialogID] != nil {
                anchorID = dialogID
            }
            if targetName != nil, anchorID != nil { break }
        }
        let member = targetName.map { CommentMember(mid: targetMID.map(String.init), uname: $0, avatar: nil) }
        return Comment(
            rpid: id, rootID: rootID, parentID: anchorID ?? rootID, dialogID: anchorID ?? id, member: member,
            content: CommentContent(message: nil), ctime: minTime)
    }
    private static func extractReplyMentionName(from message: String) -> String? {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("回复"), let atIndex = trimmed.firstIndex(of: "@") else { return nil }
        let afterAt = trimmed[trimmed.index(after: atIndex)...]
        guard let end = afterAt.firstIndex(where: { $0 == ":" || $0 == "：" || $0.isWhitespace }) else { return nil }
        let candidate = String(afterAt[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? nil : candidate
    }
}

@MainActor final class CommentReplyTreeCoordinator: ObservableObject {
    @Published var isTreeMode: Bool
    @Published var collapsedNodeIDs: Set<Int> = []
    @Published var isLoadingAllForTree = false
    @Published var loadProgress: Double = 0
    @Published var showLoadAllConfirmation = false
    @Published var focusedNodeID: Int?
    @Published var focusScrollRevision = 0
    private var loadTask: Task<Void, Never>?
    private struct VisibleNodesCache {
        let rootID: Int
        let replies: [Comment]
        let collapsedNodeIDs: Set<Int>
        let blockedMIDs: Set<Int>
        let nodes: [CommentReplyTreeNode]
    }
    private var visibleNodesCache: VisibleNodesCache?
    private(set) var cachedTreeBuildCount = 0
    init(initialMode: CommentReplySheetViewMode = .linear) { self.isTreeMode = (initialMode == .tree) }
    deinit { loadTask?.cancel() }
    func toggleTreeModeTapped(
        totalCount: Int,
        stateProvider: @escaping @MainActor () -> (loadedCount: Int, hasMore: Bool, hasFoldCard: Bool, isFailed: Bool),
        loadMore: @escaping @MainActor () async -> Void, loadFolded: @escaping @MainActor () async -> Void
    ) {
        if isTreeMode {
            loadTask?.cancel()
            loadTask = nil
            isLoadingAllForTree = false
            isTreeMode = false
            return
        }
        if isLoadingAllForTree { return }
        let state = stateProvider()
        if !state.hasMore && !state.hasFoldCard {
            loadProgress = 1
            isTreeMode = true
            return
        }
        let effectiveTotal = max(totalCount, state.loadedCount)
        let remainingPages = max((effectiveTotal - state.loadedCount + 19) / 20, 1)
        if remainingPages <= 4 {
            startLoadingAllAndEnableTree(
                totalCount: totalCount, stateProvider: stateProvider, loadMore: loadMore, loadFolded: loadFolded)
        } else {
            showLoadAllConfirmation = true
        }
    }
    func enableTreeWithLoadedReplies() {
        loadTask?.cancel()
        loadTask = nil
        isLoadingAllForTree = false
        showLoadAllConfirmation = false
        loadProgress = 1
        isTreeMode = true
    }
    func startLoadingAllAndEnableTree(
        totalCount: Int,
        stateProvider: @escaping @MainActor () -> (loadedCount: Int, hasMore: Bool, hasFoldCard: Bool, isFailed: Bool),
        loadMore: @escaping @MainActor () async -> Void, loadFolded: @escaping @MainActor () async -> Void
    ) {
        guard loadTask == nil else { return }
        showLoadAllConfirmation = false
        isTreeMode = true
        isLoadingAllForTree = true
        loadTask = Task { @MainActor [weak self] in
            defer {
                self?.isLoadingAllForTree = false
                self?.loadTask = nil
            }
            var rounds = 0
            var stagnantRounds = 0
            while !Task.isCancelled && rounds < 50 {
                let state = stateProvider()
                let effectiveTotal = max(totalCount, state.loadedCount, 1)
                self?.loadProgress = min(Double(state.loadedCount) / Double(effectiveTotal), 0.95)
                if !state.hasMore && !state.hasFoldCard { break }
                if state.hasMore { await loadMore() } else if state.hasFoldCard { await loadFolded() }
                let updated = stateProvider()
                if updated.isFailed { break }
                if updated.loadedCount == state.loadedCount && updated.hasMore == state.hasMore
                    && updated.hasFoldCard == state.hasFoldCard
                {
                    stagnantRounds += 1
                    if stagnantRounds >= 2 { break }
                } else {
                    stagnantRounds = 0
                }
                rounds += 1
                try? await Task.sleep(for: .milliseconds(180))
            }
            if !Task.isCancelled { self?.loadProgress = 1 }
        }
    }
    func toggleCollapse(nodeID: Int) {
        if collapsedNodeIDs.contains(nodeID) {
            collapsedNodeIDs.remove(nodeID)
        } else {
            collapsedNodeIDs.insert(nodeID)
        }
    }
    func focusParent(of node: CommentReplyTreeNode) {
        guard let parentID = node.parentID, parentID > 0 else { return }
        focusedNodeID = parentID
        focusScrollRevision &+= 1
    }
    func expandAncestors(of replyID: Int, in replies: [Comment], rootID: Int) {
        guard !collapsedNodeIDs.isEmpty else { return }
        var byID: [Int: Comment] = [:]
        for reply in replies where reply.rpid > 0 { byID[reply.rpid] = reply }
        var current = byID[replyID]?.parentID
        var visited: Set<Int> = [replyID]
        var steps = 0
        while let parentID = current, parentID > 0, parentID != rootID, steps < 256 {
            steps += 1
            guard visited.insert(parentID).inserted else { break }
            collapsedNodeIDs.remove(parentID)
            current = byID[parentID]?.parentID
        }
    }
    func visibleNodes(replies: [Comment], rootID: Int, blockedMIDs: Set<Int>) -> [CommentReplyTreeNode] {
        if let cache = visibleNodesCache,
            cache.rootID == rootID,
            cache.collapsedNodeIDs == collapsedNodeIDs,
            cache.blockedMIDs == blockedMIDs,
            Self.repliesMatch(cache.replies, replies)
        {
            return cache.nodes
        }
        let nodes = CommentReplyTreeBuilder.buildVisibleNodes(
            replies: replies, rootID: rootID, collapsedNodeIDs: collapsedNodeIDs, blockedMIDs: blockedMIDs)
        cachedTreeBuildCount += 1
        visibleNodesCache = VisibleNodesCache(
            rootID: rootID, replies: replies, collapsedNodeIDs: collapsedNodeIDs, blockedMIDs: blockedMIDs,
            nodes: nodes)
        return nodes
    }
    private static func repliesMatch(_ lhs: [Comment], _ rhs: [Comment]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        let sameStorage = lhs.withUnsafeBufferPointer { lhsBuffer in
            rhs.withUnsafeBufferPointer { rhsBuffer in lhsBuffer.baseAddress == rhsBuffer.baseAddress }
        }
        if sameStorage { return true }
        return lhs == rhs
    }
}

nonisolated enum CommentThreadedLayout {
    static let maxVisualDepth = 3
    static func visualDepth(for depth: Int) -> Int { min(max(depth, 0), maxVisualDepth) }
    static func indentWidth(for depth: Int) -> CGFloat {
        let level = visualDepth(for: depth)
        guard level > 0 else { return 0 }
        return 12 + CGFloat(level - 1) * 10
    }
}

struct CommentThreadedNodeRow<RowContent: View>: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let node: CommentReplyTreeNode
    let isCollapsed, isHighlighted: Bool
    var highlightTrigger: Int = 0
    let onToggleCollapse: (() -> Void)?
    let onFocusParent: (() -> Void)?
    @ViewBuilder let content: () -> RowContent
    private var visualDepth: Int { CommentThreadedLayout.visualDepth(for: node.depth) }
    private var indentWidth: CGFloat { CommentThreadedLayout.indentWidth(for: node.depth) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reason = node.placeholderReason { placeholderBanner(reason: reason) } else { content() }
            if node.hasChildren || (node.depth > 0 && onFocusParent != nil) {
                branchControls.padding(
                    .leading,
                    node.depth > 0
                        ? CommentRowMetrics.nestedSubReplyContentLeadingOffset
                        : CommentRowMetrics.subReplyContentLeadingOffset
                ).padding(.top, 2).padding(.bottom, 8)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, indentWidth).overlay(alignment: .leading) {
            if visualDepth > 0 {
                Capsule().fill(isHighlighted ? appTintColor.opacity(0.85) : Color(uiColor: .separator).opacity(0.65))
                    .frame(width: 2).padding(.vertical, 8).padding(.leading, max(indentWidth - 8, 2)).padding(
                        .trailing, 4
                    ).frame(maxHeight: .infinity, alignment: .leading).contentShape(Rectangle()).onTapGesture {
                        if let onToggleCollapse { onToggleCollapse() } else { onFocusParent?() }
                    }
            }
        }.commentHighlightFlash(
            isHighlighted: isHighlighted, tintColor: appTintColor, steadyOpacity: 0.0, trigger: highlightTrigger)
    }
    private var branchControls: some View {
        HStack(spacing: 12) {
            if node.hasChildren, let onToggleCollapse {
                Button(action: onToggleCollapse) {
                    if isCollapsed {
                        Label("展开 \(max(node.collapsedChildCount, 1)) 条回复", systemImage: "chevron.right").font(
                            .caption.weight(.medium)
                        ).monospacedDigit().foregroundStyle(.primary).padding(.horizontal, 10).padding(.vertical, 6)
                            .frame(minHeight: 34)
                            .background(Color(uiColor: .secondarySystemFill), in: Capsule())
                            .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
                    } else {
                        Label("收起", systemImage: "chevron.up").font(.caption2.weight(.medium)).foregroundStyle(
                            CommentPalette.secondaryMeta
                        ).padding(.vertical, 8).padding(.trailing, 6).frame(minHeight: 34)
                            .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
                    }
                }.buttonStyle(.plain)
            }
            if node.depth > 0, let onFocusParent {
                Button(action: onFocusParent) {
                    Label("父评论", systemImage: "arrow.turn.left.up").font(.caption2.weight(.medium)).foregroundStyle(
                        CommentPalette.secondaryMeta
                    ).padding(.vertical, 8).padding(.horizontal, 4).frame(minHeight: 34)
                        .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
                }.buttonStyle(.plain)
            }
        }
    }
    private func placeholderBanner(reason: CommentTreePlaceholderReason) -> some View {
        let authorName = node.comment.member?.uname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack(spacing: 6) {
            Image(systemName: reason == .deleted ? "trash" : "eye.slash").font(.caption2)
            Text(authorName.isEmpty ? reason.localizedTitle : "\(authorName)：\(reason.localizedTitle)").font(.caption)
        }.foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 6).background(
            Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        ).padding(.vertical, 6)
    }
}

@MainActor final class CommentTranslationStore: ObservableObject {
    static let shared = CommentTranslationStore()
    struct Entry: Equatable {
        var translatedContent: CommentContent?
        var showsTranslated, isLoading: Bool
    }
    @Published private var entries: [Int: Entry] = [:]
    let translationToggledPublisher = PassthroughSubject<Int, Never>()
    let entryChangedPublisher = PassthroughSubject<Int, Never>()
    private init() {}
    func entry(for rpid: Int) -> Entry? { entries[rpid] }
    func displayedContent(for comment: Comment) -> CommentContent? {
        guard let entry = entries[comment.rpid], entry.showsTranslated, let translatedContent = entry.translatedContent
        else { return comment.content }
        return translatedContent
    }
    func isShowingTranslation(for rpid: Int) -> Bool { entries[rpid]?.showsTranslated == true }
    func isLoading(for rpid: Int) -> Bool { entries[rpid]?.isLoading == true }
    private func publish(_ entry: Entry, for rpid: Int, toggled: Bool = true) {
        entries[rpid] = entry
        entryChangedPublisher.send(rpid)
        if toggled { translationToggledPublisher.send(rpid) }
    }
    func setCachedTranslation(_ content: CommentContent, for rpid: Int, show: Bool = true) {
        publish(Entry(translatedContent: content, showsTranslated: show, isLoading: false), for: rpid)
    }
    func toggleTranslation(
        for comment: Comment, target: CommentLikeTarget?, api: BiliAPIClient,
        onToast: (@MainActor (String) -> Void)? = nil
    ) async {
        let rpid = comment.rpid
        guard rpid > 0 else { return }
        var existing = entries[rpid] ?? Entry(translatedContent: nil, showsTranslated: false, isLoading: false)
        guard !existing.isLoading else { return }
        if existing.showsTranslated || existing.translatedContent != nil {
            existing.showsTranslated.toggle()
            publish(existing, for: rpid)
            return
        }
        guard let target, !target.oid.isEmpty, target.type > 0 else {
            onToast?("缺少评论上下文，暂无法翻译")
            return
        }
        existing.isLoading = true
        publish(existing, for: rpid, toggled: false)
        do {
            let translated = try await api.translateComment(oid: target.oid, type: target.type, rpid: rpid)
            publish(Entry(translatedContent: translated, showsTranslated: true, isLoading: false), for: rpid)
        } catch {
            entries[rpid]?.isLoading = false
            entryChangedPublisher.send(rpid)
            onToast?("翻译失败：\(error.localizedDescription)")
        }
    }
    func clear() { entries.removeAll() }
}

struct CommentRichMetadataView: View {
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.appThemeTintColor) private var appTintColor
    let comment: Comment
    let displayedContent: CommentContent?
    private var hasVoteOption: Bool {
        guard let voteOption = comment.voteOption else { return false }
        return !voteOption.desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var showsFallbackUpLikedBadge: Bool { comment.isUpLiked && !comment.hasUpLikedCardLabel }
    private var hasCardLabels: Bool { showsFallbackUpLikedBadge || !comment.cardLabels.isEmpty }
    private var embeddedVote: CommentVoteRef? { displayedContent?.vote ?? comment.content?.vote }
    var body: some View {
        if hasVoteOption || hasCardLabels || embeddedVote != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let voteOption = comment.voteOption,
                    !voteOption.desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    voteOptionRow(voteOption)
                }
                if let vote = embeddedVote, !vote.title.isEmpty || vote.id > 0 { voteCardView(vote) }
                if hasCardLabels {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if showsFallbackUpLikedBadge { CommentUpLikedBadge() }
                            ForEach(Array(comment.cardLabels.enumerated()), id: \.offset) { _, label in
                                cardLabelChip(label)
                            }
                        }
                    }
                }
            }.padding(.top, 6)
        }
    }
    @ViewBuilder private func voteOptionRow(_ option: CommentVoteOption) -> some View {
        let (labelText, labelColor): (String, Color) =
            switch option.labelKind {
            case .red: ("红方", .pink)
            case .blue: ("蓝方", .blue)
            case .unspecified, .plain: ("投票", .secondary)
            }
        let content = HStack(spacing: 6) {
            Text(labelText).font(.caption2.weight(.semibold)).foregroundStyle(labelColor).padding(.horizontal, 5)
                .padding(.vertical, 1.5).background(labelColor.opacity(0.12), in: Capsule())
            Text(option.desc).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        if let voteID = option.voteID, voteID > 0,
            let url = URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(voteID)")
        {
            Button {
                openAppURL?(url)
            } label: {
                content.padding(.vertical, 6).frame(minHeight: 34, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).dynamicCommentHitArea(.control)
        } else {
            content
        }
    }
    private func voteCardView(_ vote: CommentVoteRef) -> some View {
        let voteURL =
            vote.id > 0 ? URL(string: "https://t.bilibili.com/vote/h5/index/#/result?vote_id=\(vote.id)") : nil
        return Button {
            if let voteURL { openAppURL?(voteURL) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.fill").font(.caption.weight(.semibold)).foregroundStyle(appTintColor)
                    .frame(width: 28, height: 28).background(
                        appTintColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(vote.title.isEmpty ? "评论投票" : vote.title).font(.caption.weight(.medium)).foregroundStyle(
                        .primary
                    ).lineLimit(1)
                    if let count = vote.count {
                        Text("\(BiliFormatters.compactCount(count)) 人参与").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }.padding(.horizontal, 10).padding(.vertical, 7).background(
                Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }.buttonStyle(.plain).disabled(voteURL == nil).dynamicCommentHitArea(.control)
    }
    @ViewBuilder private func cardLabelChip(_ label: CommentCardLabel) -> some View {
        let chip = Text(label.textContent).font(.caption2.weight(.medium)).foregroundStyle(appTintColor).padding(
            .horizontal, 7
        ).padding(.vertical, 2.5).background(appTintColor.opacity(0.1), in: Capsule())
        if let rawURL = label.jumpURL, let url = URL(string: rawURL.normalizedBiliURL()) {
            Button {
                openAppURL?(url)
            } label: {
                chip.padding(.vertical, 5).frame(minHeight: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).dynamicCommentHitArea(.control)
        } else {
            chip
        }
    }
}

struct CommentTranslatableBodyView: View {
    let comment: Comment
    var font: Font = .subheadline
    var textColor: Color = CommentPalette.bodyText
    var emoteSize: CGFloat = 21
    var leadingName: String? = nil
    var leadingNameColor: Color = CommentPalette.previewAuthorName
    var showsLeadingUPBadge: Bool = false
    var typographyRole: AppTypography.Role? = .commentBody
    var onNonLinkTap: (() -> Void)? = nil
    var onExpand: (() -> Void)? = nil
    nonisolated static func requiresTranslationObserver(canTranslate: Bool) -> Bool { canTranslate }
    var body: some View {
        if Self.requiresTranslationObserver(canTranslate: comment.canTranslate) {
            CommentTranslatableObservedBodyView(
                comment: comment, font: font, textColor: textColor, emoteSize: emoteSize,
                leadingName: leadingName, leadingNameColor: leadingNameColor,
                showsLeadingUPBadge: showsLeadingUPBadge, typographyRole: typographyRole,
                onNonLinkTap: onNonLinkTap, onExpand: onExpand)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                CommentBodyText(
                    content: comment.content, font: font, textColor: textColor, emoteSize: emoteSize,
                    leadingName: leadingName, leadingNameColor: leadingNameColor,
                    showsLeadingUPBadge: showsLeadingUPBadge, typographyRole: typographyRole,
                    onNonLinkTap: onNonLinkTap, onExpand: onExpand)
                CommentRichMetadataView(comment: comment, displayedContent: comment.content)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct CommentTranslatableObservedBodyView: View {
    private let translationStore = CommentTranslationStore.shared
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.commentLikeTarget) private var commentLikeTarget
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.commentActionCoordinator) private var coordinator
    @Environment(\.appThemeTintColor) private var appTintColor
    let comment: Comment
    let font: Font
    let textColor: Color
    let emoteSize: CGFloat
    let leadingName: String?
    let leadingNameColor: Color
    let showsLeadingUPBadge: Bool
    let typographyRole: AppTypography.Role?
    let onNonLinkTap: (() -> Void)?
    let onExpand: (() -> Void)?
    @State private var translationEntry: CommentTranslationStore.Entry?
    private var activeEntry: CommentTranslationStore.Entry? {
        translationEntry ?? translationStore.entry(for: comment.rpid)
    }
    var body: some View {
        let entry = activeEntry
        let displayedContent: CommentContent? = {
            if let entry, entry.showsTranslated, let translated = entry.translatedContent { return translated }
            return comment.content
        }()
        VStack(alignment: .leading, spacing: 0) {
            CommentBodyText(
                content: displayedContent, font: font, textColor: textColor, emoteSize: emoteSize,
                leadingName: leadingName, leadingNameColor: leadingNameColor, showsLeadingUPBadge: showsLeadingUPBadge,
                typographyRole: typographyRole, onNonLinkTap: onNonLinkTap, onExpand: onExpand)
            translationToggleButton(entry: entry).padding(.top, 4)
            CommentRichMetadataView(comment: comment, displayedContent: displayedContent)
        }.frame(maxWidth: .infinity, alignment: .leading).onAppear { translationEntry = translationStore.entry(for: comment.rpid) }.onChange(of: comment.rpid) {
            _, newRPID in translationEntry = translationStore.entry(for: newRPID)
        }.onReceive(translationStore.entryChangedPublisher) { changedID in
            guard changedID == comment.rpid else { return }
            translationEntry = translationStore.entry(for: comment.rpid)
        }
    }
    private func translationToggleButton(entry: CommentTranslationStore.Entry?) -> some View {
        let isTranslated = entry?.showsTranslated == true
        let isLoading = entry?.isLoading == true
        return Button {
            Task {
                await translationStore.toggleTranslation(
                    for: comment, target: commentLikeTarget ?? moderationContext?.target,
                    api: moderationContext?.api ?? dependencies.api,
                    onToast: { message in coordinator?.showToast(message) })
            }
        } label: {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "translate").font(.caption2.weight(.semibold))
                }
                Text(isTranslated ? "查看原文" : "翻译").font(.caption.weight(.medium))
            }.foregroundStyle(isTranslated ? appTintColor : CommentPalette.secondaryMeta).padding(.vertical, 8)
                .padding(.trailing, 10).frame(minHeight: 34, alignment: .leading)
                .padding(.vertical, 5).contentShape(Rectangle()).padding(.vertical, -5)
        }.buttonStyle(.plain).disabled(isLoading).dynamicCommentHitArea(.control)
    }
}

nonisolated enum CommentEmotePreviewPhase: Equatable, Sendable {
    case loading, loaded, failed
    static func resolve(hasLoadedImage: Bool, didFinishAttempt: Bool) -> Self {
        if hasLoadedImage { return .loaded }
        return didFinishAttempt ? .failed : .loading
    }
}

struct CommentEmotePreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openAppURLAction) private var openAppURL
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.appThemeTintFillColor) private var appTintFillColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: BiliEmotePreviewItem
    let onToast: (String) -> Void
    @State private var loadedImage: UIImage?
    @State private var didFinishAttempt = false
    @State private var reloadToken = 0
    private var loadPhase: CommentEmotePreviewPhase {
        CommentEmotePreviewPhase.resolve(hasLoadedImage: loadedImage != nil, didFinishAttempt: didFinishAttempt)
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(
                        Color(uiColor: .secondarySystemGroupedBackground)
                    ).frame(width: 112, height: 112)
                    switch loadPhase {
                    case .loaded:
                        if let loadedImage {
                            Image(uiImage: loadedImage).resizable().scaledToFit().frame(width: 88, height: 88)
                                .accessibilityLabel("表情图片 \(item.token)")
                        }
                    case .loading:
                        ProgressView().accessibilityLabel("正在加载表情图片")
                    case .failed:
                        VStack(spacing: 6) {
                            Image(systemName: "face.smiling").font(.title2).foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Button("重新加载") {
                                reloadToken &+= 1
                            }.font(.caption.weight(.semibold)).tint(appTintColor)
                        }
                    }
                }.padding(.top, 8)
                VStack(spacing: 4) {
                    Text(item.token).font(.headline)
                    if let jumpTitle = item.jumpTitle, !jumpTitle.isEmpty {
                        Text(jumpTitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: 10) { actionButtons }
                    } else {
                        HStack(spacing: 12) { actionButtons }
                    }
                }.padding(.horizontal, 20)
                Spacer(minLength: 0)
            }.appNativeSheetRootChrome(title: "表情预览") {
                dismiss()
            }.task(id: "\(item.id)-\(reloadToken)") {
                didFinishAttempt = false
                let targetURL = item.animatedURL ?? item.imageURL
                if let image = await RemoteImageCache.shared.load(url: targetURL, scale: 3, targetPixelSize: 264) {
                    loadedImage = image
                } else {
                    loadedImage = BiliEmoteImageStore.shared.cachedImage(for: item.imageURL)
                }
                didFinishAttempt = true
            }
        }.appNativeNonVideoSheetSizing(kind: .shortContent, wideSizing: .form)
    }
    @ViewBuilder private var actionButtons: some View {
        Button {
            CommentCopyAction.copy(item.token)
            Haptics.success()
            dismiss()
            onToast("已复制表情名称")
        } label: {
            Label("复制表情名称", systemImage: "doc.on.doc").frame(maxWidth: .infinity, minHeight: 30)
        }.buttonStyle(.bordered).frame(minHeight: 44)
        if let jumpURL = item.jumpURL {
            Button {
                dismiss()
                openAppURL?(jumpURL)
            } label: {
                Label("表情详情", systemImage: "arrow.up.right.square").frame(maxWidth: .infinity, minHeight: 30)
            }.buttonStyle(.borderedProminent).tint(appTintFillColor).frame(minHeight: 44)
        }
    }
}

struct CommentShareCardPayload: Identifiable {
    let id = UUID()
    let comments: [Comment]
    let target: CommentLikeTarget?
    let contentOwnerMID: Int?
}

nonisolated enum CommentShareCardLayoutPolicy {
    static let exportCardWidth: CGFloat = 350
    static func previewCardWidth(containerWidth: CGFloat, horizontalPadding: CGFloat = 16) -> CGFloat {
        guard containerWidth.isFinite, containerWidth > 0 else { return exportCardWidth }
        return min(max(containerWidth - horizontalPadding * 2, 240), exportCardWidth)
    }
}

struct CommentShareCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appThemeTintColor) private var appTintColor
    let payload: CommentShareCardPayload
    let onToast: (String) -> Void
    @State private var showsFooterQR = true
    @State private var avatarsByURL: [String: UIImage] = [:]
    @State private var isExporting = false
    private var shareURLString: String {
        guard let first = payload.comments.first else { return "" }
        let type = Int(payload.target?.type ?? 1)
        let oid = payload.target?.oid ?? ""
        let rootID = (first.rootID ?? 0) > 0 ? (first.rootID ?? first.rpid) : first.rpid
        let secondary = payload.comments.last?.rpid ?? first.rpid
        if type == 1, !oid.isEmpty {
            let suffix = secondary != rootID ? "&comment_secondary_id=\(secondary)" : ""
            return "https://www.bilibili.com/video/av\(oid)?comment_on=1&comment_root_id=\(rootID)\(suffix)"
        }
        guard !oid.isEmpty else { return "" }
        let anchor = secondary != rootID ? "?anchor=\(secondary)" : ""
        return "bilibili://comment/detail/\(type)/\(oid)/\(rootID)/\(anchor)"
    }
    private var qrImage: UIImage? {
        let link = shareURLString
        guard !link.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 7, y: 7))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let previewWidth = CommentShareCardLayoutPolicy.previewCardWidth(containerWidth: proxy.size.width)
                ScrollView {
                    VStack(spacing: 16) {
                        cardContent(displayColorScheme: colorScheme, width: previewWidth).shadow(
                            color: .black.opacity(0.08), radius: 14, y: 6
                        ).padding(.horizontal, 16).padding(.top, 12)
                    }.frame(maxWidth: .infinity)
                }
            }.background(Color(uiColor: .systemGroupedBackground))
                .navigationTitle(payload.comments.count > 1 ? "保存对话链卡片" : "保存评论卡片")
                .navigationBarTitleDisplayMode(.inline)
                .softTopScrollEdgeContainer()
                .nativeBottomScrollEdgeBlur(isEnabled: false)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        AppSheetCloseButton { dismiss() }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            showsFooterQR.toggle()
                        } label: {
                            Label(
                                showsFooterQR ? "隐藏二维码与来源" : "显示二维码与来源",
                                systemImage: showsFooterQR ? "qrcode" : "qrcode.viewfinder"
                            ).labelStyle(.iconOnly)
                        }.tint(.primary).accessibilityLabel(showsFooterQR ? "隐藏二维码与来源" : "显示二维码与来源")
                        Button {
                            Task { await exportCardImage(isShare: true) }
                        } label: {
                            Label("分享", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
                        }.tint(.primary).disabled(isExporting).accessibilityLabel("分享")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await exportCardImage(isShare: false) }
                        } label: {
                            if isExporting {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("保存")
                            }
                        }.buttonStyle(.borderedProminent).tint(appTintColor).fontWeight(.semibold)
                            .disabled(isExporting).accessibilityLabel("保存到相册")
                    }
                }.toolbarVisibility(.hidden, for: .bottomBar).task {
                await preloadAvatars()
            }
        }.appNativeNonVideoSheetSizing(kind: .mediumOrLarge, wideSizing: .form)
    }
    private func cardContent(displayColorScheme: ColorScheme, width: CGFloat) -> some View {
        let cardBg = displayColorScheme == .dark ? Color(uiColor: .secondarySystemGroupedBackground) : Color.white
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(payload.comments.enumerated()), id: \.element.id) { index, comment in
                if index > 0 { Divider().padding(.horizontal, 16) }
                commentCardRow(comment)
            }
            if showsFooterQR {
                Divider().padding(.horizontal, 16)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("cilicili · 评论分享").font(.caption.weight(.semibold)).foregroundStyle(.primary)
                        if !shareURLString.isEmpty { Text("识别右侧二维码定位原评论").font(.caption2).foregroundStyle(.secondary) }
                        Text(BiliFormatters.publishDate(Int(Date().timeIntervalSince1970))).font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if let qrImage {
                        Button {
                            CommentCopyAction.copy(shareURLString)
                            onToast("已复制评论定位链接")
                        } label: {
                            Image(uiImage: qrImage).interpolation(.none).resizable().frame(width: 64, height: 64)
                                .padding(4).background(
                                    Color.white, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }.buttonStyle(.plain).accessibilityLabel("复制评论定位链接").accessibilityHint("轻点复制原评论链接")
                    }
                }.padding(16)
            }
        }.frame(width: width, alignment: .leading).background(
            cardBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func commentCardRow(_ comment: Comment) -> some View {
        let avatarURL = comment.member?.avatar?.normalizedBiliURL() ?? ""
        let avatarImage = avatarsByURL[avatarURL]
        let authorName = comment.member?.uname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "用户"
        let isUP = payload.contentOwnerMID != nil && Int(comment.member?.mid ?? "") == payload.contentOwnerMID
        let messageText = comment.content?.message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack(alignment: .top, spacing: 10) {
            Group {
                if let avatarImage {
                    Image(uiImage: avatarImage).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.tertiary)
                }
            }.frame(width: 34, height: 34).clipShape(Circle())
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(authorName.isEmpty ? "用户" : authorName).font(.subheadline.weight(.semibold)).foregroundStyle(
                        .primary
                    ).lineLimit(1)
                    if isUP { BilibiliUPBadge(size: 14, color: appTintColor) }
                    Spacer(minLength: 4)
                    if let like = comment.like, like > 0 {
                        Label(BiliFormatters.compactCount(like), systemImage: "hand.thumbsup").font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                if !messageText.isEmpty {
                    Text(messageText).font(.subheadline).foregroundStyle(.primary).fixedSize(
                        horizontal: false, vertical: true)
                }
                if let timeText = BiliFormatters.relativeTime(comment.ctime).nilIfEmpty {
                    Text(timeText).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }.padding(16)
    }
    private func preloadAvatars() async {
        for comment in payload.comments {
            guard let urlString = comment.member?.avatar?.normalizedBiliURL(), avatarsByURL[urlString] == nil,
                let url = URL(string: urlString)
            else { continue }
            if let image = await RemoteImageCache.shared.load(url: url, scale: 3, targetPixelSize: 108) {
                avatarsByURL[urlString] = image
            }
        }
    }
    private func exportCardImage(isShare: Bool) async {
        isExporting = true
        defer { isExporting = false }
        let renderer = ImageRenderer(
            content: cardContent(
                displayColorScheme: colorScheme, width: CommentShareCardLayoutPolicy.exportCardWidth
            ).environment(\.colorScheme, colorScheme).environment(\.appThemeTintColor, appTintColor))
        renderer.scale = 3.0
        guard let image = renderer.uiImage else {
            onToast("生成评论卡片失败")
            return
        }
        if isShare {
            dismiss()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(260))
                CommentActivitySharePresenter.present(items: [image])
            }
        } else {
            let saved = await ZoomyPhotoLibrarySaver.saveImage(image)
            if saved {
                Haptics.success()
                onToast("已保存评论卡片到相册")
                dismiss()
            } else {
                onToast("请允许保存图片到相册权限")
            }
        }
    }
}

@MainActor private enum CommentActivitySharePresenter {
    static func present(items: [Any]) {
        guard let root = UIApplication.shared.playbackDetailForegroundKeyWindow?.rootViewController else { return }
        var presenter = root
        while let next = presenter.presentedViewController, !next.isBeingDismissed {
            presenter = next
        }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
    }
}

enum CommentRowMetrics {
    static let avatarSize: CGFloat = 34
    static let replyRootAvatarSize: CGFloat = 36
    static let subReplyAvatarSize: CGFloat = 30
    static let nestedSubReplyAvatarSize: CGFloat = 28
    static let avatarSpacing: CGFloat = 10
    static let contentLeadingOffset: CGFloat = avatarSize + avatarSpacing
    static let subReplyContentLeadingOffset: CGFloat = subReplyAvatarSize + avatarSpacing
    static let nestedSubReplyContentLeadingOffset: CGFloat = nestedSubReplyAvatarSize + avatarSpacing
}

struct CommentSheetSectionBand: View {
    var body: some View { Rectangle().fill(Color(uiColor: .secondarySystemFill).opacity(0.6)).frame(height: 6) }
}

struct CommentPinnedBadge: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    var body: some View {
        Text("置顶").font(.caption2.weight(.semibold)).foregroundStyle(appTintColor).padding(.horizontal, 5).padding(
            .vertical, 1.5
        ).background(appTintColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .accessibilityLabel("置顶评论")
    }
}

struct CommentUpLikedBadge: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    var body: some View {
        Text("UP主觉得很赞").font(.caption2.weight(.medium)).foregroundStyle(appTintColor).padding(.horizontal, 7).padding(
            .vertical, 2.5
        ).background(appTintColor.opacity(0.1), in: Capsule())
    }
}

nonisolated enum CommentRepliesHeaderBarPolicy {
    static let showsViewModePicker = false

    static func showsSortControl(isTreeMode: Bool) -> Bool {
        !isTreeMode
    }
}

struct CommentRepliesHeaderBar: View {
    let totalCount: Int
    let selectedSort: CommentSort
    var isInteractive: Bool = true
    var isTreeMode: Bool = false
    var isLoadingAllForTree: Bool = false
    var treeProgress: Double = 0
    let selectSort: (CommentSort) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text("全部回复 · \(BiliFormatters.compactCount(max(totalCount, 0)))").font(.footnote.weight(.semibold))
                    .foregroundStyle(CommentPalette.authorName).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 6)
                if isLoadingAllForTree || CommentRepliesHeaderBarPolicy.showsSortControl(isTreeMode: isTreeMode) {
                    HStack(spacing: 6) {
                        if isLoadingAllForTree { ProgressView().controlSize(.mini) }
                        if CommentRepliesHeaderBarPolicy.showsSortControl(isTreeMode: isTreeMode) {
                            CommentSortControl(
                                selectedSort: selectedSort, isInteractive: isInteractive, style: .compact,
                                selectSort: selectSort
                            ).fixedSize()
                        }
                    }
                }
            }
            if isLoadingAllForTree { ProgressView(value: min(max(treeProgress, 0.05), 1)).tint(.secondary) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("comments.replies.header")
    }
}

struct CommentRowLayout<Avatar: View, Header: View, BodyContent: View, Media: View, Reply: View>: View {
    let avatar: Avatar
    let header: Header
    let bodyContent: BodyContent
    let media: Media
    let reply: Reply
    let showsUpLikedBadge: Bool
    let fullRowReplyAction: (() -> Void)?
    let fullRowReplyAccessibilityLabel: String
    init(
        showsUpLikedBadge: Bool = false, fullRowReplyAction: (() -> Void)? = nil,
        fullRowReplyAccessibilityLabel: String = "回复评论", @ViewBuilder avatar: () -> Avatar,
        @ViewBuilder header: () -> Header, @ViewBuilder bodyContent: () -> BodyContent, @ViewBuilder media: () -> Media,
        @ViewBuilder reply: () -> Reply
    ) {
        self.avatar = avatar()
        self.header = header()
        self.bodyContent = bodyContent()
        self.media = media()
        self.reply = reply()
        self.showsUpLikedBadge = showsUpLikedBadge
        self.fullRowReplyAction = fullRowReplyAction
        self.fullRowReplyAccessibilityLabel = fullRowReplyAccessibilityLabel
    }
    var body: some View {
        DynamicCommentFullRowReplyTarget(action: fullRowReplyAction, accessibilityLabel: fullRowReplyAccessibilityLabel)
        {
            HStack(alignment: .top, spacing: CommentRowMetrics.avatarSpacing) {
                avatar
                VStack(alignment: .leading, spacing: 0) {
                    header
                    bodyContent.padding(.top, 4)
                    if showsUpLikedBadge { CommentUpLikedBadge().padding(.top, 6) }
                    media.padding(.top, 8)
                    reply.padding(.top, 8)
                }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            }.padding(.vertical, 12)
        }
    }
}

struct DynamicCommentFullRowReplyTarget<Content: View>: View {
    let action: (() -> Void)?
    let accessibilityLabel: String
    @ViewBuilder let content: () -> Content
    init(action: (() -> Void)?, accessibilityLabel: String, @ViewBuilder content: @escaping () -> Content) {
        self.action = action
        self.accessibilityLabel = accessibilityLabel
        self.content = content
    }
    var body: some View {
        ZStack(alignment: .topLeading) {
            if let action {
                Button(action: action) {
                    HStack(spacing: 0) { Spacer(minLength: 0) }.frame(
                        maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading
                    ).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(accessibilityLabel).accessibilityHint("轻点以回复")
                    .accessibilityIdentifier("dynamic.comment.reply.fullRow")
            }
            content().zIndex(1)
        }.frame(maxWidth: .infinity, minHeight: action == nil ? nil : 44, alignment: .topLeading).dynamicCommentHitArea(
            .reply)
    }
}

private struct CommentHighlightFlashModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isHighlighted: Bool
    let tintColor: Color
    let steadyOpacity: Double
    let trigger: Int
    @State private var flashOpacity: Double = 0
    func body(content: Content) -> some View {
        content.background(tintColor.opacity(flashOpacity)).onAppear { triggerFlashIfNeeded() }.onChange(
            of: isHighlighted
        ) { _, _ in triggerFlashIfNeeded() }.onChange(of: trigger) { _, _ in triggerFlashIfNeeded() }
    }
    private func triggerFlashIfNeeded() {
        guard isHighlighted else {
            flashOpacity = 0
            return
        }
        if reduceMotion {
            flashOpacity = max(0.10, steadyOpacity)
            return
        }
        flashOpacity = max(0.18, steadyOpacity)
        withAnimation(.easeOut(duration: 0.95).delay(0.15)) { flashOpacity = steadyOpacity }
    }
}

struct CommentSheetToolbarConfiguration {
    let onDismiss: () -> Void
    let onRefresh: () -> Void
}

enum CommentSheetLevel { case primary, secondary }

enum VideoDetailSheetHeightPolicy {
    static let narrowBelowPlayerThreshold: CGFloat = 300
    static let narrowFallbackFraction: CGFloat = 0.56
    static let largeDetentMergeThreshold: CGFloat = 85
    static let compactSelectionMinHeight: CGFloat = 230
    static func belowVideoDetentHeight(
        containerHeight: CGFloat, playerBottomY: CGFloat, bottomSafeAreaInset _: CGFloat,
        videoAspectRatio: CGFloat? = nil
    ) -> CGFloat? {
        AppSheetSizingPolicy.belowVideoDetentHeight(
            containerHeight: containerHeight,
            playerBottomY: playerBottomY,
            videoAspectRatio: videoAspectRatio
        )
    }
    static func compactSelectionDetents(itemCount: Int, belowVideoMaxHeight: CGFloat?, containerHeight: CGFloat) -> (
        detents: Set<PresentationDetent>, initial: PresentationDetent
    ) {
        let contentHeight = CGFloat(56 + 26 + max(itemCount, 1) * 79)
        let narrowCap =
            (belowVideoMaxHeight ?? 0) > 0 && (belowVideoMaxHeight ?? 0) < narrowBelowPlayerThreshold
            ? (containerHeight * narrowFallbackFraction).rounded(.down) : belowVideoMaxHeight
        let cap = narrowCap ?? (containerHeight * CommentInteractionSettings.limitedSheetDetentFraction).rounded(.down)
        let fitted = max(compactSelectionMinHeight, min(contentHeight, cap))
        let initialDetent = PresentationDetent.height(fitted)
        let needsScrollMore = contentHeight > fitted + 20
        let hasRoomForLarge = (containerHeight - fitted) >= largeDetentMergeThreshold
        if belowVideoMaxHeight == nil && needsScrollMore && hasRoomForLarge {
            return ([initialDetent, .large], initialDetent)
        }
        return ([initialDetent], initialDetent)
    }
}

enum CommentSheetPresentationPolicy {
    static func shouldLimitHeight(limitsMaxHeight: Bool, verticalSizeClass: UserInterfaceSizeClass?) -> Bool {
        limitsMaxHeight && verticalSizeClass != .compact
    }
    static func detents(
        limitsMaxHeight: Bool, verticalSizeClass: UserInterfaceSizeClass?, videoDetailMaxHeight: CGFloat? = nil,
        sheetLevel: CommentSheetLevel = .primary, containerHeight: CGFloat = 900,
        portraitVideoMaxFraction: CGFloat? = nil
    ) -> (detents: Set<PresentationDetent>, initial: PresentationDetent) {
        if let portraitVideoMaxFraction,
           portraitVideoMaxFraction.isFinite,
           portraitVideoMaxFraction > 0,
           portraitVideoMaxFraction < 1
        {
            let cappedDetent = PresentationDetent.fraction(portraitVideoMaxFraction)
            return ([cappedDetent], cappedDetent)
        }
        if shouldLimitHeight(limitsMaxHeight: limitsMaxHeight, verticalSizeClass: verticalSizeClass) {
            if let videoDetailMaxHeight, videoDetailMaxHeight > 0 {
                let isNarrow = videoDetailMaxHeight < VideoDetailSheetHeightPolicy.narrowBelowPlayerThreshold
                let initialHeight =
                    isNarrow
                    ? (containerHeight * VideoDetailSheetHeightPolicy.narrowFallbackFraction).rounded(.down)
                    : videoDetailMaxHeight
                let initialDetent: PresentationDetent =
                    isNarrow
                    ? .fraction(VideoDetailSheetHeightPolicy.narrowFallbackFraction) : .height(videoDetailMaxHeight)
                return ([initialDetent], initialDetent)
            }
            let fraction =
                sheetLevel == .secondary
                ? CommentInteractionSettings.secondarySheetDetentFraction
                : CommentInteractionSettings.limitedSheetDetentFraction
            let initialDetent = PresentationDetent.fraction(fraction)
            return ([initialDetent, .large], initialDetent)
        }
        return ([.medium, .large], .medium)
    }
}

private struct CommentSheetPresentation: ViewModifier {
    @Environment(\.colorScheme) private var inheritedColorScheme
    @Environment(\.appContentColorScheme) private var appContentColorScheme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Environment(\.videoDetailBelowPlayerSheetMaxHeight) private var videoDetailBelowPlayerSheetMaxHeight
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    @Environment(\.appAdaptiveVideoSheetManagedDetents) private var managedDetents
    @Environment(\.usesSplitCommentsTopBarChrome) private var usesSplitCommentsTopBarChrome
    @State private var selectedDetent: PresentationDetent = .medium
    let sheetLevel: CommentSheetLevel
    let onDismiss: () -> Void
    let onRefresh: () -> Void
    func body(content: Content) -> some View {
        let contentColorScheme = appContentColorScheme ?? inheritedColorScheme
        let activeVideoSheetContext = splitColumnOverlay?.videoSheetContext ?? videoSheetContext
        let resolvedVideoDetailMaxHeight =
            activeVideoSheetContext.belowVideoDetentHeight
            ?? (activeVideoSheetContext.isPortraitVideo
                ? nil
                : (videoDetailBelowPlayerSheetMaxHeight ?? splitColumnOverlay?.stackedBelowPlayerSheetMaxHeight))
        let portraitVideoMaxFraction = activeVideoSheetContext.portraitVideoSheetMaxFraction
        let shouldLimitHeight =
            (resolvedVideoDetailMaxHeight != nil || horizontalSizeClass != .regular)
            && CommentSheetPresentationPolicy.shouldLimitHeight(
                limitsMaxHeight: CommentInteractionSettings.defaultLimitsSheetMaxHeight,
                verticalSizeClass: verticalSizeClass)
        if splitSheetDismiss != nil || managedDetents {
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .appSynchronizedSheetAppearance(colorScheme: contentColorScheme).environment(
                    \.commentSheetToolbarConfiguration,
                    CommentSheetToolbarConfiguration(onDismiss: onDismiss, onRefresh: onRefresh))
        } else if let resolvedVideoDetailMaxHeight, resolvedVideoDetailMaxHeight > 0 {
            let stackedSpec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                kind: .mediumOrLarge,
                belowVideoHeight: resolvedVideoDetailMaxHeight,
                requiresDualDetentForEdgeAttachment: activeVideoSheetContext.requiresDualDetentForBelowVideoEdgeAttachment
            )
            let selectionBinding = Binding<PresentationDetent>(
                get: { stackedSpec.detents.contains(selectedDetent) ? selectedDetent : stackedSpec.initialDetent },
                set: { selectedDetent = $0 }
            )
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .appSynchronizedSheetAppearance(colorScheme: contentColorScheme)
                .presentationDetents(stackedSpec.detents, selection: selectionBinding)
                .presentationContentInteraction(.scrolls)
                .presentationDragIndicator(.visible)
                .appFullWidthSheetPresentation(
                    fallbackWidth: activeVideoSheetContext.containerWidth > 0
                        ? activeVideoSheetContext.containerWidth : nil
                )
                .onAppear { selectedDetent = stackedSpec.initialDetent }
                .environment(
                    \.commentSheetToolbarConfiguration,
                    CommentSheetToolbarConfiguration(onDismiss: onDismiss, onRefresh: onRefresh))
        } else {
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .appSynchronizedSheetAppearance(colorScheme: contentColorScheme)
                .commentSheetHeightDetents(
                    limitsHeight: shouldLimitHeight, videoDetailMaxHeight: resolvedVideoDetailMaxHeight,
                    portraitVideoMaxFraction: portraitVideoMaxFraction,
                    sheetLevel: sheetLevel, selectedDetent: $selectedDetent
                ).presentationDragIndicator(.visible).appFullWidthSheetPresentation().environment(
                    \.commentSheetToolbarConfiguration,
                    CommentSheetToolbarConfiguration(onDismiss: onDismiss, onRefresh: onRefresh))
        }
    }
}

private struct VideoDetailBelowPlayerSheetDetentsModifier: ViewModifier {
    @Environment(\.videoDetailBelowPlayerSheetMaxHeight) private var belowPlayerMaxHeight
    @Environment(\.videoDetailSplitColumnOverlay) private var splitColumnOverlay
    @Environment(\.appVideoSheetContext) private var videoSheetContext
    @Environment(\.appAdaptiveVideoSheetManagedDetents) private var managedDetents
    @State private var selectedDetent: PresentationDetent?
    let fallback: Set<PresentationDetent>
    func body(content: Content) -> some View {
        let activeVideoSheetContext = splitColumnOverlay?.videoSheetContext ?? videoSheetContext
        let resolvedBelowVideoMaxHeight =
            activeVideoSheetContext.belowVideoDetentHeight
            ?? (activeVideoSheetContext.isPortraitVideo
                ? nil
                : (belowPlayerMaxHeight ?? splitColumnOverlay?.stackedBelowPlayerSheetMaxHeight))
        if managedDetents || activeVideoSheetContext.wideMode != .sheet {
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
        } else if let portraitMaxFraction = activeVideoSheetContext.portraitVideoSheetMaxFraction {
            let cappedDetents: Set<PresentationDetent> =
                fallback == [.medium] ? [.medium] : [.fraction(portraitMaxFraction)]
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .presentationDetents(cappedDetents)
                .presentationContentInteraction(.scrolls)
                .presentationSizing(.form)
        } else if let maxHeight = resolvedBelowVideoMaxHeight, maxHeight > 0 {
            let spec = AppSheetSizingPolicy.stackedBelowVideoSheetSpec(
                kind: fallback == [.medium] ? .shortContent : .mediumOrLarge,
                belowVideoHeight: maxHeight,
                requiresDualDetentForEdgeAttachment: activeVideoSheetContext.requiresDualDetentForBelowVideoEdgeAttachment
            )
            let selectionBinding = Binding<PresentationDetent>(
                get: {
                    if let selectedDetent, spec.detents.contains(selectedDetent) {
                        return selectedDetent
                    }
                    return spec.initialDetent
                },
                set: { selectedDetent = $0 }
            )
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false)
                .presentationDetents(spec.detents, selection: selectionBinding)
                .presentationContentInteraction(.scrolls)
                .onAppear { selectedDetent = spec.initialDetent }
                .presentationSizing(.form)
        } else {
            content.softTopScrollEdgeContainer().nativeBottomScrollEdgeBlur(isEnabled: false).presentationDetents(fallback)
                .presentationSizing(.form)
        }
    }
}

extension View {
    fileprivate func commentChildRouteEnvironment(
        openProfile: @escaping (VideoOwner) -> Void, fallbackOpenURL: ((URL) -> Void)?
    ) -> some View {
        environment(\.openVideoOwnerRouteAction, openProfile).environment(\.openAppURLAction) { url in
            if let owner = AppLinkRouter.userOwner(from: url) { openProfile(owner) } else { fallbackOpenURL?(url) }
        }.environment(\.openVideoAction, nil).environment(\.openLiveRoomAction, nil).environment(
            \.openPgcSeasonRouteAction, nil)
    }
    fileprivate func commentOwnerProfileSheet(route: Binding<CommentOwnerProfileRoute?>) -> some View {
        sheet(item: route) { item in
            NavigationStack {
                UploaderView(owner: item.owner, horizontalInset: 20, isPresentedInSheet: true).environment(\.openVideoOwnerRouteAction, nil)
                    .environment(\.openVideoAction, nil).environment(\.openLiveRoomAction, nil).environment(
                        \.openPgcSeasonRouteAction, nil
                    ).videoDestinations().appNativeSheetRootChrome(
                        title: item.owner.name,
                        closeAccessibilityIdentifier: "comment.profile.close"
                    ) {
                        route.wrappedValue = nil
                    }
            }.softTopScrollEdgeContainer().appNativeNonVideoSheetSizing(
                kind: .detailContent, wideSizing: .page
            ).accessibilityIdentifier("comment.profile.sheet")
        }
    }
    @ViewBuilder func commentCopyContextMenu(text: String?, title: String) -> some View {
        if let copyText = text?.commentCopyText {
            contextMenu { Button(title, systemImage: "doc.on.doc") { CommentCopyAction.copy(copyText) } }
        } else {
            self
        }
    }
    func commentActionsMenu(
        longPressEnabled: Bool, text: String?, copyTitle: String, replyAction: (() -> Void)?, comment: Comment? = nil
    ) -> some View {
        modifier(
            CommentActionsMenu(
                longPressEnabled: longPressEnabled, text: text, copyTitle: copyTitle, replyAction: replyAction,
                comment: comment))
    }
    func commentLikeTarget(oid: String?, type: Int?, referer: String) -> some View {
        environment(\.commentLikeTarget, CommentLikeTarget(oid: oid, type: type, referer: referer))
    }
    func commentActionModals(
        coordinator: CommentActionCoordinator, libraryStore: LibraryStore,
        forcedColorScheme: ColorScheme? = nil, onToast: ((String) -> Void)? = nil
    ) -> some View {
        modifier(
            CommentActionModalsModifier(
                coordinator: coordinator, libraryStore: libraryStore,
                forcedColorScheme: forcedColorScheme, onToast: onToast))
    }
    func commentTreeLoadConfirmation(
        coordinator: CommentReplyTreeCoordinator, onConfirm: @escaping @MainActor () -> Void
    ) -> some View {
        alert(
            "加载全部回复以展示完整树状对话？",
            isPresented: Binding(
                get: { coordinator.showLoadAllConfirmation },
                set: { if !$0 { coordinator.showLoadAllConfirmation = false } })
        ) {
            Button("加载全部回复", action: onConfirm)
            Button("先看已加载回复") { coordinator.enableTreeWithLoadedReplies() }
            Button("取消", role: .cancel) { coordinator.showLoadAllConfirmation = false }
        } message: {
            Text("当前楼中楼页数较多，也可以先按已加载回复立即切换为树状视图。")
        }
    }
    func commentHighlightFlash(
        isHighlighted: Bool, tintColor: Color, steadyOpacity: Double = 0, trigger: Int = 0
    ) -> some View {
        modifier(
            CommentHighlightFlashModifier(
                isHighlighted: isHighlighted, tintColor: tintColor, steadyOpacity: steadyOpacity, trigger: trigger))
    }
    @ViewBuilder fileprivate func commentSheetHeightDetents(
        limitsHeight: Bool, videoDetailMaxHeight: CGFloat?, portraitVideoMaxFraction: CGFloat? = nil,
        sheetLevel: CommentSheetLevel, selectedDetent: Binding<PresentationDetent>
    ) -> some View {
        let policy = CommentSheetPresentationPolicy.detents(
            limitsMaxHeight: limitsHeight, verticalSizeClass: limitsHeight ? .regular : .compact,
            videoDetailMaxHeight: videoDetailMaxHeight, sheetLevel: sheetLevel,
            portraitVideoMaxFraction: portraitVideoMaxFraction)
        if limitsHeight || portraitVideoMaxFraction != nil {
            self.presentationDetents(policy.detents).presentationContentInteraction(.scrolls)
        } else {
            self.presentationDetents(policy.detents, selection: selectedDetent).presentationContentInteraction(.resizes)
        }
    }
    func commentSheetPresentation(
        level: CommentSheetLevel = .primary, onDismiss: @escaping () -> Void = {}, onRefresh: @escaping () -> Void = {}
    ) -> some View { modifier(CommentSheetPresentation(sheetLevel: level, onDismiss: onDismiss, onRefresh: onRefresh)) }
    func videoDetailBelowPlayerSheetDetents(fallback: Set<PresentationDetent> = [.medium, .large]) -> some View {
        modifier(VideoDetailBelowPlayerSheetDetentsModifier(fallback: fallback))
    }
}
