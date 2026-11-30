import SwiftUI

struct VideoCardElevatedBody<Cover: View>: View {
    let display: VideoCardDisplayModel
    let cover: Cover
    let showsPublishTimeInAuthorRow: Bool
    let showsAuthorIdentity: Bool
    let usesGenericAuthorIcon: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            cover

            VideoCardTextStack(
                display: display,
                showsPublishTimeInAuthorRow: showsPublishTimeInAuthorRow,
                showsAuthorIdentity: showsAuthorIdentity,
                usesGenericAuthorIcon: usesGenericAuthorIcon
            )
            .padding(.horizontal, 8)
            .padding(.top, 7)
            .padding(.bottom, 8)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color(.separator).opacity(0.10), lineWidth: 0.5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .mediaContentShadow(.subtle)
    }
}

struct VideoCardBlendedBody<Cover: View>: View {
    let display: VideoCardDisplayModel
    let cover: Cover
    let showsPublishTimeInAuthorRow: Bool
    let showsAuthorIdentity: Bool
    let usesGenericAuthorIcon: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            cover
                .videoCoverSurface(cornerRadius: 15, shadowLevel: .control)

            VideoCardTextStack(
                display: display,
                showsPublishTimeInAuthorRow: showsPublishTimeInAuthorRow,
                showsAuthorIdentity: showsAuthorIdentity,
                usesGenericAuthorIcon: usesGenericAuthorIcon
            )
            .padding(.horizontal, 2)
        }
    }
}

struct VideoCardBorderedBody<Cover: View>: View {
    let display: VideoCardDisplayModel
    let cover: Cover
    let showsPublishTimeInAuthorRow: Bool
    let showsAuthorIdentity: Bool
    let usesGenericAuthorIcon: Bool

    private let cornerRadius: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            cover
                .videoCardBorderedCover(cornerRadius: cornerRadius)

            VideoCardTextStack(
                display: display,
                showsPublishTimeInAuthorRow: showsPublishTimeInAuthorRow,
                showsAuthorIdentity: showsAuthorIdentity,
                usesGenericAuthorIcon: usesGenericAuthorIcon
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .videoCardBorderedSurface(cornerRadius: cornerRadius, showsShadow: false, usesGroupedSurface: true)
    }
}

struct VideoCardBorderedCompactBody: View, Equatable {
    enum LeadingMetadata: Equatable {
        case viewCount
        case duration
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.showsVideoCoverDurationBadges) private var showsVideoCoverDurationBadges
    let display: VideoCardDisplayModel
    let coverSize: CGSize
    var usesGenericAuthorIcon = false
    var leadingMetadata: LeadingMetadata = .viewCount
    var showsRecommendReason = true
    var showsCoverDurationBadge = true
    var usesHomeTypography = false
    var usesLightweightCoverDuration = false
    @State private var coverLoadedState = VideoCoverLoadedState()

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.display == rhs.display
            && lhs.coverSize == rhs.coverSize
            && lhs.usesGenericAuthorIcon == rhs.usesGenericAuthorIcon
            && lhs.leadingMetadata == rhs.leadingMetadata
            && lhs.showsRecommendReason == rhs.showsRecommendReason
            && lhs.showsCoverDurationBadge == rhs.showsCoverDurationBadge
            && lhs.usesHomeTypography == rhs.usesHomeTypography
            && lhs.usesLightweightCoverDuration == rhs.usesLightweightCoverDuration
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            cover

            VStack(alignment: .leading, spacing: 8) {
                StableVideoTitleText(
                    display.title,
                    style: usesHomeTypography ? .homeCompact : .compactCard,
                    lineLimit: 2
                )
                    .frame(
                        minHeight: usesHomeTypography
                            ? StableVideoTitleText.minimumTwoLineHeight(
                                for: .homeCompact,
                                dynamicTypeSize: dynamicTypeSize
                            )
                            : 38,
                        alignment: .topLeading
                    )

                Spacer(minLength: 0)

                metadataStack
            }
            .frame(maxWidth: .infinity, minHeight: coverSize.height, alignment: .topLeading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(
            minHeight: usesHomeTypography ? max(coverSize.height + 20, 108) : nil,
            alignment: .topLeading
        )
        .frame(
            height: usesHomeTypography ? nil : max(coverSize.height + 20, 108),
            alignment: .topLeading
        )
        .compactVideoResultSurface(cornerRadius: usesHomeTypography ? 20 : 18)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(display.title)
    }

