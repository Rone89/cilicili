import SwiftUI

struct CommentDialogRow: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey)
    private var longPressCommentActionsEnabled = false
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.videoCommentReplyComposerAction) private var replyToComment
    @Environment(\.videoDetailStandardHorizontalInset) private var standardHorizontalInset
    let item: VideoDetailCommentDialogDisplayItem
    let isFocused: Bool

    private var reply: Comment { item.reply }
    private var display: VideoDetailCommentDisplayModel { item.display }

    init(item: VideoDetailCommentDialogDisplayItem, isFocused: Bool) {
        self.item = item
        self.isFocused = isFocused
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
                    size: CommentRowMetrics.subReplyAvatarSize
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
                        DynamicCommentImageGrid(images: display.pictures)
                            .padding(.top, 8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, standardHorizontalInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .commentHighlightFlash(
            isHighlighted: isFocused,
            tintColor: appTintColor,
            steadyOpacity: 0.06
        )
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
