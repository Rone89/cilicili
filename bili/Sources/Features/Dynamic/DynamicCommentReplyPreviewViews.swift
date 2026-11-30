import SwiftUI

struct DynamicReplyPreviewRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey)
    private var longPressCommentActionsEnabled = false
    @Environment(\.commentContentOwnerMID) private var contentOwnerMID
    let reply: Comment
    var isFullyExpandedInline: Bool = false
    var replyAction: (() -> Void)? = nil
    let showReplies: () -> Void

    var body: some View {
        DynamicCommentText(
            content: reply.content,
            font: .caption,
            textColor: CommentPalette.bodyText,
            emoteSize: 18,
            leadingName: reply.member?.uname ?? "Unknown",
            leadingNameColor: CommentPalette.previewAuthorName,
            showsLeadingUPBadge: isContentOwnerReply,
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

    private var commentTapAction: () -> Void {
        showReplies
    }
}

struct DynamicCommentReplyPreviewContainer<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 10)
        .background(alignment: .leading) {
            Capsule()
                .fill(Color(uiColor: .separator).opacity(0.65))
                .frame(width: 2)
                .padding(.vertical, 2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}
