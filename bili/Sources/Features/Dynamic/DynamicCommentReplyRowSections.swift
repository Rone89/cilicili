import SwiftUI

struct DynamicCommentReplyAuthorLine: View {
    let comment: Comment
    let display: DynamicCommentRowDisplayModel
    let showsLike: Bool
    var avatarHeight: CGFloat = 36

    var body: some View {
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

            if showsLike {
                Spacer(minLength: 8)
                CommentLikeButton(comment: comment)
            }
        }
    }
}

struct DynamicCommentReplyBody: View {
    let comment: Comment
    let display: DynamicCommentRowDisplayModel

    var body: some View {
        DynamicCommentText(
            content: comment.content,
            font: .subheadline,
            textColor: CommentPalette.bodyText,
            emoteSize: 22,
            typographyRole: .commentBody
        )
        DynamicCommentImageGrid(images: display.pictures)
    }
}
