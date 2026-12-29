import SwiftUI

nonisolated struct VideoCardDisplayModel: Identifiable, Equatable {
    let id, title, authorName, viewText, durationText, publishTimeText, recommendReasonText, metadataSummaryText: String
    let coverURL, largeCoverURL, sourceCoverURL: URL?
    let avatarURLString: String?
    let coverAspectRatio: CGFloat
    init(video: VideoItem) {
        id = video.id
        title = video.title
        authorName = video.owner?.name ?? "Unknown"
        viewText = BiliFormatters.compactCount(video.stat?.view)
        durationText = BiliFormatters.duration(video.duration)
        let formattedPublishTime = BiliFormatters.relativeTime(video.pubdate)
        publishTimeText = formattedPublishTime.isEmpty ? "投稿" : formattedPublishTime
        recommendReasonText = video.recommendReason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        metadataSummaryText = [
            recommendReasonText, authorName, viewText.isEmpty ? "" : "\(viewText)次观看", publishTimeText,
        ].filter { !$0.isEmpty }.joined(separator: " · ")
        let normalizedCover = video.pic?.normalizedBiliURL()
        sourceCoverURL = normalizedCover.flatMap(URL.init(string:))
        coverURL = normalizedCover.flatMap { URL(string: $0.biliCoverThumbnailURL(width: 480, height: 270)) }
        largeCoverURL = normalizedCover.flatMap { URL(string: $0.biliImageThumbnailURL(maxSide: 1280)) }
        avatarURLString = video.owner?.face?.normalizedBiliURL()
        coverAspectRatio = CGFloat(video.dimension?.aspectRatio ?? 16.0 / 9.0)
    }
    func coverThumbnailURL(fitting size: CGSize, scale: CGFloat, maximumPixelLength: Int = 1280) -> URL? {
        guard let source = sourceCoverURL?.absoluteString else { return coverURL }
        return URL(
            string: source.biliCoverThumbnailURL(fitting: size, scale: scale, maximumPixelLength: maximumPixelLength))
            ?? coverURL
    }
    func largeThumbnailURL(fitting size: CGSize, scale: CGFloat, maximumPixelLength: Int = 1280) -> URL? {
        guard let source = sourceCoverURL?.absoluteString else { return largeCoverURL ?? coverURL }
        return URL(
            string: source.biliImageThumbnailURL(fitting: size, scale: scale, maximumPixelLength: maximumPixelLength))
            ?? largeCoverURL ?? coverURL
    }
    var accessibilitySummary: String {
        var parts = [title]
        if !authorName.isEmpty, authorName != "Unknown" { parts.append("UP 主 \(authorName)") }
        if !viewText.isEmpty, !viewText.hasPrefix("-") { parts.append("播放量 \(viewText)") }
        if !durationText.isEmpty { parts.append("时长 \(durationText)") }
        if !publishTimeText.isEmpty { parts.append(publishTimeText) }
        return parts.joined(separator: "，")
    }
    func coverTargetPixelSize(fitting size: CGSize, scale: CGFloat, maximumPixelLength: Int = 1280) -> Int {
        String.biliThumbnailMaxPixelSide(fitting: size, scale: scale, maximumPixelLength: maximumPixelLength)
    }
}

