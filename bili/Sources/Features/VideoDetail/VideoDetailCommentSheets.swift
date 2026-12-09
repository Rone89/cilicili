import Foundation
import SwiftUI

nonisolated enum CommentThreadDockedComposerPolicy {
    static let minHeight: CGFloat = CommentHeaderMetrics.controlMinHeight
    static func placeholder(
        rootAuthorName: String?, isInputDisabled: Bool = false, disabledPlaceholder: String? = nil
    ) -> String {
        if isInputDisabled {
            return CommentComposerAccessPolicy.resolvedDisabledPlaceholder(rootText: disabledPlaceholder)
        }
        let trimmed = rootAuthorName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "回复主评论…" : "回复 @\(trimmed)…"
    }
}

private struct CommentThreadDockedReplyBar: View {
    let rootComment: Comment
    let horizontalInset: CGFloat
    var isInputDisabled = false
    var disabledPlaceholder: String? = nil
    let onReplyToRoot: () -> Void
    private var placeholderText: String {
        let authorName = CommentRowDisplayModel(comment: rootComment).authorName
        return CommentThreadDockedComposerPolicy.placeholder(
            rootAuthorName: authorName,
            isInputDisabled: isInputDisabled,
            disabledPlaceholder: disabledPlaceholder)
    }
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Button(action: onReplyToRoot) {
                HStack(spacing: 8) {
                    if isInputDisabled {
                        Image(systemName: "lock.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    Text(placeholderText)
                        .font(.subheadline)
                        .foregroundStyle(isInputDisabled ? .tertiary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    if !isInputDisabled {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, CommentHeaderMetrics.composerHorizontalPadding)
                .frame(maxWidth: .infinity, minHeight: CommentThreadDockedComposerPolicy.minHeight)
                .background(
                    Color(uiColor: .secondarySystemFill).opacity(isInputDisabled ? 0.65 : 1),
                    in: Capsule()
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isInputDisabled)
            .accessibilityIdentifier("comments.thread.replyBar")
            .accessibilityLabel(placeholderText)
            .accessibilityHint(isInputDisabled ? "评论区已关闭输入" : "轻点打开回复输入弹窗")
            .padding(.horizontal, horizontalInset)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }
}

nonisolated struct VideoDetailCommentDialogDisplayItem: Identifiable, Equatable {
    let id: Int
    let reply: Comment
    let display: VideoDetailCommentDisplayModel
    init(reply: Comment) {
        id = reply.id
        self.reply = reply
        display = VideoDetailCommentDisplayModel(comment: reply)
    }
}

private struct CommentReplyItemRowBody: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var longPressCommentActionsEnabled =
        false
    @Environment(\.videoCommentReplyComposerAction) private var replyToComment
    let comment: Comment
    let display: VideoDetailCommentDisplayModel
    let avatarSize: CGFloat
    var usesDialogImageGrid = false
    var expandsContentColumn = true
    var showDialog: (() -> Void)?
    var verticalPadding: CGFloat = 10
    var body: some View {
        DynamicCommentFullRowReplyTarget(action: commentTapAction, accessibilityLabel: "回复 \(display.authorName) 的评论") {
            HStack(alignment: .top, spacing: 10) {
                CommentAvatar(urlString: display.avatarURLString, owner: display.authorOwner, size: avatarSize)
                contentColumn
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, verticalPadding).commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled, text: comment.content?.message, copyTitle: "复制评论",
            replyAction: replyAction, comment: comment)
    }
    @ViewBuilder private var contentColumn: some View {
        let col = VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                CommentAuthorIdentity(name: display.authorName, owner: display.authorOwner, isVIP: display.isVIPAuthor)
                if !display.timeText.isEmpty {
                    Text(display.timeText).appTypography(.commentMeta, fallback: .caption).foregroundStyle(
                        CommentPalette.secondaryMeta
                    ).monospacedDigit().fixedSize(horizontal: true, vertical: false)
                }
                Spacer(minLength: 8)
                CommentLikeButton(comment: comment)
            }
            CommentTranslatableBodyView(
                comment: comment, font: .subheadline, textColor: CommentPalette.bodyText, emoteSize: 20,
                typographyRole: .commentBody, onNonLinkTap: commentTapAction
            ).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
            if !display.pictures.isEmpty {
                if usesDialogImageGrid {
                    DynamicCommentImageGrid(images: display.pictures).padding(.top, 8)
                } else {
                    CommentImageButton(images: display.pictures, transitionScope: comment.id.description).padding(
                        .top, 8)
                }
            }
            if let showDialog {
                Button(action: showDialog) {
                    CommentInlineActionLabel(
                        title: "查看对话", systemImage: "text.bubble", showsTrailingChevron: true)
                }
                .buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction).padding(.top, 8)
            }
        }
        if expandsContentColumn { col.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1) } else { col }
    }
    private var replyAction: (() -> Void)? { replyToComment.map { action in { action(comment) } } }
    private var commentTapAction: (() -> Void)? {
        guard !longPressCommentActionsEnabled, let replyAction else { return nil }
        return replyAction
    }
}

