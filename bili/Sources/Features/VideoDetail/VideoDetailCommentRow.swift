import SwiftUI

struct CommentRow: View, Equatable {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey)
    private var longPressCommentActionsEnabled = false
    let item: VideoDetailCommentDisplayItem
    let style: CommentSectionStyle
    let showReplies: () -> Void
    let showReplyInThread: ((Comment) -> Void)?
    let replyToComment: ((Comment) -> Void)?
    let onExpandText: (() -> Void)?

    private var comment: Comment { item.comment }
    private var display: VideoDetailCommentDisplayModel { item.display }

    init(
        item: VideoDetailCommentDisplayItem,
        style: CommentSectionStyle,
        showReplies: @escaping () -> Void,
        showReplyInThread: ((Comment) -> Void)? = nil,
        replyToComment: ((Comment) -> Void)? = nil,
        onExpandText: (() -> Void)? = nil
    ) {
        self.item = item
        self.style = style
        self.showReplies = showReplies
        self.showReplyInThread = showReplyInThread
        self.replyToComment = replyToComment
        self.onExpandText = onExpandText
    }

    static func == (lhs: CommentRow, rhs: CommentRow) -> Bool {
        lhs.item == rhs.item
            && lhs.style == rhs.style
            && lhs.longPressCommentActionsEnabled == rhs.longPressCommentActionsEnabled
            && (lhs.showReplyInThread != nil) == (rhs.showReplyInThread != nil)
            && (lhs.replyToComment != nil) == (rhs.replyToComment != nil)
            && (lhs.onExpandText != nil) == (rhs.onExpandText != nil)
    }

    var body: some View {
        CommentRowLayout(
            fullRowReplyAction: commentTapAction,
            fullRowReplyAccessibilityLabel: "回复 \(display.authorName) 的评论"
        ) {
            CommentAvatar(
                urlString: display.avatarURLString,
                owner: display.authorOwner,
                size: CommentRowMetrics.avatarSize
            )
        } header: {
            CommentRowHeader(comment: comment, display: display)
        } bodyContent: {
            CommentTranslatableBodyView(
                comment: comment,
                font: .subheadline,
                textColor: CommentPalette.bodyText,
                emoteSize: 21,
                typographyRole: .commentBody,
                onNonLinkTap: commentTapAction,
                onExpand: onExpandText
            )
                .fixedSize(horizontal: false, vertical: true)
        } media: {
            CommentImageButton(
                images: display.pictures,
                transitionScope: comment.id.description
            )
        } reply: {
            CommentRowReplyPreviewSection(
                display: display,
                isEnabled: style.showsReplyPreviewContainer,
                showReplies: showReplies,
                showReplyInThread: showReplyInThread,
                replyToComment: replyToComment
            )
        }
        .commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled,
            text: comment.content?.message,
            copyTitle: "复制评论",
            replyAction: replyAction,
            comment: comment
        )
    }

    private var commentTapAction: (() -> Void)? {
        guard !longPressCommentActionsEnabled, let replyAction else { return nil }
        return replyAction
    }

    private var replyAction: (() -> Void)? {
        replyToComment.map { action in { action(comment) } }
    }
}