struct VideoCardTextStack: View {
    @Environment(\.appThemeTintColor) private var appThemeTintColor
    @Environment(\.appThemeSoftBadgeTextColor) private var appThemeSoftBadgeTextColor
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let display: VideoCardDisplayModel
    let showsPublishTimeInAuthorRow, showsAuthorIdentity, usesGenericAuthorIcon: Bool
    var showsRecommendReason = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            StableVideoTitleText(display.title, style: .homeCompact).frame(
                minHeight: StableVideoTitleText.minimumTwoLineHeight(
                    for: .homeCompact, dynamicTypeSize: dynamicTypeSize), alignment: .topLeading
            ).frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 3) {
                        if showsAuthorIdentity {
                            HStack(spacing: 5) {
                                authorLeadingGlyph
                                Text(display.authorName).appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                                    .foregroundStyle(CommentPalette.authorName).lineLimit(2)
                            }
                        }
                        if showsPublishTimeInAuthorRow {
                            Text(display.publishTimeText).appTypography(.homeCardMeta, fallback: .caption)
                                .monospacedDigit().foregroundStyle(CommentPalette.secondaryMeta).lineLimit(1)
                        }
                    }
                } else {
                    HStack(spacing: 5) {
                        if showsAuthorIdentity {
                            authorLeadingGlyph
                            Text(display.authorName).appTypography(.homeCardAuthor, fallback: .caption.weight(.medium))
                                .foregroundStyle(CommentPalette.authorName).lineLimit(1)
                        }
                        if showsPublishTimeInAuthorRow {
                            if showsAuthorIdentity { Spacer(minLength: 6) }
                            Text(display.publishTimeText).appTypography(.homeCardMeta, fallback: .caption)
                                .monospacedDigit().foregroundStyle(CommentPalette.secondaryMeta).lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if showsRecommendReason, !display.recommendReasonText.isEmpty {
                Text(display.recommendReasonText)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(appThemeSoftBadgeTextColor)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(appThemeTintColor.opacity(0.11), in: Capsule())
            }
        }
    }
    @ViewBuilder private var authorLeadingGlyph: some View {
        if usesGenericAuthorIcon {
            BilibiliUPBadge(size: 14, color: CommentPalette.secondaryMeta)
        } else {
            AvatarRemoteImage(urlString: display.avatarURLString, pixelSize: 48) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.tertiary)
            }.frame(width: 16, height: 16).clipShape(Circle()).overlay {
                Circle().strokeBorder(Color(.separator).opacity(0.28), lineWidth: 0.5)
            }
        }
    }
}

struct VideoCardView: View, Equatable {
    enum SurfaceStyle: Equatable { case elevated, blended, bordered }
    let display: VideoCardDisplayModel
    var showsPublishTimeInAuthorRow = false
    var showsAuthorIdentity = true
    var usesGenericAuthorIcon = false
    var surfaceStyle: SurfaceStyle = .elevated
    var coverAspectRatio: CGFloat = 16.0 / 9.0
    var fixedCoverSize: CGSize? = nil
    var coverMaximumPixelLength = 1280
    var usesLightweightCoverDuration = false
    var showsRecommendReason = false
    var body: some View {
        Group {
            switch surfaceStyle {
            case .elevated:
                VStack(alignment: .leading, spacing: 0) {
                    cover
                    textStack.padding(.horizontal, 8).padding(.top, 7).padding(.bottom, 8)
                }.background(Color(.secondarySystemGroupedBackground)).overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(
                        Color(.separator).opacity(0.10), lineWidth: 0.5)
                }.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            case .blended:
                VStack(alignment: .leading, spacing: 8) {
                    cover.videoCoverSurface(cornerRadius: 15, shadowLevel: .control)
                    textStack.padding(.horizontal, 2)
                }
            case .bordered:
                VStack(alignment: .leading, spacing: 8) {
                    cover.videoCardBorderedCover(cornerRadius: 16)
                    textStack.padding(.horizontal, 10).padding(.bottom, 10)
                }.videoCardBorderedSurface(cornerRadius: 16, showsShadow: false, usesGroupedSurface: true)
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading).contentShape(Rectangle())
            .accessibilityElement(children: .combine).accessibilityLabel(display.accessibilitySummary)
    }
    private var textStack: some View {
        VideoCardTextStack(
            display: display, showsPublishTimeInAuthorRow: showsPublishTimeInAuthorRow,
            showsAuthorIdentity: showsAuthorIdentity, usesGenericAuthorIcon: usesGenericAuthorIcon,
            showsRecommendReason: showsRecommendReason)
    }
    private var cover: some View {
        Color.clear.aspectRatio(coverAspectRatio, contentMode: .fit).overlay {
            AdaptiveVideoCoverImage(
                display: display, style: .exactCrop, fixedSize: fixedCoverSize,
                maximumPixelLength: coverMaximumPixelLength, usesLightweightDuration: usesLightweightCoverDuration,
                metadataInset: usesLightweightCoverDuration ? 8 : 10)
        }.frame(maxWidth: .infinity).clipped()
    }
}

