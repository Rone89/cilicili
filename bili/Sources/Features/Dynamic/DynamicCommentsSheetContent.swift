import SwiftUI

struct DynamicCommentsSheetContent: View {
    @ObservedObject var viewModel: DynamicCommentsViewModel
    let highlightedCommentID: Int?
    let selectSort: @MainActor @Sendable (CommentSort) -> Void
    let showReplies: (Comment) -> Void
    var showReplyInThread: ((Comment, Comment) -> Void)? = nil
    var dividerHorizontalPadding: CGFloat = 14
    var openCommentComposer: (() -> Void)? = nil
    var replyToComment: ((Comment, Comment) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DynamicCommentsHeader(
                selectedSort: Binding(
                    get: { viewModel.selectedSort },
                    set: selectSort
                ),
                canCompose: viewModel.canLoadComments,
                openCommentComposer: openCommentComposer
            )
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 6)

            DynamicCommentsListContent(
                viewModel: viewModel,
                highlightedCommentID: highlightedCommentID,
                showReplies: showReplies,
                showReplyInThread: showReplyInThread,
                dividerHorizontalPadding: dividerHorizontalPadding,
                replyToComment: replyToComment
            )
        }
    }
}
