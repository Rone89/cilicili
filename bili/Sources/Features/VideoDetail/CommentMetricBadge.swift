import Combine
import SwiftUI

nonisolated struct CommentLikeDisplayState: Equatable, Sendable {
    let isLiked: Bool
    let likeCount: Int

    func toggled() -> Self {
        Self(
            isLiked: !isLiked,
            likeCount: max(0, likeCount + (isLiked ? -1 : 1))
        )
    }
}

nonisolated struct CommentLikeEntryKey: Hashable, Sendable {
    let accountScope: String
    let oid: String
    let type: Int
    let rpid: Int
}

/// 跨 cell 复用与跨弹窗（主列表 / 楼中楼 / 对话）共享的评论点赞状态覆盖层。
///
/// `VideoDetailCommentContentCell.prepareForReuse()` 会重置 SwiftUI `rootView`，
/// 若点赞态仅存在行内 `@State`，滑出屏幕再滑回或打开楼中楼时会回退到旧快照；
/// 此处按 `(accountScope, oid, type, rpid)` 持久化覆盖并定向广播变更。
@MainActor
final class CommentLikeStateStore {
    static let shared = CommentLikeStateStore()

    private static let maximumEntryCount = 512

    private var overrides: [CommentLikeEntryKey: CommentLikeDisplayState] = [:]
    private var insertionOrder: [CommentLikeEntryKey] = []
    private var inFlightKeys: Set<CommentLikeEntryKey> = []
    private var dislikedKeys: Set<CommentLikeEntryKey> = []
    let didChange = PassthroughSubject<(key: CommentLikeEntryKey, state: CommentLikeDisplayState), Never>()
    let didChangeDislike = PassthroughSubject<(key: CommentLikeEntryKey, isDisliked: Bool), Never>()

    init() {}

    func resolvedState(
        for comment: Comment,
        key: CommentLikeEntryKey?
    ) -> CommentLikeDisplayState {
        if let key, let override = overrides[key] {
            return override
        }
        return CommentLikeDisplayState(
            isLiked: comment.likeState == 1,
            likeCount: max(0, comment.like ?? 0)
        )
    }

    func setOverride(_ state: CommentLikeDisplayState, for key: CommentLikeEntryKey) {
        let existed = overrides[key] != nil
        overrides[key] = state
        if state.isLiked {
            setDisliked(false, for: key, comment: nil)
        }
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
                if current.isLiked {
                    setOverride(current.toggled(), for: key)
                }
            }
        } else {
            changed = dislikedKeys.remove(key) != nil
        }
        if changed {
            didChangeDislike.send((key: key, isDisliked: disliked))
        }
    }

    func beginMutation(for key: CommentLikeEntryKey) -> Bool {
        inFlightKeys.insert(key).inserted
    }

    func endMutation(for key: CommentLikeEntryKey) {
        inFlightKeys.remove(key)
    }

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
        guard let oid = oid?.trimmingCharacters(in: .whitespacesAndNewlines),
              !oid.isEmpty,
              let type,
              type > 0
        else {
            return nil
        }
        self.oid = oid
        self.type = type
        self.referer = referer
    }
}

private struct CommentLikeTargetKey: EnvironmentKey {
    static let defaultValue: CommentLikeTarget? = nil
}

extension EnvironmentValues {
    var commentLikeTarget: CommentLikeTarget? {
        get { self[CommentLikeTargetKey.self] }
        set { self[CommentLikeTargetKey.self] = newValue }
    }
}

extension View {
    func commentLikeTarget(oid: String?, type: Int?, referer: String) -> some View {
        environment(
            \.commentLikeTarget,
            CommentLikeTarget(oid: oid, type: type, referer: referer)
        )
    }
}

struct CommentMetricBadge: View {
    @Environment(\.appThemeTintColor) private var appTintColor

    let text: String
    let systemImage: String
    let isHighlighted: Bool

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .labelStyle(.titleAndIcon)
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .foregroundStyle(isHighlighted ? appTintColor : CommentPalette.secondaryMeta)
            .frame(height: 22)
    }
}

