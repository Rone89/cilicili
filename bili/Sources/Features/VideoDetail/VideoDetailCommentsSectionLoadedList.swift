import SwiftUI

struct CommentsSectionLoadedList: View {
    @ObservedObject var store: VideoDetailCommentsRenderStore
    let style: CommentSectionStyle
    let horizontalPadding: CGFloat
    let maxVisibleComments: Int?
    let actions: VideoDetailCommentsSectionActions

    private var visibleCommentItems: [VideoDetailCommentDisplayItem] {
        guard let maxVisibleComments else { return store.commentItems }
        return Array(store.commentItems.prefix(maxVisibleComments))
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(visibleCommentItems) { item in
                CommentRow(
                    item: item,
                    style: style,
                    showReplies: {
                        actions.showReplies(item.comment)
                    },
                    showReplyInThread: { targetReply in
                        actions.showReply(item.comment, targetReply: targetReply)
                    },
                    replyToComment: actions.replyToComment
                )
                .equatable()
                .padding(.horizontal, horizontalPadding)

                Divider()
                    .padding(.leading, horizontalPadding + CommentRowMetrics.contentLeadingOffset)
                    .padding(.trailing, horizontalPadding)
            }

            CommentsSectionLoadedListFooter(
                store: store,
                style: style,
                horizontalPadding: horizontalPadding,
                maxVisibleComments: maxVisibleComments,
                showAllComments: actions.showAllComments,
                loadMoreComments: actions.loadMoreComments
            )
        }
    }
}
