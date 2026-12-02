import SwiftUI

struct DynamicCommentsSheetContent: View {
    @ObservedObject var viewModel: DynamicCommentsViewModel
    let highlightedCommentID: Int?
    let selectSort: @MainActor @Sendable (CommentSort) -> Void
    let showReplies: (Comment) -> Void
    var showReplyInThread: ((Comment, Comment) -> Void)? = nil
    var contentHorizontalPadding: CGFloat = 14
    var dividerHorizontalPadding: CGFloat? = nil
    var showsInlineComposer: Bool = true
    var openCommentComposer: (() -> Void)? = nil
    var replyToComment: ((Comment, Comment) -> Void)? = nil

    private var resolvedDividerHorizontalPadding: CGFloat {
        dividerHorizontalPadding ?? contentHorizontalPadding
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DynamicCommentsHeader(
                selectedSort: Binding(
                    get: { viewModel.selectedSort },
                    set: selectSort
                ),
                canCompose: viewModel.canLoadComments,
                showsInlineComposer: showsInlineComposer,
                commentCount: viewModel.displayedReplyCount,
                openCommentComposer: openCommentComposer
            )
            .padding(.horizontal, contentHorizontalPadding)
            .padding(.top, 4)
            .padding(.bottom, 6)

            DynamicCommentsListContent(
                viewModel: viewModel,
                highlightedCommentID: highlightedCommentID,
                showReplies: showReplies,
                showReplyInThread: showReplyInThread,
                contentHorizontalPadding: contentHorizontalPadding,
                dividerHorizontalPadding: resolvedDividerHorizontalPadding,
                replyToComment: replyToComment
            )
        }
    }
}
