struct VideoDetailCommentsSectionActions {
    let beginInitialCommentsLoad: () -> Void
    let selectCommentSort: (CommentSort) async -> Void
    let retryComments: () async -> Void
    let loadMoreComments: () async -> Void
    let loadFoldedComments: () async -> Void
    let showReplies: (Comment) -> Void
    let showReplyInThread: ((Comment, Comment) -> Void)?
    let replyToComment: ((Comment) -> Void)?
    let openCommentComposer: (() -> Void)?
    let showAllComments: (() -> Void)?
    let hydrateReplyPreviews: ((Comment) -> Void)?

    init(
        beginInitialCommentsLoad: @escaping () -> Void,
        selectCommentSort: @escaping (CommentSort) async -> Void,
        retryComments: @escaping () async -> Void,
        loadMoreComments: @escaping () async -> Void,
        loadFoldedComments: @escaping () async -> Void = {},
        showReplies: @escaping (Comment) -> Void,
        showReplyInThread: ((Comment, Comment) -> Void)? = nil,
        replyToComment: ((Comment) -> Void)?,
        openCommentComposer: (() -> Void)?,
        showAllComments: (() -> Void)?,
        hydrateReplyPreviews: ((Comment) -> Void)? = nil
    ) {
        self.beginInitialCommentsLoad = beginInitialCommentsLoad
        self.selectCommentSort = selectCommentSort
        self.retryComments = retryComments
        self.loadMoreComments = loadMoreComments
        self.loadFoldedComments = loadFoldedComments
        self.showReplies = showReplies
        self.showReplyInThread = showReplyInThread
        self.replyToComment = replyToComment
        self.openCommentComposer = openCommentComposer
        self.showAllComments = showAllComments
        self.hydrateReplyPreviews = hydrateReplyPreviews
    }

    @MainActor
    func showReply(_ rootComment: Comment, targetReply: Comment) {
        if let showReplyInThread {
            showReplyInThread(rootComment, targetReply)
        } else {
            showReplies(rootComment)
        }
    }

    @MainActor
    func selectCommentSortAction(_ sort: CommentSort) {
        Task { await selectCommentSort(sort) }
    }

    @MainActor
    func retryCommentsAction() {
        Task { await retryComments() }
    }

    @MainActor
    func loadMoreCommentsAction() {
        Task { await loadMoreComments() }
    }

    @MainActor
    func loadFoldedCommentsAction() {
        Task { await loadFoldedComments() }
    }
}