    private var cover: some View {
        let shape = RoundedRectangle(cornerRadius: usesHomeTypography ? 10 : 12, style: .continuous)

        return AdaptiveVideoCoverImage(
            display: display,
            style: .exactCrop,
            fixedSize: coverSize,
            maximumPixelLength: 480,
            onPhaseChange: coverPhaseChangeHandler
        )
        .frame(width: coverSize.width, height: coverSize.height)
        .overlay {
            if showsLoadedDurationBadge {
                VideoCoverBottomScrim()
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsLoadedDurationBadge {
                VideoCoverDurationBadge(
                    display.durationText,
                    maxWidth: max(coverSize.width - 14, 1),
                    style: usesLightweightCoverDuration ? .lightweight : .capsule
                )
                .padding(usesLightweightCoverDuration ? 6 : 7)
            }
        }
        .clipShape(shape)
        .unifiedVideoCoverBorder(in: shape)
    }

    private var metadataStack: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !display.authorName.isEmpty {
                HStack(spacing: 4) {
                    authorIdentityIcon

                    Text(display.authorName)
                        .lineLimit(1)

                    if showsRecommendReason, !display.recommendReasonText.isEmpty {
                        Text(display.recommendReasonText)
                            .lineLimit(1)
                    }
                }
                .appTypography(
                    usesHomeTypography ? .homeCardAuthor : .compactAuthor,
                    fallback: .system(size: 12)
                )
                .foregroundStyle(usesHomeTypography ? CommentPalette.authorName : .secondary)
            }

            if !leadingMetadataText.isEmpty || !display.publishTimeText.isEmpty {
                HStack(spacing: 8) {
                    if !leadingMetadataText.isEmpty {
                        Label(leadingMetadataText, systemImage: leadingMetadataSystemImage)
                            .labelStyle(.titleAndIcon)
                            .monospacedDigit()
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if !display.publishTimeText.isEmpty {
                        Text(display.publishTimeText)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                .appTypography(
                    usesHomeTypography ? .homeCardMeta : .tertiaryMetadata,
                    fallback: .system(size: 11)
                )
                .foregroundStyle(usesHomeTypography ? CommentPalette.secondaryMeta : .secondary)
            }
        }
    }

    private var leadingMetadataText: String {
        switch leadingMetadata {
        case .viewCount:
            return display.viewText
        case .duration:
            return display.durationText
        }
    }

    private var leadingMetadataSystemImage: String {
        switch leadingMetadata {
        case .viewCount:
            return "play.fill"
        case .duration:
            return "clock"
        }
    }

    private var showsLoadedDurationBadge: Bool {
        showsCoverDurationBadge
            && showsVideoCoverDurationBadges
            && !display.durationText.isEmpty
            && coverLoadedState.isLoaded(identity: display.coverLoadIdentity)
    }

    private var coverPhaseChangeHandler: ((RemoteImageLoadingPhase) -> Void)? {
        guard showsCoverDurationBadge,
              showsVideoCoverDurationBadges,
              !display.durationText.isEmpty
        else { return nil }
        return { phase in
            coverLoadedState.update(phase: phase, identity: display.coverLoadIdentity)
        }
    }

    @ViewBuilder
    private var authorIdentityIcon: some View {
        if usesGenericAuthorIcon {
            BilibiliUPBadge(
                size: usesHomeTypography ? 13 : 12,
                color: usesHomeTypography ? CommentPalette.secondaryMeta : .secondary
            )
        }
    }
}

extension View {
    func compactVideoResultSurface(cornerRadius: CGFloat = 18) -> some View {
        modifier(CompactVideoResultSurfaceModifier(cornerRadius: cornerRadius))
    }

    func videoCardBorderedSurface(
        cornerRadius: CGFloat = 18,
        showsShadow: Bool = true,
        usesGroupedSurface: Bool = false
    ) -> some View {
        modifier(
            VideoCardBorderedSurfaceModifier(
                cornerRadius: cornerRadius,
                showsShadow: showsShadow,
                usesGroupedSurface: usesGroupedSurface
            )
        )
    }

    func videoCardBorderedCover(cornerRadius: CGFloat = 14) -> some View {
        videoCardBorderedCover(
            in: UnevenRoundedRectangle(
                topLeadingRadius: cornerRadius,
                topTrailingRadius: cornerRadius,
                style: .continuous
            )
        )
    }

    func videoCardBorderedCover<CoverShape: InsettableShape>(in shape: CoverShape) -> some View {
        videoCoverSurface(in: shape, emphasizesBorder: true)
    }
}

private struct CompactVideoResultSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .background {
                shape.fill(Color(.secondarySystemGroupedBackground))
            }
            .overlay {
                shape.strokeBorder(Color(.separator).opacity(0.16), lineWidth: 0.5)
            }
    }
}

private struct VideoCardBorderedSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let showsShadow: Bool
    let usesGroupedSurface: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .background {
                if usesGroupedSurface {
                    shape
                        .fill(Color(.secondarySystemGroupedBackground))
                } else {
                    shape
                        .fill(.ultraThinMaterial)
                }
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(borderColor, lineWidth: usesGroupedSurface ? 0.5 : 1)
            }
    }

    private var borderColor: Color {
        if usesGroupedSurface {
            return Color(.separator).opacity(0.16)
        }
        switch colorScheme {
        case .dark:
            return Color.white.opacity(0.10)
        default:
            return Color.black.opacity(0.06)
        }
    }
}
