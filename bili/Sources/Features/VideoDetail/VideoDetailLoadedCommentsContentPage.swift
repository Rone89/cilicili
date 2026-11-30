import SwiftUI

struct VideoDetailLoadedCommentsContentPage: View {
    let viewModel: VideoDetailViewModel
    let onReply: (Comment) -> Void
    var onReplyInThread: ((Comment, Comment) -> Void)? = nil
    let onComposeReply: ((Comment) -> Void)?
    var onOpenCommentComposer: (() -> Void)? = nil

    var body: some View {
        VideoDetailEmbeddedCommentsSection(
            viewModel: viewModel,
            onReply: onReply,
            onReplyInThread: onReplyInThread,
            onComposeReply: onComposeReply,
            onOpenCommentComposer: onOpenCommentComposer
        )
        .padding(.top, 0)
    }
}