struct CommentReplyRootView: View {
    let comment: Comment
    private let display: CommentRowDisplayModel
    init(comment: Comment) {
        self.comment = comment
        self.display = CommentRowDisplayModel(comment: comment)
    }
    var body: some View {
        CommentReplyItemRowBody(
            comment: comment, display: display, avatarSize: CommentRowMetrics.replyRootAvatarSize, verticalPadding: 12)
    }
}

struct CommentReplyDetailRow: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    let item: VideoDetailCommentReplyDisplayItem
    let isHighlighted: Bool
    var avatarSize: CGFloat = CommentRowMetrics.subReplyAvatarSize
    let showDialog: (() -> Void)?
    init(
        item: VideoDetailCommentReplyDisplayItem, isHighlighted: Bool = false,
        avatarSize: CGFloat = CommentRowMetrics.subReplyAvatarSize, showDialog: (() -> Void)?
    ) {
        self.item = item
        self.isHighlighted = isHighlighted
        self.avatarSize = avatarSize
        self.showDialog = showDialog
    }
    var body: some View {
        CommentReplyItemRowBody(
            comment: item.reply, display: item.display, avatarSize: avatarSize, showDialog: showDialog
        ).commentHighlightFlash(isHighlighted: isHighlighted, tintColor: appTintColor, steadyOpacity: 0.0)
    }
}

private func dialogReplyChain(
    endingAt target: Comment, store: VideoDetailCommentThreadRenderStore, rootComment: Comment, focusReply: Comment
) -> [Comment] {
    let combined = store.dialogSnapshot(for: rootComment, reply: focusReply).items.map(\.reply) + store.replies(for: rootComment)
    return CommentReplyTreeBuilder.replyChain(endingAt: target, in: combined, rootComment: rootComment)
}

extension View {
    fileprivate func richCommentReplyComposer(
        target: Binding<DynamicCommentComposerTarget?>, drafts: RichCommentDraftStore, dependencies: AppDependencies,
        extras: RichCommentComposerExtras?,
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        submitReplyWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )?,
        wrapSubmit: @escaping (@escaping () async throws -> Void) async throws -> Void
    ) -> some View {
        background {
            RichCommentComposerPresenter(
                target: target, draft: { drafts.binding(for: $0) }, api: dependencies.api,
                horizontalPadding: dependencies.libraryStore.standardPageHorizontalInset, extras: extras,
                submit: { t, msg, pics in try await wrapSubmit { try await submitReply(t, msg, pics) } },
                submitWithMetadata: { t, msg, pics, meta in
                    try await wrapSubmit {
                        if let submitReplyWithMetadata {
                            try await submitReplyWithMetadata(t, msg, pics, meta)
                        } else {
                            try await submitReply(t, msg, pics)
                        }
                    }
                }
            ).allowsHitTesting(false)
        }
    }
}