extension VideoCardView {
    init(
        video: VideoItem, showsPublishTimeInAuthorRow: Bool = false, showsAuthorIdentity: Bool = true,
        usesGenericAuthorIcon: Bool = false, surfaceStyle: SurfaceStyle = .elevated,
        coverAspectRatio: CGFloat = 16.0 / 9.0, fixedCoverSize: CGSize? = nil, coverMaximumPixelLength: Int = 1280,
        usesLightweightCoverDuration: Bool = false
    ) {
        self.init(
            display: VideoCardDisplayModel(video: video), showsPublishTimeInAuthorRow: showsPublishTimeInAuthorRow,
            showsAuthorIdentity: showsAuthorIdentity, usesGenericAuthorIcon: usesGenericAuthorIcon,
            surfaceStyle: surfaceStyle, coverAspectRatio: coverAspectRatio, fixedCoverSize: fixedCoverSize,
            coverMaximumPixelLength: coverMaximumPixelLength, usesLightweightCoverDuration: usesLightweightCoverDuration
        )
    }
}

struct VideoCardBorderedCompactBody: View, Equatable {
    enum LeadingMetadata: Equatable { case viewCount, duration }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let display: VideoCardDisplayModel
    let coverSize: CGSize
    var usesGenericAuthorIcon = false
    var leadingMetadata: LeadingMetadata = .viewCount
    var showsRecommendReason = true
    var showsCoverDurationBadge = true
    var usesHomeTypography = false
    var usesLightweightCoverDuration = false
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.display == rhs.display && lhs.coverSize == rhs.coverSize
            && lhs.usesGenericAuthorIcon == rhs.usesGenericAuthorIcon && lhs.leadingMetadata == rhs.leadingMetadata
            && lhs.showsRecommendReason == rhs.showsRecommendReason
            && lhs.showsCoverDurationBadge == rhs.showsCoverDurationBadge
            && lhs.usesHomeTypography == rhs.usesHomeTypography
            && lhs.usesLightweightCoverDuration == rhs.usesLightweightCoverDuration
    }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: usesHomeTypography ? 10 : 12, style: .continuous)
        let leadingText = leadingMetadata == .viewCount ? display.viewText : display.durationText
        let leadingIcon = leadingMetadata == .viewCount ? "play.rectangle" : "clock"
        HStack(alignment: .top, spacing: 12) {
            AdaptiveVideoCoverImage(
                display: display, style: .exactCrop, fixedSize: coverSize, maximumPixelLength: 480,
                showsDurationBadge: showsCoverDurationBadge, usesLightweightDuration: usesLightweightCoverDuration,
                metadataInset: usesLightweightCoverDuration ? 6 : 7
            ).transformEnvironment(\.showsVideoCoverStats) { $0 = $0 && leadingMetadata != .viewCount }.frame(
                width: coverSize.width, height: coverSize.height
            ).clipShape(shape).unifiedVideoCoverBorder(in: shape)
            VStack(alignment: .leading, spacing: 8) {
                StableVideoTitleText(
                    display.title, style: usesHomeTypography ? .homeCompact : .compactCard, lineLimit: 2
                ).frame(
                    minHeight: StableVideoTitleText.minimumTwoLineHeight(
                        for: usesHomeTypography ? .homeCompact : .compactCard, dynamicTypeSize: dynamicTypeSize),
                    alignment: .topLeading)
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 4) {
                    if !display.authorName.isEmpty {
                        HStack(spacing: 4) {
                            if usesGenericAuthorIcon {
                                BilibiliUPBadge(
                                    size: usesHomeTypography ? 13 : 12,
                                    color: usesHomeTypography ? CommentPalette.secondaryMeta : .secondary)
                            }
                            Text(display.authorName).lineLimit(1)
                            if showsRecommendReason, !display.recommendReasonText.isEmpty {
                                Text(display.recommendReasonText).lineLimit(1)
                            }
                        }.appTypography(
                            usesHomeTypography ? .homeCardAuthor : .compactAuthor, fallback: .system(size: 12)
                        ).foregroundStyle(usesHomeTypography ? CommentPalette.authorName : .secondary)
                    }
                    if !leadingText.isEmpty || !display.publishTimeText.isEmpty {
                        HStack(spacing: 8) {
                            if !leadingText.isEmpty {
                                Label(leadingText, systemImage: leadingIcon).labelStyle(.titleAndIcon).monospacedDigit()
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            if !display.publishTimeText.isEmpty {
                                Text(display.publishTimeText).monospacedDigit().lineLimit(1)
                            }
                        }.appTypography(
                            usesHomeTypography ? .homeCardMeta : .tertiaryMetadata, fallback: .system(size: 11)
                        ).foregroundStyle(usesHomeTypography ? CommentPalette.secondaryMeta : .secondary)
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: coverSize.height, alignment: .topLeading)
        }.padding(10).frame(maxWidth: .infinity, minHeight: max(coverSize.height + 20, 108), alignment: .topLeading)
            .compactVideoResultSurface(cornerRadius: usesHomeTypography ? 20 : 18).contentShape(Rectangle())
            .accessibilityElement(children: .combine).accessibilityLabel(display.accessibilitySummary)
    }
}

