import SwiftUI

struct YouTubeStyleVideoFeedMetadataRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    let display: VideoCardDisplayModel
    let showsMetadataSummary: Bool
    let usesGenericAuthorIcon: Bool
    let placesViewAndPublishTimeTrailing: Bool
    var usesHomeTypography: Bool = false
    var titleLineLimit: Int? = nil

    private static let avatarSide: CGFloat = 34
    private static let authorBadgeSide: CGFloat = 12

    var body: some View {
        Group {
            if usesGenericAuthorIcon {
                VStack(alignment: .leading, spacing: usesHomeTypography ? 5 : 3) {
                    titleLabel
                    if usesAccessibilityLayout {
                        genericAuthorAccessibilityMetadata
                    } else if placesViewAndPublishTimeTrailing {
                        genericAuthorSplitMetadataRow
                    } else {
                        HStack(spacing: usesHomeTypography ? 4 : 3) {
                            BilibiliUPBadge(
                                size: usesHomeTypography ? 13 : Self.authorBadgeSide,
                                color: usesHomeTypography ? CommentPalette.secondaryMeta : .secondary
                            )

                            genericAuthorMetadataLabel
                        }
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    authorIdentityIcon
                        .padding(.top, 1)

                    VStack(alignment: .leading, spacing: usesHomeTypography ? 4 : 3) {
                        titleLabel
                        avatarMetadataView
                    }
                }
            }
        }
        .frame(minHeight: usesGenericAuthorIcon ? nil : Self.avatarSide, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var titleLabel: some View {
        let resolvedLineLimit = usesAccessibilityLayout
            ? max(titleLineLimit ?? 2, 2)
            : (titleLineLimit ?? 1)
        return StableVideoTitleText(
            display.title,
            style: usesHomeTypography ? .homeHeadline : .feedHeadline,
            lineLimit: resolvedLineLimit
        )
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var avatarMetadataView: some View {
        if usesHomeTypography {
            if usesAccessibilityLayout {
                VStack(alignment: .leading, spacing: 2) {
                    if !genericAuthorLeadingMetadataText.isEmpty {
                        Text(genericAuthorLeadingMetadataText)
                            .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                            .foregroundStyle(CommentPalette.authorName)
                            .lineLimit(2)
                    }

                    if !trailingMetadataText.isEmpty {
                        Text(trailingMetadataText)
                            .appTypography(.homeCardMeta, fallback: .caption)
                            .monospacedDigit()
                            .foregroundStyle(CommentPalette.secondaryMeta)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if placesViewAndPublishTimeTrailing {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !genericAuthorLeadingMetadataText.isEmpty {
                        Text(genericAuthorLeadingMetadataText)
                            .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                            .foregroundStyle(CommentPalette.authorName)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .layoutPriority(1)
                    }

                    if !trailingMetadataText.isEmpty {
                        Spacer(minLength: 6)

                        Text(trailingMetadataText)
                            .appTypography(.homeCardMeta, fallback: .caption)
                            .monospacedDigit()
                            .foregroundStyle(CommentPalette.secondaryMeta)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(metadataText)
                    .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(CommentPalette.authorName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            metadataLabel
        }
    }

    private var metadataLabel: some View {
        Text(metadataText)
            .appTypography(.metadata, fallback: .caption.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(usesAccessibilityLayout ? 2 : 1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var genericAuthorMetadataLabel: some View {
        Text(genericAuthorMetadataText)
            .appTypography(
                usesHomeTypography ? .homeCardAuthor : .metadata,
                fallback: .caption.weight(.medium)
            )
            .monospacedDigit()
            .foregroundStyle(usesHomeTypography ? CommentPalette.authorName : .secondary)
            .lineLimit(usesAccessibilityLayout ? 2 : 1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var metadataText: String {
        showsMetadataSummary ? display.metadataSummaryText : display.authorName
    }

    private var genericAuthorMetadataText: String {
        guard showsMetadataSummary else { return display.authorName }

        return [
            display.authorName,
            display.recommendReasonText.isEmpty ? nil : display.recommendReasonText,
            display.viewText.isEmpty ? nil : "\(display.viewText)次观看",
            display.publishTimeText
        ]
        .compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        .joined(separator: " · ")
    }

    private var genericAuthorLeadingMetadataText: String {
        [
            display.authorName,
            display.recommendReasonText.isEmpty ? nil : display.recommendReasonText
        ]
        .compactMap { value in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        .joined(separator: " · ")
    }

    private var trailingMetadataText: String {
        guard showsMetadataSummary else { return "" }

        return [
            display.viewText.isEmpty ? nil : "\(display.viewText)次观看",
            display.publishTimeText.isEmpty ? nil : display.publishTimeText
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }

    @ViewBuilder
    private var genericAuthorSplitMetadataRow: some View {
        if usesHomeTypography {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(alignment: .center, spacing: 4) {
                    BilibiliUPBadge(size: 13, color: CommentPalette.secondaryMeta)

                    Text(genericAuthorLeadingMetadataText)
                        .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                        .foregroundStyle(CommentPalette.authorName)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                if !trailingMetadataText.isEmpty {
                    Text(trailingMetadataText)
                        .appTypography(.homeCardMeta, fallback: .caption)
                        .monospacedDigit()
                        .foregroundStyle(CommentPalette.secondaryMeta)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(spacing: 3) {
                    BilibiliUPBadge(size: Self.authorBadgeSide)

                    Text(genericAuthorLeadingMetadataText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                if !trailingMetadataText.isEmpty {
                    Text(trailingMetadataText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .appTypography(.metadata, fallback: .caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var genericAuthorAccessibilityMetadata: some View {
        if usesHomeTypography {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 4) {
                    BilibiliUPBadge(size: 13, color: CommentPalette.secondaryMeta)

                    Text(genericAuthorLeadingMetadataText)
                        .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                        .foregroundStyle(CommentPalette.authorName)
                        .lineLimit(2)
                }

                if !trailingMetadataText.isEmpty {
                    Text(trailingMetadataText)
                        .appTypography(.homeCardMeta, fallback: .caption)
                        .monospacedDigit()
                        .foregroundStyle(CommentPalette.secondaryMeta)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 3) {
                    BilibiliUPBadge(size: Self.authorBadgeSide)

                    Text(genericAuthorLeadingMetadataText)
                        .appTypography(.compactAuthor, fallback: .caption.weight(.medium))
                        .lineLimit(2)
                }

                if !trailingMetadataText.isEmpty {
                    Text(trailingMetadataText)
                        .appTypography(.metadata, fallback: .caption.weight(.medium))
                        .lineLimit(2)
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var usesAccessibilityLayout: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    @ViewBuilder
    private var authorIdentityIcon: some View {
        AvatarRemoteImage(urlString: display.avatarURLString, pixelSize: 68) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.tertiary)
        }
        .frame(width: Self.avatarSide, height: Self.avatarSide)
        .clipShape(Circle())
        .mediaShadow(.subtle)
    }
}
