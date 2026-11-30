import SwiftUI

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
    let submitReplyWithMetadata: (
        (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
    )?
    @State private var dialogPath: [Comment]
    @State private var composerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()

    init(
        rootComment: Comment,
        store: VideoDetailCommentThreadRenderStore,
        initialReplyID: Int? = nil,
        initialDialogReply: Comment? = nil,
        loadReplies: @escaping (Comment) async -> Void,
        reloadReplies: @escaping (Comment) async -> Void,
        loadMoreReplies: @escaping (Comment) async -> Void,
        loadFoldedReplies: @escaping (Comment) async -> Void = { _ in },
        selectReplySort: @escaping (CommentSort, Comment) async -> Void = { _, _ in },
        loadDialog: @escaping (Comment, Comment) async -> Void,
        reloadDialog: @escaping (Comment, Comment) async -> Void,
        loadMoreDialog: @escaping (Comment, Comment) async -> Void = { _, _ in },
        composerExtras: RichCommentComposerExtras? = nil,
        submitReply: @escaping (
            DynamicCommentComposerTarget,
            String,
            [DynamicCommentImage]?
        ) async throws -> Void,
        submitReplyWithMetadata: (
            (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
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
            path: $dialogPath,
            onDismiss: dismissSheet,
            onRefreshRoot: { Task { await reloadReplies(rootComment) } },
            onRefreshDestination: { reply in Task { await reloadDialog(rootComment, reply) } },
            rootContent: {
                CommentRepliesSheetContentHost(
                    rootComment: rootComment,
                    store: store,
                    highlightedReplyID: initialReplyID,
                    isActiveScreen: dialogPath.isEmpty,
                    defaultViewMode: dependencies.libraryStore.defaultCommentReplySheetViewMode,
                    reloadReplies: reloadReplies,
                    loadMoreReplies: loadMoreReplies,
                    loadFoldedReplies: loadFoldedReplies,
                    selectReplySort: selectReplySort,
                    showDialog: showDialog,
                    loadReplies: loadReplies
                )
                .environment(\.commentReplyChainProvider) { target in
                    CommentReplyTreeBuilder.replyChain(
                        endingAt: target,
                        in: store.replies(for: rootComment),
                        rootComment: rootComment
                    )
                }
            },
            destinationContent: { reply in
                CommentDialogPageView(
                    rootComment: rootComment,
                    focusReply: reply,
                    store: store,
                    loadDialog: loadDialog,
                    reloadDialog: reloadDialog,
                    loadMoreDialog: loadMoreDialog
                )
                .environment(\.commentReplyChainProvider) { target in
                    let combined = store.dialogSnapshot(for: rootComment, reply: reply).items.map(\.reply)
                        + store.replies(for: rootComment)
                    return CommentReplyTreeBuilder.replyChain(
                        endingAt: target,
                        in: combined,
                        rootComment: rootComment
                    )
                }
            }
        )
        .environment(\.videoCommentReplyComposerAction, replyComposerAction)
        .commentActionModals(
            coordinator: commentActionCoordinator,
            libraryStore: dependencies.libraryStore
        )
        .commentSheetPresentation(
            onDismiss: dismissSheet,
            onRefresh: {
                if let activeReply = dialogPath.last {
                    Task { await reloadDialog(rootComment, activeReply) }
                } else {
                    Task { await reloadReplies(rootComment) }
                }
            }
        )
        .background {
            RichCommentComposerPresenter(
                target: $composerTarget,
                draft: richCommentDraftBinding,
                api: dependencies.api,
                horizontalPadding: dependencies.libraryStore.standardPageHorizontalInset,
                extras: composerExtras,
                submit: { target, message, pictures in
                    if let activeReply = dialogPath.last {
                        let previousIDs = store.dialogSnapshot(for: rootComment, reply: activeReply).items.map(\.id)
                        try await submitReply(target, message, pictures)
                        if store.dialogSnapshot(for: rootComment, reply: activeReply).items.map(\.id) == previousIDs {
                            await reloadDialog(rootComment, activeReply)
                        }
                    } else {
                        let previousIDs = store.replies(for: rootComment).map(\.id)
                        try await submitReply(target, message, pictures)
                        if store.replies(for: rootComment).map(\.id) == previousIDs {
                            await reloadReplies(rootComment)
                        }
                    }
                },
                submitWithMetadata: { target, message, pictures, metadata in
                    if let activeReply = dialogPath.last {
                        let previousIDs = store.dialogSnapshot(for: rootComment, reply: activeReply).items.map(\.id)
                        if let submitReplyWithMetadata {
                            try await submitReplyWithMetadata(target, message, pictures, metadata)
                        } else {
                            try await submitReply(target, message, pictures)
                        }
                        if store.dialogSnapshot(for: rootComment, reply: activeReply).items.map(\.id) == previousIDs {
                            await reloadDialog(rootComment, activeReply)
                        }
                    } else {
                        let previousIDs = store.replies(for: rootComment).map(\.id)
                        if let submitReplyWithMetadata {
                            try await submitReplyWithMetadata(target, message, pictures, metadata)
                        } else {
                            try await submitReply(target, message, pictures)
                        }
                        if store.replies(for: rootComment).map(\.id) == previousIDs {
                            await reloadReplies(rootComment)
                        }
                    }
                }
            )
            .allowsHitTesting(false)
        }
    }

    private func dismissSheet() {
        if let splitSheetDismiss {
            splitSheetDismiss()
        } else {
            dismiss()
        }
    }

    private func showDialog(_ reply: Comment) {
        dialogPath.append(reply)
    }

    private func openReplyComposer(for parent: Comment) {
        composerTarget = .reply(root: rootComment, parent: parent)
    }

    private var replyComposerAction: (Comment) -> Void {
        return { parent in openReplyComposer(for: parent) }
    }

    private func richCommentDraftBinding(for target: DynamicCommentComposerTarget) -> Binding<RichCommentDraft> {
        richCommentDrafts.binding(for: target)
    }
}