extension View {
    func compactVideoResultSurface(cornerRadius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background { shape.fill(Color(.secondarySystemGroupedBackground)) }.overlay {
            shape.strokeBorder(Color(.separator).opacity(0.16), lineWidth: 0.5)
        }
    }
    func videoCardBorderedSurface(
        cornerRadius: CGFloat = 18, showsShadow: Bool = true, usesGroupedSurface: Bool = false
    ) -> some View {
        modifier(
            VideoCardBorderedSurfaceModifier(
                cornerRadius: cornerRadius, showsShadow: showsShadow, usesGroupedSurface: usesGroupedSurface))
    }
    func videoCardBorderedCover(cornerRadius: CGFloat = 14) -> some View {
        videoCardBorderedCover(
            in: UnevenRoundedRectangle(
                topLeadingRadius: cornerRadius, topTrailingRadius: cornerRadius, style: .continuous))
    }
    func videoCardBorderedCover<CoverShape: InsettableShape>(in shape: CoverShape) -> some View {
        videoCoverSurface(in: shape, emphasizesBorder: true)
    }
}

private struct VideoCardBorderedSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let cornerRadius: CGFloat
    let showsShadow, usesGroupedSurface: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let forcesOpaque = usesGroupedSurface || reduceTransparency || colorSchemeContrast == .increased
        let borderColor =
            forcesOpaque
            ? Color(.separator).opacity(colorSchemeContrast == .increased ? 0.42 : 0.16)
            : (colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
        content.background {
            if forcesOpaque {
                shape.fill(Color(.secondarySystemGroupedBackground))
            } else {
                shape.fill(.ultraThinMaterial)
            }
        }.clipShape(shape).overlay { shape.strokeBorder(borderColor, lineWidth: usesGroupedSurface ? 0.5 : 1) }
    }
}

