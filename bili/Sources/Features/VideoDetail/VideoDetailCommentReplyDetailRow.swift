import SwiftUI

struct CommentReplyDetailRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey)
    private var longPressCommentActionsEnabled = false
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.videoCommentReplyComposerAction) private var replyToComment
    let item: VideoDetailCommentReplyDisplayItem
    let isHighlighted: Bool
    var avatarSize: CGFloat = CommentRowMetrics.subReplyAvatarSize
    let showDialog: (() -> Void)?

    private var reply: Comment { item.reply }
    private var display: VideoDetailCommentDisplayModel { item.display }

    init(
        item: VideoDetailCommentReplyDisplayItem,
        isHighlighted: Bool = false,
        avatarSize: CGFloat = CommentRowMetrics.subReplyAvatarSize,
        showDialog: (() -> Void)?
    ) {
        self.item = item
        self.isHighlighted = isHighlighted
        self.avatarSize = avatarSize
        self.showDialog = showDialog
    }

    var body: some View {
        DynamicCommentFullRowReplyTarget(
            action: commentTapAction,
            accessibilityLabel: "回复 \(display.authorName) 的评论"
        ) {
            HStack(alignment: .top, spacing: 10) {
                CommentAvatar(
                    urlString: display.avatarURLString,
                    owner: display.authorOwner,
                    size: avatarSize
                )

                VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    CommentAuthorIdentity(
                        name: display.authorName,
                        owner: display.authorOwner,
                        isVIP: display.isVIPAuthor
                    )

                    if !display.timeText.isEmpty {
                        Text(display.timeText)
                            .appTypography(.commentMeta, fallback: .caption)
                            .foregroundStyle(CommentPalette.secondaryMeta)
                            .monospacedDigit()
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 8)

                    CommentLikeButton(comment: reply)
                }

                CommentTranslatableBodyView(
                    comment: reply,
                    font: .subheadline,
                    textColor: CommentPalette.bodyText,
                    emoteSize: 20,
                    typographyRole: .commentBody,
                    onNonLinkTap: commentTapAction
                )
                    .padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)

                if !display.pictures.isEmpty {
                    CommentImageButton(
                        images: display.pictures,
                        transitionScope: reply.id.description
                    )
                    .padding(.top, 8)
                }

                if let showDialog {
                    Button(action: showDialog) {
                        CommentInlineActionLabel(
                            title: "查看对话",
                            systemImage: "text.bubble"
                        )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(CommentPalette.replyAction)
                    .padding(.top, 8)
                }
                }
            }
        }
        .padding(.vertical, 10)
        .commentHighlightFlash(isHighlighted: isHighlighted, tintColor: appTintColor, steadyOpacity: 0.0)
        .commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled,
            text: reply.content?.message,
            copyTitle: "复制评论",
            replyAction: replyAction,
            comment: reply
        )
    }

    private var replyAction: (() -> Void)? {
        replyToComment.map { action in { action(reply) } }
    }

    private var commentTapAction: (() -> Void)? {
        guard !longPressCommentActionsEnabled, let replyAction else { return nil }
        return replyAction
    }
}