struct CommentDialogSheet: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    let rootComment: Comment
    let focusReply: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let loadDialog: (Comment, Comment) async -> Void
    let reloadDialog: (Comment, Comment) async -> Void
    var loadMoreDialog: (Comment, Comment) async -> Void = { _, _ in }
    var composerExtras: RichCommentComposerExtras? = nil
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    var submitReplyWithMetadata:
        (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )? = nil
    @State private var composerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()
    var body: some View {
        CommentOwnerProfileNavigationContainer(title: "查看对话") {
            CommentDialogPageView(
                rootComment: rootComment, focusReply: focusReply, store: store, loadDialog: loadDialog,
                reloadDialog: reloadDialog, loadMoreDialog: loadMoreDialog)
        }.environment(\.videoCommentReplyComposerAction) { composerTarget = .reply(root: rootComment, parent: $0) }
            .environment(\.commentReplyChainProvider) {
                dialogReplyChain(endingAt: $0, store: store, rootComment: rootComment, focusReply: focusReply)
            }.commentActionModals(coordinator: commentActionCoordinator, libraryStore: dependencies.libraryStore)
            .commentSheetPresentation(
                onDismiss: { if let splitSheetDismiss { splitSheetDismiss() } else { dismiss() } },
                onRefresh: { Task { await reloadDialog(rootComment, focusReply) } }
            ).richCommentReplyComposer(
                target: $composerTarget, drafts: richCommentDrafts, dependencies: dependencies, extras: composerExtras,
                submitReply: submitReply, submitReplyWithMetadata: submitReplyWithMetadata,
                wrapSubmit: submitAndReloadDialog)
    }
    private func submitAndReloadDialog(_ action: () async throws -> Void) async throws {
        let previousIDs = store.dialogSnapshot(for: rootComment, reply: focusReply).items.map(\.id)
        try await action()
        if store.dialogSnapshot(for: rootComment, reply: focusReply).items.map(\.id) == previousIDs {
            await reloadDialog(rootComment, focusReply)
        }
    }
}

private struct CommentDialogPageView: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.videoCommentReplyComposerAction) private var replyToComment
    let rootComment: Comment
    let focusReply: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let loadDialog: (Comment, Comment) async -> Void
    let reloadDialog: (Comment, Comment) async -> Void
    let loadMoreDialog: (Comment, Comment) async -> Void
    @State private var didScrollOnLoad = false
    var body: some View {
        let snapshot = store.dialogSnapshot(for: rootComment, reply: focusReply)
        let replyIDs = snapshot.items.map(\.id)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CommentReplyRootView(comment: rootComment).padding(.horizontal, standardHorizontalInset).padding(
                        .vertical, 10)
                    CommentSheetSectionBand()
                    if !snapshot.items.isEmpty {
                        Text("对话上下文 · \(BiliFormatters.compactCount(snapshot.items.count))")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CommentPalette.authorName)
                            .monospacedDigit()
                            .padding(.horizontal, standardHorizontalInset)
                            .padding(.vertical, 10)
                        Divider()
                    }
                    dialogStateBody(snapshot: snapshot)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let replyToComment {
                    CommentThreadDockedReplyBar(
                        rootComment: rootComment,
                        horizontalInset: standardHorizontalInset,
                        onReplyToRoot: { replyToComment(rootComment) })
                }
            }
            .defersRemoteImageLoadsDuringFastScroll().nativeTopScrollEdgeEffect().task(
                id: store.contentRevision
            ) { await loadDialog(rootComment, focusReply) }.onAppear {
                scrollToFocusedReply(using: proxy, replyIDs: replyIDs, animated: false)
            }.onChange(of: replyIDs) { _, newIDs in scrollToFocusedReply(using: proxy, replyIDs: newIDs, animated: true)
            }.task(id: "\(focusReply.id)-\(snapshot.state)-\(replyIDs.count)") {
                guard !didScrollOnLoad, replyIDs.contains(focusReply.id) else { return }
                let isLoaded = snapshot.state == .loaded
                try? await Task.sleep(for: .milliseconds(isLoaded ? 140 : 90))
                guard !Task.isCancelled else { return }
                if isLoaded { didScrollOnLoad = true }
                scrollToFocusedReply(using: proxy, replyIDs: replyIDs, animated: isLoaded)
            }
        }
    }
    @ViewBuilder private func dialogStateBody(snapshot: VideoDetailCommentThreadDialogSnapshot) -> some View {
        let retry: () -> Void = { Task { await reloadDialog(rootComment, focusReply) } }
        if snapshot.items.isEmpty && snapshot.state.isLoading {
            CommentLoadingSkeletonList().padding(.horizontal, standardHorizontalInset).padding(.vertical, 6)
        } else if snapshot.items.isEmpty, case .failed(let message) = snapshot.state {
            CommentErrorView(message: message, retry: retry).padding(.horizontal, standardHorizontalInset).padding(
                .vertical, 16)
        } else if snapshot.items.isEmpty {
            EmptyStateView(title: "暂无对话", systemImage: "text.bubble", message: "暂时没有找到这条回复的上下文。").padding(
                .horizontal, standardHorizontalInset
            ).padding(.vertical, 16)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(snapshot.items) { item in
                    CommentReplyItemRowBody(
                        comment: item.reply, display: item.display, avatarSize: CommentRowMetrics.subReplyAvatarSize,
                        usesDialogImageGrid: true, expandsContentColumn: true
                    ).padding(.horizontal, standardHorizontalInset).frame(maxWidth: .infinity, alignment: .leading)
                        .commentHighlightFlash(
                            isHighlighted: item.id == focusReply.id, tintColor: appTintColor, steadyOpacity: 0.06
                        ).id(item.id)
                    Divider().padding(
                        .leading, standardHorizontalInset + CommentRowMetrics.subReplyContentLeadingOffset)
                }
                if case .failed(let message) = snapshot.state {
                    CommentErrorView(message: message, retry: retry).padding(.horizontal, standardHorizontalInset)
                        .padding(.vertical, 16)
                } else if snapshot.state.isLoading {
                    InlineLoadingStateView(title: "正在加载更多对话").padding(.horizontal, standardHorizontalInset).padding(
                        .vertical, 10)
                } else if snapshot.hasMore {
                    Button {
                        Task { await loadMoreDialog(rootComment, focusReply) }
                    } label: {
                        Label("查看更多对话", systemImage: "chevron.down").font(.caption.weight(.semibold)).frame(
                            maxWidth: .infinity, minHeight: 44, alignment: .leading
                        ).padding(.horizontal, standardHorizontalInset).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction)
                }
            }
        }
    }
    private func scrollToFocusedReply(using proxy: ScrollViewProxy, replyIDs: [Int], animated: Bool) {
        guard replyIDs.contains(focusReply.id) else { return }
        DispatchQueue.main.async {
            if animated && !reduceMotion {
                withAnimation(.easeInOut(duration: 0.22)) { proxy.scrollTo(focusReply.id, anchor: .center) }
            } else {
                proxy.scrollTo(focusReply.id, anchor: .center)
            }
        }
    }
}

