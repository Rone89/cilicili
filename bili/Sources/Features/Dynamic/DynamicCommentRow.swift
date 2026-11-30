import SwiftUI

struct DynamicCommentRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey)
    private var longPressCommentActionsEnabled = false
    @Environment(\.commentInlineReplyExpandThreshold) private var inlineReplyExpandThreshold
    @State private var isTextExpanded = false
    let item: DynamicCommentRowItem
    let showReplies: () -> Void
    let showReplyInThread: ((Comment) -> Void)?
    let replyToComment: ((Comment, Comment) -> Void)?

    private var comment: Comment {
        item.comment
    }

    private var display: DynamicCommentRowDisplayModel {
        item.display
    }

    init(
        item: DynamicCommentRowItem,
        showReplies: @escaping () -> Void,
        showReplyInThread: ((Comment) -> Void)? = nil,
        replyToComment: ((Comment, Comment) -> Void)? = nil
    ) {
        self.item = item
        self.showReplies = showReplies
        self.showReplyInThread = showReplyInThread
        self.replyToComment = replyToComment
    }

    var body: some View {
        sharedCommentLayout
    }

    private var replyAction: (() -> Void)? {
        guard let replyToComment else { return nil }
        return { replyToComment(comment, comment) }
    }

    private var contentReplyAction: (() -> Void)? {
        if let replyAction {
            guard !longPressCommentActionsEnabled else { return nil }
            return replyAction
        }
        return showReplies
    }

    private var sharedCommentLayout: some View {
        CommentRowLayout(
            fullRowReplyAction: contentReplyAction,
            fullRowReplyAccessibilityLabel: "回复 \(display.authorName) 的评论"
        ) {
            DynamicCommentAvatar(
                urlString: display.avatarURLString,
                owner: display.authorOwner,
                size: CommentRowMetrics.avatarSize
            )
        } header: {
            DynamicCommentRowHeader(
                comment: comment,
                display: display
            )
        } bodyContent: {
            CommentTranslatableBodyView(
                comment: comment,
                font: .subheadline,
                textColor: CommentPalette.bodyText,
                emoteSize: 21,
                typographyRole: .commentBody,
                onNonLinkTap: contentReplyAction,
                onExpand: isTextExpanded ? nil : { isTextExpanded = true }
            )
            .frame(maxWidth: .infinity, alignment: .leading)
        } media: {
            DynamicCommentImageGrid(images: display.pictures)
        } reply: {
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
                        DynamicReplyPreviewRow(
                            reply: reply,
                            isFullyExpandedInline: resolution.isFullyExpandedInline,
                            replyAction: replyToComment.map { action in
                                { action(comment, reply) }
                            },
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
                .dynamicCommentHitArea(.control)
            }
        }
        .commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled,
            text: comment.content?.message,
            copyTitle: "复制评论",
            replyAction: replyAction,
            comment: comment
        )
    }
}
