import Foundation

@MainActor
struct VideoDetailEmbeddedCommentsSectionRenderPack {
    let store: VideoDetailCommentsRenderStore
    let actions: VideoDetailCommentsSectionActions

    init(
        viewModel: VideoDetailViewModel,
        onReply: @escaping (Comment) -> Void,
        onReplyInThread: ((Comment, Comment) -> Void)? = nil,
        onComposeReply: ((Comment) -> Void)?,
        onOpenCommentComposer: (() -> Void)? = nil
    ) {
        store = viewModel.commentsRenderStore
        actions = VideoDetailEmbeddedCommentsSectionActionsBuilder(
            viewModel: viewModel,
            onReply: onReply,
            onReplyInThread: onReplyInThread,
            onComposeReply: onComposeReply,
            onOpenCommentComposer: onOpenCommentComposer
        )
        .actions
    }
}