struct VideoCompactCover: View, Equatable {
    let display: VideoCardDisplayModel
    let size: CGSize
    let maximumPixelLength: Int
    let cornerRadius: CGFloat
    let showsBorder: Bool
    var borderOpacityScale: Double = 1
    var showsShadow = true
    var showsViewCount = true
    var showsDurationBadge = true
    var body: some View {
        AdaptiveVideoCoverImage(
            display: display, style: .exactCrop, fixedSize: size, maximumPixelLength: maximumPixelLength,
            showsViewCount: showsViewCount, showsDurationBadge: showsDurationBadge, metadataInset: 7
        ).frame(width: size.width, height: size.height).clipped().videoCoverSurface(
            cornerRadius: cornerRadius, shadowLevel: showsShadow ? .subtle : nil, emphasizesBorder: showsBorder,
            borderOpacityScale: borderOpacityScale)
    }
}

nonisolated enum VideoCompactRelatedMetadataFormatter {
    static func showsCoverDurationBadge(for style: VideoCompactListRow.MetadataStyle) -> Bool {
        _ = style
        return true
    }

    static func showsCoverViewCount(for style: VideoCompactListRow.MetadataStyle) -> Bool {
        style != .related
    }

    static func relatedStatsText(viewText: String, publishTimeText: String) -> String {
        let trimmedView = viewText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPublish = publishTimeText.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if !trimmedView.isEmpty, trimmedView != "-" {
            let formattedView =
                (trimmedView.hasSuffix("播放") || trimmedView.hasSuffix("观看")) ? trimmedView : "\(trimmedView)播放"
            parts.append(formattedView)
        }
        if !trimmedPublish.isEmpty, trimmedPublish != "-" {
            parts.append(trimmedPublish)
        }
        return parts.joined(separator: " · ")
    }
}

struct VideoCompactListRow: View, Equatable {
    enum AuthorStyle: Equatable {
        case plain
        case icon(String)
    }
    nonisolated enum MetadataStyle: Equatable, Sendable { case related, search }
    let display: VideoCardDisplayModel
    let coverSize: CGSize
    var coverMaximumPixelLength = 1280
    var coverCornerRadius: CGFloat = 10
    var showsCoverBorder = false
    var titleMinHeight: CGFloat = 36
    var authorStyle: AuthorStyle = .plain
    var metadataStyle: MetadataStyle = .related
    var body: some View {
        HStack(alignment: .top, spacing: metadataStyle == .related ? 12 : 10) {
            VideoCompactCover(
                display: display, size: coverSize, maximumPixelLength: coverMaximumPixelLength,
                cornerRadius: coverCornerRadius, showsBorder: showsCoverBorder,
                showsViewCount: VideoCompactRelatedMetadataFormatter.showsCoverViewCount(for: metadataStyle),
                showsDurationBadge: VideoCompactRelatedMetadataFormatter.showsCoverDurationBadge(for: metadataStyle))
            VStack(alignment: .leading, spacing: 5) {
                StableVideoTitleText(display.title, style: .related, lineLimit: 2).frame(
                    minHeight: titleMinHeight, alignment: .topLeading)
                if metadataStyle == .related { Spacer(minLength: 0) }
                switch authorStyle {
                case .plain:
                    Text(display.authorName).appTypography(.compactAuthor, fallback: .caption2).foregroundStyle(
                        CommentPalette.previewAuthorName
                    ).lineLimit(1)
                case .icon(let systemImage):
                    Label(display.authorName, systemImage: systemImage).appTypography(
                        .compactAuthor, fallback: .caption2
                    ).foregroundStyle(.secondary).lineLimit(1)
                }
                if metadataStyle == .related {
                    let statsText = VideoCompactRelatedMetadataFormatter.relatedStatsText(
                        viewText: display.viewText, publishTimeText: display.publishTimeText)
                    if !statsText.isEmpty {
                        Text(statsText).appTypography(.commentMeta, fallback: .caption2).monospacedDigit()
                            .foregroundStyle(CommentPalette.secondaryMeta).lineLimit(1)
                    }
                } else {
                    HStack(spacing: 7) {
                        if !display.viewText.isEmpty {
                            Label(display.viewText, systemImage: "play.rectangle").labelStyle(.titleAndIcon)
                        }
                        if !display.publishTimeText.isEmpty {
                            Label(display.publishTimeText, systemImage: "clock").labelStyle(.titleAndIcon)
                        }
                    }.appTypography(.tertiaryMetadata, fallback: .caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, minHeight: coverSize.height, alignment: .topLeading)
        }.frame(maxWidth: .infinity, alignment: .topLeading).contentShape(Rectangle()).accessibilityElement(
            children: .combine
        ).accessibilityLabel(display.accessibilitySummary)
    }
}

struct VideoCompactListPlaceholderRow: View {
    let coverSize: CGSize
    var fill: Color = Color(.secondarySystemGroupedBackground)
    var cornerRadius: CGFloat = 10
    var titleMinHeight: CGFloat = 36
    var authorStyle: VideoCompactListRow.AuthorStyle = .plain
    var metadataStyle: VideoCompactListRow.MetadataStyle = .related
    var body: some View {
        HStack(alignment: .top, spacing: metadataStyle == .related ? 12 : 10) {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(fill).frame(
                width: coverSize.width, height: coverSize.height)
            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 4) {
                    placeholderBlock(height: 15)
                    placeholderBlock(width: 156, height: 15)
                }.frame(minHeight: titleMinHeight, alignment: .topLeading)
                if case .icon = authorStyle {
                    HStack(spacing: 4) {
                        placeholderBlock(width: 12, height: 12)
                        placeholderBlock(width: 118, height: 12)
                    }
                } else {
                    placeholderBlock(width: 118, height: 12)
                }
                if metadataStyle == .related {
                    placeholderBlock(width: 64, height: 11)
                } else {
                    HStack(spacing: 7) {
                        placeholderBlock(width: 62, height: 11)
                        placeholderBlock(width: 74, height: 11)
                    }
                }
            }.frame(maxWidth: .infinity, minHeight: coverSize.height, alignment: .topLeading)
        }.frame(maxWidth: .infinity, alignment: .topLeading).accessibilityLabel("正在加载视频列表")
    }
    private func placeholderBlock(width: CGFloat? = nil, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(fill).frame(width: width, height: height)
    }
}

