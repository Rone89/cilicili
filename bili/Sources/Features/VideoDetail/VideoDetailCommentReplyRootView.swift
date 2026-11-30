import SwiftUI

struct CommentReplyRootView: View {
    @AppStorage(CommentInteractionSettings.longPressActionsEnabledKey)
    private var longPressCommentActionsEnabled = false
    @Environment(\.videoCommentReplyComposerAction) private var replyToComment
    let comment: Comment
    private let display: CommentRowDisplayModel

    init(comment: Comment) {
        self.comment = comment
        self.display = CommentRowDisplayModel(comment: comment)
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
                    size: CommentRowMetrics.replyRootAvatarSize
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

                    CommentLikeButton(comment: comment)
                }

                CommentTranslatableBodyView(
                    comment: comment,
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
                        transitionScope: comment.id.description
                    )
                    .padding(.top, 8)
                }
                }
            }
        }
        .padding(.vertical, 12)
        .commentActionsMenu(
            longPressEnabled: longPressCommentActionsEnabled,
            text: comment.content?.message,
            copyTitle: "复制评论",
            replyAction: replyAction,
            comment: comment
        )
    }

    private var replyAction: (() -> Void)? {
        replyToComment.map { action in { action(comment) } }
    }

    private var commentTapAction: (() -> Void)? {
        guard !longPressCommentActionsEnabled, let replyAction else { return nil }
        return replyAction
    }
}
