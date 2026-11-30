import SwiftUI

struct CommentDialogSheet: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    @Environment(\.dismiss) private var dismiss
    @Environment(\.videoDetailSplitSheetDismiss) private var splitSheetDismiss
    let rootComment: Comment
    let focusReply: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let reloadDialog: (Comment, Comment) async -> Void
    let loadMoreDialog: (Comment, Comment) async -> Void
    let actions: CommentDialogSheetActions
    let composerExtras: RichCommentComposerExtras?
    let submitReply: (DynamicCommentComposerTarget, String, [DynamicCommentImage]?) async throws -> Void
    let submitReplyWithMetadata: (
        (DynamicCommentComposerTarget, String, [DynamicCommentImage]?, RichCommentSubmissionMetadata) async throws -> Void
    )?
    @State private var composerTarget: DynamicCommentComposerTarget?
    @StateObject private var richCommentDrafts = RichCommentDraftStore()
    @StateObject private var commentActionCoordinator = CommentActionCoordinator()

    init(
        rootComment: Comment,
        focusReply: Comment,
        store: VideoDetailCommentThreadRenderStore,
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
        self.focusReply = focusReply
        self.store = store
        self.reloadDialog = reloadDialog
        self.loadMoreDialog = loadMoreDialog
        self.composerExtras = composerExtras
        self.submitReply = submitReply
        self.submitReplyWithMetadata = submitReplyWithMetadata
        actions = CommentDialogSheetActionsBuilder(
            rootComment: rootComment,
            focusReply: focusReply,
            loadDialog: loadDialog
        )
        .actions
    }

    var body: some View {
        CommentOwnerProfileNavigationContainer {
            CommentDialogPageView(
                rootComment: rootComment,
                focusReply: focusReply,
                store: store,
                actions: actions,
                reloadDialog: reloadDialog,
                loadMoreDialog: loadMoreDialog
            )
        }
        .environment(\.videoCommentReplyComposerAction, replyComposerAction)
        .environment(\.commentReplyChainProvider) { target in
            let combined = store.dialogSnapshot(for: rootComment, reply: focusReply).items.map(\.reply)
                + store.replies(for: rootComment)
            return CommentReplyTreeBuilder.replyChain(
                endingAt: target,
                in: combined,
                rootComment: rootComment
            )
        }
        .commentActionModals(
            coordinator: commentActionCoordinator,
            libraryStore: dependencies.libraryStore
        )
        .commentSheetPresentation(
            onDismiss: {
                if let splitSheetDismiss {
                    splitSheetDismiss()
                } else {
                    dismiss()
                }
            },
            onRefresh: { Task { await reloadDialog(rootComment, focusReply) } }
        )
        .background {
            RichCommentComposerPresenter(
                target: $composerTarget,
                draft: richCommentDraftBinding,
                api: dependencies.api,
                horizontalPadding: dependencies.libraryStore.standardPageHorizontalInset,
                extras: composerExtras,
                submit: { target, message, pictures in
                    let previousIDs = dialogReplyIDs
                    try await submitReply(target, message, pictures)
                    if dialogReplyIDs == previousIDs {
                        await reloadDialog(rootComment, focusReply)
                    }
                },
                submitWithMetadata: { target, message, pictures, metadata in
                    let previousIDs = dialogReplyIDs
                    if let submitReplyWithMetadata {
                        try await submitReplyWithMetadata(target, message, pictures, metadata)
                    } else {
                        try await submitReply(target, message, pictures)
                    }
                    if dialogReplyIDs == previousIDs {
                        await reloadDialog(rootComment, focusReply)
                    }
                }
            )
            .allowsHitTesting(false)
        }
    }

    private var dialogReplyIDs: [Int] {
        store.dialogSnapshot(for: rootComment, reply: focusReply).items.map(\.id)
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

    private func scrollToFocusedReply(using proxy: ScrollViewProxy) {
        guard dialogReplyIDs.contains(focusReply.id) else { return }
        DispatchQueue.main.async {
            proxy.scrollTo(focusReply.id, anchor: .center)
        }
    }
}

struct CommentDialogPageView: View {
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    let rootComment: Comment
    let focusReply: Comment
    @ObservedObject var store: VideoDetailCommentThreadRenderStore
    let actions: CommentDialogSheetActions
    let reloadDialog: (Comment, Comment) async -> Void
    let loadMoreDialog: (Comment, Comment) async -> Void
    @State private var didScrollOnLoad = false

    init(
        rootComment: Comment,
        focusReply: Comment,
        store: VideoDetailCommentThreadRenderStore,
        actions: CommentDialogSheetActions,
        reloadDialog: @escaping (Comment, Comment) async -> Void,
        loadMoreDialog: @escaping (Comment, Comment) async -> Void = { _, _ in }
    ) {
        self.rootComment = rootComment
        self.focusReply = focusReply
        self.store = store
        self.actions = actions
        self.reloadDialog = reloadDialog
        self.loadMoreDialog = loadMoreDialog
    }

    init(
        rootComment: Comment,
        focusReply: Comment,
        store: VideoDetailCommentThreadRenderStore,
        loadDialog: @escaping (Comment, Comment) async -> Void,
        reloadDialog: @escaping (Comment, Comment) async -> Void,
        loadMoreDialog: @escaping (Comment, Comment) async -> Void = { _, _ in }
    ) {
        self.rootComment = rootComment
        self.focusReply = focusReply
        self.store = store
        self.reloadDialog = reloadDialog
        self.loadMoreDialog = loadMoreDialog
        actions = CommentDialogSheetActionsBuilder(
            rootComment: rootComment,
            focusReply: focusReply,
            loadDialog: loadDialog
        )
        .actions
    }

    var body: some View {
        let horizontalPadding = standardHorizontalInset
        let snapshot = store.dialogSnapshot(for: rootComment, reply: focusReply)
        let replyIDs = snapshot.items.map(\.id)

        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CommentReplyRootView(comment: rootComment)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, 14)

                    Divider()

                    CommentDialogContent(
                        rootComment: rootComment,
                        focusReply: focusReply,
                        store: store,
                        reloadDialog: reloadDialog,
                        loadMoreDialog: loadMoreDialog
                    )
                }
            }
            .defersRemoteImageLoadsDuringFastScroll()
            .hiddenInlineNavigationTitle()
            .nativeTopScrollEdgeEffect()
            .commentSheetLoadLifecycle(revision: store.contentRevision, load: actions.load)
            .onAppear {
                scrollToFocusedReply(using: proxy, replyIDs: replyIDs, animated: false)
            }
            .onChange(of: replyIDs) { _, newIDs in
                scrollToFocusedReply(using: proxy, replyIDs: newIDs, animated: true)
            }
            .task(id: "\(focusReply.id)-\(snapshot.state)-\(replyIDs.count)") {
                guard !didScrollOnLoad,
                      replyIDs.contains(focusReply.id)
                else { return }
                let isLoaded = snapshot.state == .loaded
                try? await Task.sleep(for: .milliseconds(isLoaded ? 140 : 90))
                guard !Task.isCancelled else { return }
                if isLoaded {
                    didScrollOnLoad = true
                }
                scrollToFocusedReply(using: proxy, replyIDs: replyIDs, animated: isLoaded)
            }
        }
    }

    private func scrollToFocusedReply(
        using proxy: ScrollViewProxy,
        replyIDs: [Int],
        animated: Bool
    ) {
        guard replyIDs.contains(focusReply.id) else { return }
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(focusReply.id, anchor: .center)
                }
            } else {
                proxy.scrollTo(focusReply.id, anchor: .center)
            }
        }
    }
}
