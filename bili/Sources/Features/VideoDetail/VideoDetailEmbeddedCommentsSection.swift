import SwiftUI

struct VideoDetailEmbeddedCommentsSection: View {
    let viewModel: VideoDetailViewModel
    let renderPack: VideoDetailEmbeddedCommentsSectionRenderPack

    init(
        viewModel: VideoDetailViewModel,
        onReply: @escaping (Comment) -> Void,
        onReplyInThread: ((Comment, Comment) -> Void)? = nil,
        onComposeReply: ((Comment) -> Void)?,
        onOpenCommentComposer: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        renderPack = VideoDetailEmbeddedCommentsSectionRenderPack(
            viewModel: viewModel,
            onReply: onReply,
            onReplyInThread: onReplyInThread,
            onComposeReply: onComposeReply,
            onOpenCommentComposer: onOpenCommentComposer
        )
    }

    var body: some View {
        CommentsSectionView(
            store: renderPack.store,
            style: .plain,
            maxVisibleComments: nil,
            autoLoads: true,
            actions: renderPack.actions,
            verticalPadding: 0
        )
        .environment(\.commentContentOwnerMID, viewModel.detail.owner?.mid)
    }
}