struct CommentLikeButton: View {
    @Environment(\.commentLikeTarget) private var target
    @EnvironmentObject private var dependencies: AppDependencies

    let comment: Comment
    private let likeStore: CommentLikeStateStore

    @State private var displayState: CommentLikeDisplayState?
    @State private var isMutating = false
    @State private var errorMessage: String?

    init(
        comment: Comment,
        likeStore: CommentLikeStateStore = .shared
    ) {
        self.comment = comment
        self.likeStore = likeStore
    }

    var body: some View {
        let resolved = effectiveState

        Group {
            if target != nil {
                Button(action: toggleLike) {
                    badge(for: resolved)
                }
                .buttonStyle(.plain)
                .disabled(isMutating || likeStore.isMutating(entryKey))
                .accessibilityLabel(resolved.isLiked ? "取消点赞评论" : "点赞评论")
                .accessibilityValue("\(resolved.likeCount) 个赞")
            } else {
                badge(for: resolved)
            }
        }
        .onChange(of: comment.rpid) { _, _ in
            isMutating = false
            errorMessage = nil
            displayState = likeStore.resolvedState(for: comment, key: entryKey)
        }
        .onChange(of: syncSignature) { _, _ in
            guard !isMutating else { return }
            displayState = likeStore.resolvedState(for: comment, key: entryKey)
        }
        .onReceive(likeStore.didChange) { change in
            guard change.key == entryKey else { return }
            if displayState != change.state {
                withAnimation(.snappy(duration: 0.2)) {
                    displayState = change.state
                }
            }
        }
        .alert("评论点赞", isPresented: showsError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "操作失败")
        }
        .dynamicCommentHitArea(.control)
    }

    private func badge(for state: CommentLikeDisplayState) -> some View {
        CommentMetricBadge(
            text: BiliFormatters.compactCount(state.likeCount),
            systemImage: state.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
            isHighlighted: state.isLiked
        )
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
        .padding(.vertical, -10)
        .padding(.trailing, -6)
    }

    private var interactionAccountScope: String {
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction,
            multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled
        )
        return account.accountMID.map(String.init) ?? "guest"
    }

    private var entryKey: CommentLikeEntryKey? {
        guard let target, comment.rpid > 0 else { return nil }
        return CommentLikeEntryKey(
            accountScope: interactionAccountScope,
            oid: target.oid,
            type: target.type,
            rpid: comment.rpid
        )
    }

    private var effectiveState: CommentLikeDisplayState {
        displayState ?? likeStore.resolvedState(for: comment, key: entryKey)
    }

    private var syncSignature: String {
        let keyPart = entryKey.map { "\($0.accountScope)|\($0.oid)|\($0.type)|\($0.rpid)" } ?? "none"
        return "\(keyPart)|\(comment.likeState ?? -1)|\(comment.like ?? -1)"
    }

    private var showsError: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    errorMessage = nil
                }
            }
        )
    }

    private func toggleLike() {
        guard !isMutating, let target, let key = entryKey else { return }
        let account = dependencies.sessionStore.credentialSnapshot(
            for: .interaction,
            multiAccountEnabled: dependencies.libraryStore.multiAccountEnabled
        )
        guard account.isLoggedIn else {
            errorMessage = "请先登录互动账号"
            return
        }
        guard likeStore.beginMutation(for: key) else { return }

        Haptics.light()
        let previousState = effectiveState
        let targetState = previousState.toggled()
        isMutating = true
        withAnimation(.snappy(duration: 0.2)) {
            displayState = targetState
        }
        likeStore.setOverride(targetState, for: key)

        Task { @MainActor in
            defer {
                likeStore.endMutation(for: key)
                isMutating = false
            }
            do {
                try await dependencies.api.setCommentLike(
                    oid: target.oid,
                    type: target.type,
                    rpid: comment.rpid,
                    liked: targetState.isLiked,
                    referer: target.referer
                )
                Haptics.success()
            } catch {
                withAnimation(.snappy(duration: 0.2)) {
                    displayState = previousState
                }
                likeStore.setOverride(previousState, for: key)
                errorMessage = "操作失败：\(error.localizedDescription)"
            }
        }
    }
}
