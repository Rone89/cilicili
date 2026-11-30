import SwiftUI

struct HomeFeedLastSeenMarkerCard: View {
    @Environment(\.appThemeTintColor) private var appTintColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.videoDetailActionButtonStyle) private var actionButtonStyle
    let metrics: HomeFeedLayoutMetrics
    let action: () async -> Void

    var body: some View {
        Button {
            Task { await action() }
        } label: {
            switch metrics.mode {
            case .singleColumn, .borderedSingleColumn:
                singleColumnPillLabel(usesSystemSecondaryFill: metrics.mode == .singleColumn)
            case .doubleColumn:
                doubleColumnLabel
            case .borderedDoubleColumn:
                borderedDoubleColumnLabel
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("上次看到这里，点击刷新")
    }

    private func singleColumnPillLabel(usesSystemSecondaryFill: Bool) -> some View {
        HStack(spacing: 12) {
            horizontalDivider

            HStack(spacing: 6) {
                Text("上次看到这里")
                    .foregroundStyle(CommentPalette.secondaryMeta)

                Text("·")
                    .foregroundStyle(CommentPalette.tertiaryMeta)

                HStack(spacing: 3) {
                    Text("点击刷新")
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(appTintColor)
            }
            .appTypography(.homeCardMeta, fallback: .caption)
            .fontWeight(.medium)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                usesSystemSecondaryFill
                    ? Color(.secondarySystemBackground)
                    : Color(.secondarySystemGroupedBackground),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(Color(.separator).opacity(0.22), lineWidth: 0.5)
            }
            .fixedSize(horizontal: true, vertical: false)

            horizontalDivider
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private var horizontalDivider: some View {
        VStack(spacing: 0) {
            Divider()
        }
        .frame(maxWidth: .infinity)
    }

    private var doubleColumnLabel: some View {
        VStack(alignment: .leading, spacing: 8) {
            coverArtwork(cornerRadius: 15, aspectRatio: 16.0 / 9.0)
                .videoCoverSurface(cornerRadius: 15, shadowLevel: .control)

            doubleColumnTextStack
                .padding(.horizontal, 2)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    private var borderedDoubleColumnLabel: some View {
        VStack(alignment: .leading, spacing: 8) {
            coverArtwork(
                in: UnevenRoundedRectangle(
                    topLeadingRadius: 16,
                    topTrailingRadius: 16,
                    style: .continuous
                ),
                aspectRatio: 16.0 / 10.0
            )
            .videoCardBorderedCover(cornerRadius: 16)

            doubleColumnTextStack
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
        }
        .videoCardBorderedSurface(cornerRadius: 16, showsShadow: false, usesGroupedSurface: true)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
    }

    private var doubleColumnTextStack: some View {
        VStack(alignment: .leading, spacing: 5) {
            StableVideoTitleText("上次看到这里", style: .homeCompact)
                .frame(
                    minHeight: StableVideoTitleText.minimumTwoLineHeight(
                        for: .homeCompact,
                        dynamicTypeSize: dynamicTypeSize
                    ),
                    alignment: .topLeading
                )
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(CommentPalette.secondaryMeta)

                Text("点击刷新")
                    .appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                    .foregroundStyle(CommentPalette.authorName)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text("推荐")
                    .appTypography(.homeCardMeta, fallback: .caption)
                    .foregroundStyle(CommentPalette.secondaryMeta)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func coverArtwork(cornerRadius: CGFloat, aspectRatio: CGFloat) -> some View {
        coverArtwork(
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            aspectRatio: aspectRatio
        )
    }

    private func coverArtwork<CoverShape: Shape>(in shape: CoverShape, aspectRatio: CGFloat) -> some View {
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                ZStack {
                    shape
                        .fill(Color(.secondarySystemGroupedBackground))

                    shape
                        .fill(
                            LinearGradient(
                                colors: [
                                    appTintColor.opacity(0.08),
                                    Color(.tertiarySystemFill).opacity(0.45)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    VStack(spacing: 8) {
                        Circle()
                            .fill(appTintColor.opacity(0.12))
                            .frame(width: 40, height: 40)
                            .overlay {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(appTintColor)
                            }

                        Text("点击刷新")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(CommentPalette.authorName)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity)
    }
}