struct CommentRepliesSheet: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    let rootComment: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let initialReplyID: Int?
    let initialDialogReply: Comment?
    let loadReplies: (Comment) async -> Void
    let reloadReplies: (Comment) async -> Void
    let loadMoreReplies: (Comment) async -> Void
    let loadFoldedReplies: (Comment) async -> Void
    let selectReplySort: (CommentSort, Comment) async -> Void
    let loadDialog: (Comment, Comment) async -> Void
    let reloadDialog: (Comment, Comment) async -> Void
    let loadMoreDialog: (Comment, Comment) async -> Void
    let composerExtras: RichCommentComposerExtras?
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitReplyWithMetadata:
        (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )?
    @State private var dialogPath: [Comment]
    @State private var composerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()
    init(
        rootComment: Comment, store: VideoDetailCommentThreadRenderStore, initialReplyID: Int? = nil,
        initialDialogReply: Comment? = nil, loadReplies: @escaping (Comment) async -> Void,
        reloadReplies: @escaping (Comment) async -> Void, loadMoreReplies: @escaping (Comment) async -> Void,
        loadFoldedReplies: @escaping (Comment) async -> Void = { _ in },
        selectReplySort: @escaping (CommentSort, Comment) async -> Void = { _, _ in },
        loadDialog: @escaping (Comment, Comment) async -> Void,
        reloadDialog: @escaping (Comment, Comment) async -> Void,
        loadMoreDialog: @escaping (Comment, Comment) async -> Void = { _, _ in },
        composerExtras: RichCommentComposerExtras? = nil,
        submitReply: @escaping (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void,
        submitReplyWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws
                -> Void
        )? = nil
    ) {
        self.rootComment = rootComment
        self.store = store
        self.initialReplyID = initialReplyID
        self.initialDialogReply = initialDialogReply
        _dialogPath = State(initialValue: initialDialogReply.map { [$0] } ?? [])
        self.loadReplies = loadReplies
        self.reloadReplies = reloadReplies
        self.loadMoreReplies = loadMoreReplies
        self.loadFoldedReplies = loadFoldedReplies
        self.selectReplySort = selectReplySort
        self.loadDialog = loadDialog
        self.reloadDialog = reloadDialog
        self.loadMoreDialog = loadMoreDialog
        self.composerExtras = composerExtras
        self.submitReply = submitReply
        self.submitReplyWithMetadata = submitReplyWithMetadata
    }
    var body: some View {
        CommentThreadNavigationContainer(
            path: $dialogPath, onDismiss: dismissSheet, onRefreshRoot: { Task { await reloadReplies(rootComment) } },
            onRefreshDestination: { reply in Task { await reloadDialog(rootComment, reply) } },
            rootContent: {
                CommentRepliesSheetContentHost(
                    rootComment: rootComment, store: store, highlightedReplyID: initialReplyID,
                    isActiveScreen: dialogPath.isEmpty,
                    defaultViewMode: dependencies.libraryStore.defaultCommentReplySheetViewMode,
                    reloadReplies: reloadReplies, loadMoreReplies: loadMoreReplies,
                    loadFoldedReplies: loadFoldedReplies, selectReplySort: selectReplySort,
                    showDialog: { dialogPath.append($0) }, loadReplies: loadReplies
                ).environment(\.commentReplyChainProvider) { target in
                    CommentReplyTreeBuilder.replyChain(
                        endingAt: target, in: store.replies(for: rootComment), rootComment: rootComment)
                }
            },
            destinationContent: { reply in
                CommentDialogPageView(
                    rootComment: rootComment, focusReply: reply, store: store, loadDialog: loadDialog,
                    reloadDialog: reloadDialog, loadMoreDialog: loadMoreDialog
                ).environment(\.commentReplyChainProvider) {
                    dialogReplyChain(endingAt: $0, store: store, rootComment: rootComment, focusReply: reply)
                }
            }
        ).environment(\.videoCommentReplyComposerAction) { composerTarget = .reply(root: rootComment, parent: $0) }
            .commentActionModals(coordinator: commentActionCoordinator, libraryStore: dependencies.libraryStore)
            .commentSheetPresentation(
                onDismiss: dismissSheet,
                onRefresh: {
                    if let activeReply = dialogPath.last {
                        Task { await reloadDialog(rootComment, activeReply) }
                    } else {
                        Task { await reloadReplies(rootComment) }
                    }
                }
            ).richCommentReplyComposer(
                target: $composerTarget, drafts: richCommentDrafts, dependencies: dependencies, extras: composerExtras,
                submitReply: submitReply, submitReplyWithMetadata: submitReplyWithMetadata, wrapSubmit: submitAndReload)
    }
    private func dismissSheet() { if let splitSheetDismiss { splitSheetDismiss() } else { dismiss() } }
    private func submitAndReload(_ action: () async throws -> Void) async throws {
        if let activeReply = dialogPath.last {
            let previousIDs = store.dialogSnapshot(for: rootComment, reply: activeReply).items.map(\.id)
            try await action()
            if store.dialogSnapshot(for: rootComment, reply: activeReply).items.map(\.id) == previousIDs {
                await reloadDialog(rootComment, activeReply)
            }
        } else {
            let previousIDs = store.replies(for: rootComment).map(\.id)
            try await action()
            if store.replies(for: rootComment).map(\.id) == previousIDs { await reloadReplies(rootComment) }
        }
    }
}

