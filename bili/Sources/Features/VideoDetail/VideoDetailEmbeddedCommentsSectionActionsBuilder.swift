import Foundation

@MainActor
struct VideoDetailEmbeddedCommentsSectionActionsBuilder {
    let viewModel: VideoDetailViewModel
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let onComposeReply: ((Comment) -> Void)?
    var onOpenCommentComposer: (() -> Void)? = nil

    var actions: VideoDetailCommentsSectionActions {
        VideoDetailCommentsSectionActions(
            beginInitialCommentsLoad: { [weak viewModel] in
                viewModel?.beginInitialCommentsLoadIfNeeded()
            },
            selectCommentSort: { [weak viewModel] sort in
                guard let viewModel else { return }
                await viewModel.selectCommentSort(sort)
            },
            retryComments: { [weak viewModel] in
                guard let viewModel else { return }
                await viewModel.retryComments()
            },
            loadMoreComments: { [weak viewModel] in
                guard let viewModel else { return }
                await viewModel.loadMoreComments()
            },
            loadFoldedComments: { [weak viewModel] in
                guard let viewModel else { return }
                await viewModel.loadFoldedComments()
            },
            showReplies: { comment in
                onReply(comment)
            },
            showReplyInThread: onReplyInThread,
            replyToComment: onComposeReply,
            openCommentComposer: onOpenCommentComposer,
            showAllComments: nil,
            hydrateReplyPreviews: { [weak viewModel] comment in
                viewModel?.hydrateReplyPreviewsIfNeeded(for: comment)
            }
        )
    }
}