struct YouTubeStyleVideoFeedCardView: View, Equatable {
    let display: VideoCardDisplayModel
    var showsMetadataSummary = true
    var showsPlayBadge = false
    var usesGenericAuthorIcon = false
    var placesViewAndPublishTimeTrailing = false
    var fixedCoverAspectRatio: CGFloat? = nil
    var fixedCoverSize: CGSize? = nil
    var coverMaximumPixelLength = 1280
    var coverShadowLevel: MediaShadowLevel = .control
    var usesHomeTypography = false
    var titleLineLimit: Int? = nil
    var usesLightweightCoverDuration = false
    var body: some View {
        let ratio = fixedCoverAspectRatio ?? min(max(display.coverAspectRatio, 0.56), 2.2)
        VStack(alignment: .leading, spacing: usesHomeTypography ? 8 : 6) {
            Color.clear.aspectRatio(ratio, contentMode: .fit).overlay {
                AdaptiveVideoCoverImage(
                    display: display, style: .exactCrop, fixedSize: fixedCoverSize,
                    maximumPixelLength: coverMaximumPixelLength, usesLightweightDuration: usesLightweightCoverDuration,
                    metadataInset: 10, playBadge: showsPlayBadge ? VideoCoverPlayBadge(size: 38, iconSize: 15) : nil)
            }.frame(maxWidth: .infinity).clipped().videoCoverSurface(cornerRadius: 16, shadowLevel: coverShadowLevel)
            YouTubeStyleVideoFeedMetadataRow(
                display: display, showsMetadataSummary: showsMetadataSummary,
                usesGenericAuthorIcon: usesGenericAuthorIcon,
                placesViewAndPublishTimeTrailing: placesViewAndPublishTimeTrailing,
                usesHomeTypography: usesHomeTypography, titleLineLimit: titleLineLimit)
        }.frame(maxWidth: .infinity, alignment: .topLeading).contentShape(Rectangle())
            .accessibilityElement(children: .combine).accessibilityLabel(display.accessibilitySummary)
    }
}

