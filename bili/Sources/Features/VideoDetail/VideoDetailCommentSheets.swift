import Foundation
import SwiftUI

nonisolated struct VideoDetailCommentDialogDisplayItem: Identifiable, Equatable {
    let id: Int
    let reply: Comment
    let display: VideoDetailCommentDisplayModel
    init(reply: Comment) {
        id = reply.id
        self.reply = reply
        display = VideoDetailCommentDisplayModel(comment: reply)
    }
    init(reply: Comment, display: VideoDetailCommentDisplayModel) {
        id = reply.id
        self.reply = reply
        self.display = display
    }
}

private struct CommentReplyItemRowBody: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey) private var longPressCommentActionsEnabled =
        false
    @Environment(\.videoCommentReplyComposerAction) private var replyToComment
    let comment: Comment
    let display: VideoDetailCommentDisplayModel
    let avatarSize: CGFloat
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
        VStack(alignment: .leading, spacing: 0) {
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
                CommentImageButton(images: display.pictures, transitionScope: comment.id.description).padding(.top, 8)
            }
            if let showDialog {
                Button(action: showDialog) {
                    CommentInlineActionLabel(
                        title: "查看对话", systemImage: "text.bubble", showsTrailingChevron: true)
                }
                .buttonStyle(.plain).foregroundStyle(CommentPalette.replyAction).padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .layoutPriority(1)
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
    var highlightTrigger: Int = 0
    var avatarSize: CGFloat = CommentRowMetrics.subReplyAvatarSize
    let showDialog: (() -> Void)?
    init(
        item: VideoDetailCommentReplyDisplayItem, isHighlighted: Bool = false, highlightTrigger: Int = 0,
        avatarSize: CGFloat = CommentRowMetrics.subReplyAvatarSize, showDialog: (() -> Void)?
    ) {
        self.item = item
        self.isHighlighted = isHighlighted
        self.highlightTrigger = highlightTrigger
        self.avatarSize = avatarSize
        self.showDialog = showDialog
    }
    var body: some View {
        CommentReplyItemRowBody(
            comment: item.reply, display: item.display, avatarSize: avatarSize, showDialog: showDialog
        ).commentHighlightFlash(
            isHighlighted: isHighlighted, tintColor: appTintColor, steadyOpacity: 0.0, trigger: highlightTrigger)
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
    let store: VideoDetailCommentThreadRenderStore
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
        }.environment(\.videoCommentReplyComposerAction, .init { composerTarget = .reply(root: rootComment, parent: $0) })
            .environment(\.commentReplyChainProvider, .init {
                dialogReplyChain(endingAt: $0, store: store, rootComment: rootComment, focusReply: focusReply)
            }).commentActionModals(coordinator: commentActionCoordinator, libraryStore: dependencies.libraryStore)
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
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    let rootComment: Comment
    let focusReply: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let loadDialog: (Comment, Comment) async -> Void
    let reloadDialog: (Comment, Comment) async -> Void
    let loadMoreDialog: (Comment, Comment) async -> Void

    var body: some View {
        CommentDialogThreadTableHostView(
            rootComment: rootComment,
            focusReply: focusReply,
            snapshot: store.dialogSnapshot(for: rootComment, reply: focusReply),
            horizontalPadding: standardHorizontalInset,
            replyComposerSource: .environment,
            reload: { Task { await reloadDialog(rootComment, focusReply) } },
            loadMore: { Task { await loadMoreDialog(rootComment, focusReply) } }
        )
        .task(id: store.contentRevision) {
            await loadDialog(rootComment, focusReply)
        }
    }
}

struct CommentRepliesSheet: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.dismiss) private var dismiss
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    let rootComment: Comment
    let store: VideoDetailCommentThreadRenderStore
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
                ).environment(\.commentReplyChainProvider, .init { target in
                    CommentReplyTreeBuilder.replyChain(
                        endingAt: target, in: store.replies(for: rootComment), rootComment: rootComment)
                })
            },
            destinationContent: { reply in
                CommentDialogPageView(
                    rootComment: rootComment, focusReply: reply, store: store, loadDialog: loadDialog,
                    reloadDialog: reloadDialog, loadMoreDialog: loadMoreDialog
                ).environment(\.commentReplyChainProvider, .init {
                    dialogReplyChain(endingAt: $0, store: store, rootComment: rootComment, focusReply: reply)
                })
            }
        ).environment(\.videoCommentReplyComposerAction, .init { composerTarget = .reply(root: rootComment, parent: $0) })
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
    @Environment(\.commentModerationContext) private var moderationContext
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    let rootComment: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let highlightedReplyID: Int?
    let isActiveScreen: Bool
    let defaultViewMode: CommentReplySheetViewMode
    let reloadReplies: (Comment) async -> Void
    let loadMoreReplies: (Comment) async -> Void
    let loadFoldedReplies: (Comment) async -> Void
    let selectReplySort: (CommentSort, Comment) async -> Void
    let showDialog: (Comment) -> Void
    let loadReplies: (Comment) async -> Void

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
        self.defaultViewMode = defaultViewMode
        self.reloadReplies = reloadReplies
        self.loadMoreReplies = loadMoreReplies
        self.loadFoldedReplies = loadFoldedReplies
        self.selectReplySort = selectReplySort
        self.showDialog = showDialog
        self.loadReplies = loadReplies
    }

    private func treeStateSnapshot() -> (loadedCount: Int, hasMore: Bool, hasFoldCard: Bool, isFailed: Bool) {
        let current = store.repliesSnapshot(for: rootComment)
        return CommentReplyThreadPresentationPolicy.treeStateSnapshot(
            replyCount: current.replies.count, hasMoreReplies: current.hasMoreReplies,
            hasFoldCard: current.foldCard != nil, state: current.state)
    }

    var body: some View {
        let blockedAuthorMIDs = CommentReplyThreadPresentationPolicy.blockedMIDs(
            from: moderationContext?.api.libraryStore.blockedCommentAuthorMIDs ?? [])
        CommentRepliesThreadTableHostView(
            rootComment: rootComment,
            snapshot: store.repliesSnapshot(for: rootComment),
            selectedSort: store.replySort(for: rootComment),
            blockedAuthorMIDs: blockedAuthorMIDs,
            horizontalPadding: standardHorizontalInset,
            highlightedReplyID: highlightedReplyID,
            isActiveScreen: isActiveScreen,
            defaultViewMode: defaultViewMode,
            replyComposerSource: .environment,
            treeStateProvider: treeStateSnapshot,
            selectSort: { sort in Task { await selectReplySort(sort, rootComment) } },
            showDialog: showDialog,
            reload: { Task { await reloadReplies(rootComment) } },
            loadMore: { Task { await loadMoreReplies(rootComment) } },
            loadMoreAsync: { await loadMoreReplies(rootComment) },
            loadFolded: { Task { await loadFoldedReplies(rootComment) } },
            loadFoldedAsync: { await loadFoldedReplies(rootComment) }
        )
        .task(id: "\(store.contentRevision)-\(isActiveScreen)") {
            guard isActiveScreen else { return }
            await loadReplies(rootComment)
        }
    }
}
