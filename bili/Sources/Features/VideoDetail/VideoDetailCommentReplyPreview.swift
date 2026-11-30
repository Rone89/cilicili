import SwiftUI

struct ReplyPreviewRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey)
    private var longPressCommentActionsEnabled = false
    @Environment(\.commentContentOwnerMID) private var contentOwnerMID
    let reply: Comment
    var isFullyExpandedInline: Bool = false
    let replyToComment: ((Comment) -> Void)?
    let showReplies: () -> Void

    init(
        reply: Comment,
        isFullyExpandedInline: Bool = false,
        replyToComment: ((Comment) -> Void)? = nil,
        showReplies: @escaping () -> Void
    ) {
        self.reply = reply
        self.isFullyExpandedInline = isFullyExpandedInline
        self.replyToComment = replyToComment
        self.showReplies = showReplies
    }

    var body: some View {
        CommentBodyText(
            content: reply.content,
            font: .caption,
            textColor: CommentPalette.bodyText,
            emoteSize: 18,
            leadingName: reply.member?.uname ?? "Unknown",
            leadingNameColor: CommentPalette.previewAuthorName,
            showsLeadingUPBadge: isContentOwnerReply,
            showsLinkButtons: false,
            typographyRole: .metadata,
            leadingNameTypographyRole: .commentPreviewAuthor,
            onNonLinkTap: commentTapAction
        )
            .lineLimit(isFullyExpandedInline ? nil : 2)
            .fixedSize(horizontal: false, vertical: true)
            .commentActionsMenu(
                longPressEnabled: longPressCommentActionsEnabled,
                text: reply.content?.message,
                copyTitle: "复制评论",
                replyAction: replyAction,
                comment: reply
            )
    }

    private var isContentOwnerReply: Bool {
        guard let contentOwnerMID, contentOwnerMID > 0 else { return false }
        return reply.member?.videoOwner?.mid == contentOwnerMID
    }

    private var replyAction: (() -> Void)? {
        replyToComment.map { action in { action(reply) } }
    }

    private var commentTapAction: () -> Void {
        showReplies
    }
}
