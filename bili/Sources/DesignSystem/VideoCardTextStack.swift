import SwiftUI

struct VideoCardTextStack: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let display: VideoCardDisplayModel
    let showsPublishTimeInAuthorRow: Bool
    let showsAuthorIdentity: Bool
    let usesGenericAuthorIcon: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            titleLabel
            authorRow
        }
    }

    private var titleLabel: some View {
        StableVideoTitleText(display.title, style: .homeCompact)
            .frame(
                minHeight: StableVideoTitleText.minimumTwoLineHeight(
                    for: .homeCompact,
                    dynamicTypeSize: dynamicTypeSize
                ),
                alignment: .topLeading
            )
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var authorRow: some View {
        HStack(spacing: 5) {
            if showsAuthorIdentity {
                authorIdentityIcon

                Text(display.authorName)
                    .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                    .foregroundStyle(CommentPalette.authorName)
                    .lineLimit(1)
            }

            if showsPublishTimeInAuthorRow {
                if showsAuthorIdentity {
                    Spacer(minLength: 6)
                }

                Text(display.publishTimeText)
                    .appTypography(.homeCardMeta, fallback: .caption)
                    .monospacedDigit()
                    .foregroundStyle(CommentPalette.secondaryMeta)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var authorIdentityIcon: some View {
        if usesGenericAuthorIcon {
            BilibiliUPBadge(size: 14, color: CommentPalette.secondaryMeta)
        } else {
            AvatarRemoteImage(urlString: display.avatarURLString, pixelSize: 48) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            .frame(width: 16, height: 16)
            .clipShape(Circle())
            .mediaShadow(.subtle)
        }
    }
}
