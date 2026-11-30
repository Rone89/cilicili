import SwiftUI

struct CommentRowReplyPreviewSection: View {
    @Environment(\.commentInlineReplyExpandThreshold) private var inlineReplyExpandThreshold
    let display: VideoDetailCommentDisplayModel
    let isEnabled: Bool
    let showReplies: () -> Void
    var showReplyInThread: ((Comment) -> Void)? = nil
    let replyToComment: ((Comment) -> Void)?

    var body: some View {
        if display.visibleReplyCount > 0 {
            let resolution = CommentInlineReplyExpandPolicy.resolve(
                embeddedReplies: display.replyPreviews,
                visibleReplyCount: display.visibleReplyCount,
                threshold: inlineReplyExpandThreshold
            )
            CommentReplyPreviewContainer(
                replyCount: display.visibleReplyCount,
                isUpReplied: display.isUpReplied,
                showsPreview: !resolution.visibleReplies.isEmpty,
                showsReplyCountAction: resolution.showsReplyCountAction,
                showReplies: showReplies
            ) {
                ForEach(resolution.visibleReplies) { reply in
                    ReplyPreviewRow(
                        reply: reply,
                        isFullyExpandedInline: resolution.isFullyExpandedInline,
                        replyToComment: replyToComment,
                        showReplies: {
                            if let showReplyInThread {
                                showReplyInThread(reply)
                            } else {
                                showReplies()
                            }
                        }
                    )
                }
            }
            .disabled(!isEnabled)
        }
    }
}