extension YouTubeStyleVideoFeedCardView {
    init(
        video: VideoItem, showsMetadataSummary: Bool = true, showsPlayBadge: Bool = false,
        usesGenericAuthorIcon: Bool = false, placesViewAndPublishTimeTrailing: Bool = false,
        fixedCoverAspectRatio: CGFloat? = nil, fixedCoverSize: CGSize? = nil, coverMaximumPixelLength: Int = 1280,
        coverShadowLevel: MediaShadowLevel = .control, usesHomeTypography: Bool = false, titleLineLimit: Int? = nil,
        usesLightweightCoverDuration: Bool = false
    ) {
        self.init(
            display: VideoCardDisplayModel(video: video), showsMetadataSummary: showsMetadataSummary,
            showsPlayBadge: showsPlayBadge, usesGenericAuthorIcon: usesGenericAuthorIcon,
            placesViewAndPublishTimeTrailing: placesViewAndPublishTimeTrailing,
            fixedCoverAspectRatio: fixedCoverAspectRatio, fixedCoverSize: fixedCoverSize,
            coverMaximumPixelLength: coverMaximumPixelLength, coverShadowLevel: coverShadowLevel,
            usesHomeTypography: usesHomeTypography, titleLineLimit: titleLineLimit,
            usesLightweightCoverDuration: usesLightweightCoverDuration)
    }
}

private struct YouTubeStyleVideoFeedMetadataRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let display: VideoCardDisplayModel
    let showsMetadataSummary, usesGenericAuthorIcon, placesViewAndPublishTimeTrailing: Bool
    var usesHomeTypography = false
    var titleLineLimit: Int? = nil
    private static let avatarSide: CGFloat = 34
    private var usesAccessibilityLayout: Bool { dynamicTypeSize.isAccessibilitySize }
    var body: some View {
        Group {
            if usesGenericAuthorIcon {
                VStack(alignment: .leading, spacing: usesHomeTypography ? 5 : 3) {
                    titleLabel
                    if usesAccessibilityLayout {
                        VStack(alignment: .leading, spacing: 3) {
                            badgeAuthorPrefix(
                                genericAuthorLeadingMetadataText,
                                role: usesHomeTypography ? .homeCardAuthor : .compactAuthor, lineLimit: 2)
                            if !trailingMetadataText.isEmpty { trailingMetaView(lineLimit: 2) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } else if placesViewAndPublishTimeTrailing {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            badgeAuthorPrefix(
                                genericAuthorLeadingMetadataText,
                                role: usesHomeTypography ? .homeCardAuthor : .metadata, lineLimit: 1
                            ).layoutPriority(1)
                            Spacer(minLength: 8)
                            if !trailingMetadataText.isEmpty { trailingMetaView(lineLimit: 1, fixedHorizontal: true) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        badgeAuthorPrefix(
                            genericAuthorMetadataText, role: usesHomeTypography ? .homeCardAuthor : .metadata,
                            lineLimit: 1, monospaced: true
                        ).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    AvatarRemoteImage(urlString: display.avatarURLString, pixelSize: 68) {
                        Image(systemName: "person.crop.circle.fill").font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }.frame(width: Self.avatarSide, height: Self.avatarSide).clipShape(Circle()).overlay {
                        Circle().strokeBorder(Color(.separator).opacity(0.28), lineWidth: 0.5)
                    }.padding(.top, 1)
                    VStack(alignment: .leading, spacing: usesHomeTypography ? 4 : 3) {
                        titleLabel
                        avatarMetadataView
                    }
                }
            }
        }.frame(minHeight: usesGenericAuthorIcon ? nil : Self.avatarSide, alignment: .leading).frame(
            maxWidth: .infinity, alignment: .leading)
    }
    private func badgeAuthorPrefix(_ text: String, role: AppTypography.Role, lineLimit: Int, monospaced: Bool = false)
        -> some View
    {
        HStack(alignment: .center, spacing: usesHomeTypography ? 4 : 3) {
            BilibiliUPBadge(
                size: usesHomeTypography ? 13 : 12,
                color: usesHomeTypography ? CommentPalette.secondaryMeta : .secondary)
            Group {
                if monospaced {
                    authorStyledText(text, role: role).monospacedDigit()
                } else {
                    authorStyledText(text, role: role)
                }
            }.lineLimit(lineLimit).truncationMode(.tail)
        }
    }
    private var titleLabel: some View {
        let resolvedLineLimit = usesAccessibilityLayout ? max(titleLineLimit ?? 2, 2) : (titleLineLimit ?? 1)
        return StableVideoTitleText(
            display.title, style: usesHomeTypography ? .homeHeadline : .feedHeadline, lineLimit: resolvedLineLimit
        ).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func authorStyledText(_ text: String, role: AppTypography.Role) -> Text {
        Text(text).font(
            role.usesScaledCustomBase
                ? Font(role.uiFont(contentSizeCategory: dynamicTypeSize.uiContentSizeCategory)) : role.nativeFont()
        ).foregroundStyle(usesHomeTypography ? CommentPalette.authorName : .secondary)
    }
    private func trailingMetaView(lineLimit: Int, fixedHorizontal: Bool = false) -> some View {
        Text(trailingMetadataText).appTypography(
            usesHomeTypography ? .homeCardMeta : .metadata, fallback: .caption.weight(.medium)
        ).monospacedDigit().foregroundStyle(usesHomeTypography ? CommentPalette.secondaryMeta : .secondary).lineLimit(
            lineLimit
        ).fixedSize(horizontal: fixedHorizontal, vertical: false)
    }
    @ViewBuilder private var avatarMetadataView: some View {
        let metadataText = showsMetadataSummary ? display.metadataSummaryText : display.authorName
        if usesHomeTypography {
            if usesAccessibilityLayout {
                VStack(alignment: .leading, spacing: 2) {
                    if !genericAuthorLeadingMetadataText.isEmpty {
                        authorStyledText(genericAuthorLeadingMetadataText, role: .homeCardAuthor).lineLimit(2)
                    }
                    if !trailingMetadataText.isEmpty { trailingMetaView(lineLimit: 2) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else if placesViewAndPublishTimeTrailing {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !genericAuthorLeadingMetadataText.isEmpty {
                        authorStyledText(genericAuthorLeadingMetadataText, role: .homeCardAuthor).lineLimit(1)
                            .truncationMode(.tail).layoutPriority(1)
                    }
                    if !trailingMetadataText.isEmpty {
                        Spacer(minLength: 6)
                        trailingMetaView(lineLimit: 1, fixedHorizontal: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                authorStyledText(metadataText, role: .homeCardAuthor).monospacedDigit().lineLimit(1).truncationMode(
                    .tail
                ).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text(metadataText).appTypography(.metadata, fallback: .caption.weight(.medium)).foregroundStyle(.secondary)
                .lineLimit(usesAccessibilityLayout ? 2 : 1).truncationMode(.tail).frame(
                    maxWidth: .infinity, alignment: .leading)
        }
    }
    private var genericAuthorMetadataText: String {
        guard showsMetadataSummary else { return display.authorName }
        return joinParts([
            display.authorName, display.recommendReasonText, display.viewText.isEmpty ? "" : "\(display.viewText)次观看",
            display.publishTimeText,
        ])
    }
    private var genericAuthorLeadingMetadataText: String {
        joinParts([display.authorName, display.recommendReasonText])
    }
    private var trailingMetadataText: String {
        showsMetadataSummary
            ? joinParts([display.viewText.isEmpty ? "" : "\(display.viewText)次观看", display.publishTimeText]) : ""
    }
    private func joinParts(_ parts: [String]) -> String { parts.filter { !$0.isEmpty }.joined(separator: " · ") }
}