private struct CommentRepliesSheetContentHost: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.videoCommentReplyComposerAction) private var replyToComment
    let rootComment: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let highlightedReplyID: Int?
    let isActiveScreen: Bool
    let reloadReplies: (Comment) async -> Void
    let loadMoreReplies: (Comment) async -> Void
    let loadFoldedReplies: (Comment) async -> Void
    let selectReplySort: (CommentSort, Comment) async -> Void
    let showDialog: (Comment) -> Void
    let loadReplies: (Comment) async -> Void
    @StateObject private var treeCoordinator: CommentReplyTreeCoordinator
    @State private var didCompleteLoadedAnchorScroll = false
    init(
        rootComment: Comment, store: VideoDetailCommentThreadRenderStore, highlightedReplyID: Int? = nil,
        isActiveScreen: Bool = true, defaultViewMode: CommentReplySheetViewMode = .linear,
        reloadReplies: @escaping (Comment) async -> Void, loadMoreReplies: @escaping (Comment) async -> Void,
        loadFoldedReplies: @escaping (Comment) async -> Void = { _ in },
        selectReplySort: @escaping (CommentSort, Comment) async -> Void = { _, _ in },
        showDialog: @escaping (Comment) -> Void, loadReplies: @escaping (Comment) async -> Void
    ) {
        self.rootComment = rootComment
        self.store = store
        self.highlightedReplyID = highlightedReplyID
        self.isActiveScreen = isActiveScreen
        _treeCoordinator = StateObject(wrappedValue: CommentReplyTreeCoordinator(initialMode: defaultViewMode))
        self.reloadReplies = reloadReplies
        self.loadMoreReplies = loadMoreReplies
        self.loadFoldedReplies = loadFoldedReplies
        self.selectReplySort = selectReplySort
        self.showDialog = showDialog
        self.loadReplies = loadReplies
    }
    private func treeStateSnapshot() -> (Int, Bool, Bool, Bool) {
        let current = store.repliesSnapshot(for: rootComment)
        let failed: Bool
        if case .failed = current.state { failed = true } else { failed = false }
        return (current.replies.count, current.hasMoreReplies, current.foldCard != nil, failed)
    }
    var body: some View {
        let pad = standardHorizontalInset
        let snapshot = store.repliesSnapshot(for: rootComment)
        let totalReplyCount = max(rootComment.replyCount ?? 0, snapshot.replies.count)
        let blockedAuthorMIDs = Set(moderationContext?.api.libraryStore.blockedCommentAuthorMIDs.map(Int.init) ?? [])
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CommentReplyRootView(comment: rootComment).padding(.horizontal, pad).padding(.vertical, 8)
                    CommentSheetSectionBand()
                    CommentRepliesHeaderBar(
                        totalCount: totalReplyCount, selectedSort: store.replySort(for: rootComment),
                        isInteractive: !snapshot.state.isLoading, showsTreeToggle: true,
                        isTreeMode: treeCoordinator.isTreeMode,
                        isLoadingAllForTree: treeCoordinator.isLoadingAllForTree,
                        treeProgress: treeCoordinator.loadProgress,
                        onToggleTreeMode: {
                            treeCoordinator.toggleTreeModeTapped(
                                totalCount: totalReplyCount, stateProvider: treeStateSnapshot,
                                loadMore: { await loadMoreReplies(rootComment) },
                                loadFolded: { await loadFoldedReplies(rootComment) })
                        }, selectSort: { sort in Task { await selectReplySort(sort, rootComment) } }
                    ).padding(.horizontal, pad).padding(.vertical, 10)
                    repliesContentBody(snapshot: snapshot, blockedAuthorMIDs: blockedAuthorMIDs, pad: pad)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let replyToComment {
                    CommentThreadDockedReplyBar(
                        rootComment: rootComment,
                        horizontalInset: pad,
                        onReplyToRoot: { replyToComment(rootComment) })
                }
            }
            .defersRemoteImageLoadsDuringFastScroll().nativeTopScrollEdgeEffect().task(
                id: "\(store.contentRevision)-\(isActiveScreen)"
            ) {
                guard isActiveScreen else { return }
                await loadReplies(rootComment)
            }.task(id: "\(isActiveScreen)-\(highlightedReplyID ?? -1)-\(snapshot.state)-\(snapshot.replies.count)") {
                guard isActiveScreen, let targetID = highlightedReplyID, !didCompleteLoadedAnchorScroll,
                    snapshot.replies.contains(where: { $0.id == targetID })
                else { return }
                let isLoaded = snapshot.state == .loaded
                try? await Task.sleep(for: .milliseconds(isLoaded ? 180 : 120))
                guard !Task.isCancelled else { return }
                if isLoaded { didCompleteLoadedAnchorScroll = true }
                if reduceMotion {
                    proxy.scrollTo(targetID, anchor: .center)
                } else {
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(targetID, anchor: .center) }
                }
            }.onChange(of: treeCoordinator.focusScrollRevision) { _, _ in
                guard let targetID = treeCoordinator.focusedNodeID else { return }
                DispatchQueue.main.async {
                    if reduceMotion {
                        proxy.scrollTo(targetID, anchor: .center)
                    } else {
                        withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(targetID, anchor: .center) }
                    }
                }
            }
        }.commentTreeLoadConfirmation(coordinator: treeCoordinator) {
            treeCoordinator.startLoadingAllAndEnableTree(
                totalCount: totalReplyCount, stateProvider: treeStateSnapshot,
                loadMore: { await loadMoreReplies(rootComment) }, loadFolded: { await loadFoldedReplies(rootComment) })
        }
    }
    @ViewBuilder private func repliesContentBody(
        snapshot: VideoDetailCommentThreadRepliesSnapshot, blockedAuthorMIDs: Set<Int>, pad: CGFloat
    ) -> some View {
        if snapshot.replies.isEmpty && snapshot.state.isLoading {
            CommentLoadingSkeletonList().padding(.horizontal, pad).padding(.vertical, 6)
        } else if snapshot.replies.isEmpty, case .failed(let message) = snapshot.state {
            CommentErrorView(message: message) { Task { await reloadReplies(rootComment) } }.padding(.horizontal, pad)
                .padding(.vertical, 16)
        } else if snapshot.replies.isEmpty {
            EmptyStateView(title: "暂无回复", systemImage: "bubble.left.and.bubble.right", message: "这条评论还没有可展示的回复。")
                .padding(.horizontal, pad).padding(.vertical, 16)
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                if treeCoordinator.isTreeMode {
                    let displaysByID = Dictionary(uniqueKeysWithValues: snapshot.replyDisplays.map { ($0.id, $0) })
                    let nodes = CommentReplyTreeBuilder.buildVisibleNodes(
                        replies: snapshot.replies, rootID: rootComment.rpid,
                        collapsedNodeIDs: treeCoordinator.collapsedNodeIDs, blockedMIDs: blockedAuthorMIDs)
                    if !nodes.isEmpty && nodes.allSatisfy({ $0.depth == 0 && !$0.hasChildren }) {
                        Text("当前为树状视图（当前回复均为直接回复主评论，暂无嵌套分支）").font(.caption2).foregroundStyle(.secondary).padding(
                            .horizontal, pad
                        ).padding(.vertical, 6)
                    }
                    ForEach(nodes) { node in
                        let item =
                            displaysByID[node.id]
                            ?? VideoDetailCommentReplyDisplayItem(
                                id: node.comment.id, reply: node.comment,
                                display: VideoDetailCommentDisplayModel(comment: node.comment), canShowDialog: false)
                        CommentThreadedNodeRow(
                            node: node, isCollapsed: treeCoordinator.collapsedNodeIDs.contains(node.id),
                            isHighlighted: node.id == highlightedReplyID || node.id == treeCoordinator.focusedNodeID,
                            onToggleCollapse: node.hasChildren
                                ? { treeCoordinator.toggleCollapse(nodeID: node.id) } : nil,
                            onFocusParent: node.parentID != nil ? { treeCoordinator.focusParent(of: node) } : nil
                        ) {
                            CommentReplyDetailRow(
                                item: item, isHighlighted: false,
                                avatarSize: node.depth > 0
                                    ? CommentRowMetrics.nestedSubReplyAvatarSize : CommentRowMetrics.subReplyAvatarSize,
                                showDialog: nil)
                        }.padding(.horizontal, pad).id(node.id)
                        Divider().padding(
                            .leading,
                            pad
                                + (node.depth > 0
                                    ? CommentRowMetrics.nestedSubReplyContentLeadingOffset
                                    : CommentRowMetrics.subReplyContentLeadingOffset)
                                + CommentThreadedLayout.indentWidth(for: node.depth)
                        ).padding(.trailing, pad)
                    }
                } else {
                    ForEach(snapshot.replyDisplays) { replyDisplay in
                        CommentReplyDetailRow(
                            item: replyDisplay, isHighlighted: replyDisplay.id == highlightedReplyID,
                            showDialog: replyDisplay.canShowDialog ? { showDialog(replyDisplay.reply) } : nil
                        ).padding(.horizontal, pad).id(replyDisplay.id)
                        Divider().padding(.leading, pad + CommentRowMetrics.subReplyContentLeadingOffset).padding(
                            .trailing, pad)
                    }
                }
                repliesFooter(snapshot: snapshot).padding(.horizontal, pad).padding(.vertical, 12)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func repliesFooter(snapshot: VideoDetailCommentThreadRepliesSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if snapshot.hasLoadedReplies, snapshot.state.isLoading {
                InlineLoadingStateView(title: "加载更多回复")
            } else if case .failed(let message) = snapshot.state {
                CommentErrorView(message: message) { Task { await loadMoreReplies(rootComment) } }
            } else if snapshot.hasMoreReplies {
                footerExpandButton("查看更多回复") { await loadMoreReplies(rootComment) }
            } else if let foldCard = snapshot.foldCard {
                if snapshot.isLoadingFoldedReplies {
                    InlineLoadingStateView(title: "正在展开折叠回复")
                } else {
                    footerExpandButton(foldCard.bottomText) { await loadFoldedReplies(rootComment) }
                }
            }
        }
    }
    private func footerExpandButton(_ title: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: "chevron.down")
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction)
    }
}
